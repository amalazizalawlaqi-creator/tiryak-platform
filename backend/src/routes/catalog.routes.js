const express = require('express');
const { pool } = require('../config/db');
const { authenticateToken } = require('../middleware/auth');
const { resolveGovCoords, scorePharmacyOffer, haversineKm } = require('../services/routingService');
const { checkPatientSafety } = require('../services/interactionEngine');
const { fuzzyIncludes } = require('../services/aiService');

const router = express.Router();

router.get('/medicines', async (req, res) => {
  try {
    const { search = '', rareOnly = 'false', category = '' } = req.query;
    let query = 'SELECT * FROM medicines WHERE 1=1';
    const params = [];
    if (rareOnly === 'true') query += ' AND is_rare_medicine = TRUE';
    if (category && category !== 'الكل') {
      params.push(category);
      query += ` AND category = $${params.length}`;
    }
    if (search.trim()) {
      params.push(`%${search.trim().toLowerCase()}%`);
      query += ` AND (LOWER(name_ar) LIKE $${params.length} OR LOWER(name_en) LIKE $${params.length} OR LOWER(scientific_name) LIKE $${params.length} OR LOWER(rare_disease_target) LIKE $${params.length})`;
    }
    query += ' ORDER BY is_rare_medicine DESC, name_ar ASC';
    const result = await pool.query(query, params);
    res.json(result.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/pharmacies', async (req, res) => {
  try {
    const { governorate = 'صنعاء', lat, lng } = req.query;
    const [defaultLat, defaultLng] = resolveGovCoords(governorate !== 'الكل' ? governorate : 'صنعاء');
    const userLat = lat !== undefined && lat !== '' ? Number(lat) : defaultLat;
    const userLng = lng !== undefined && lng !== '' ? Number(lng) : defaultLng;

    const result = await pool.query(
      `SELECT ph.*,
              (SELECT temperature_c FROM cold_chain_logs c WHERE c.pharmacy_id = ph.id ORDER BY c.recorded_at DESC LIMIT 1) AS latest_temp_c,
              (SELECT COUNT(*)::int FROM pharmacy_batches b WHERE b.pharmacy_id = ph.id AND b.thermal_status = 'COMPROMISED') AS compromised_batches
       FROM pharmacies ph
       WHERE ph.is_verified = TRUE
       ORDER BY ph.rating DESC`
    );
    const enriched = result.rows
      .map((p) => ({
        ...p,
        distanceKm: haversineKm(userLat, userLng, p.latitude, p.longitude),
      }))
      .sort((a, b) => (a.distanceKm ?? 99999) - (b.distanceKm ?? 99999));
    res.json(enriched);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Multi-Criteria Pharmacy Offer Scoring & Search
router.get('/inventory', async (req, res) => {
  try {
    const { medicineId, pharmacyId, governorate = 'الكل', search = '', lat, lng, sortBy = 'smart' } = req.query;
    let query = `
      SELECT pi.*,
             ph.name AS pharmacy_name, ph.governorate, ph.address AS pharmacy_address,
             ph.phone AS pharmacy_phone, ph.working_hours, ph.cold_chain_equipped,
             ph.bank_account_name, ph.bank_name, ph.bank_account_number, ph.transfer_receiver_name, ph.transfer_receiver_phone,
             ph.cold_chain_tier, ph.latitude, ph.longitude, ph.rating AS pharmacy_rating,
             m.name_ar, m.name_en, m.scientific_name, m.category, m.rare_disease_target,
             m.dosage_form, m.strength, m.storage_condition, m.requires_cold_chain,
             m.requires_prescription, m.is_rare_medicine,
             COALESCE(
               (SELECT b.thermal_status FROM pharmacy_batches b
                WHERE b.pharmacy_id = pi.pharmacy_id AND b.medicine_id = pi.medicine_id AND b.remaining_quantity > 0
                ORDER BY b.expiry_date ASC LIMIT 1),
               'SAFE'
             ) AS batch_thermal_status
      FROM pharmacy_inventory pi
      JOIN pharmacies ph ON pi.pharmacy_id = ph.id
      JOIN medicines m ON pi.medicine_id = m.id
      WHERE ph.is_verified = TRUE
    `;
    const params = [];
    if (medicineId) {
      params.push(medicineId);
      query += ` AND pi.medicine_id = $${params.length}`;
    }
    if (pharmacyId) {
      params.push(pharmacyId);
      query += ` AND pi.pharmacy_id = $${params.length}`;
    }
    if (governorate && governorate !== 'الكل') {
      params.push(`%${governorate.trim()}%`);
      query += ` AND ph.governorate ILIKE $${params.length}`;
    }
    if (search.trim()) {
      params.push(`%${search.trim().toLowerCase()}%`);
      query += ` AND (LOWER(m.name_ar) LIKE $${params.length} OR LOWER(m.name_en) LIKE $${params.length} OR LOWER(m.scientific_name) LIKE $${params.length} OR LOWER(ph.name) LIKE $${params.length})`;
    }

    const rRes = await pool.query(query, params);
    const [defaultLat, defaultLng] = resolveGovCoords(governorate !== 'الكل' ? governorate : 'صنعاء');
    const userLat = lat !== undefined && lat !== '' ? Number(lat) : defaultLat;
    const userLng = lng !== undefined && lng !== '' ? Number(lng) : defaultLng;

    const prices = rRes.rows.map((r) => Math.round(Number(r.unit_price) * (1 - Number(r.discount_percent || 0) / 100)));
    const minPrice = prices.length ? Math.min(...prices) : 0;
    const maxPrice = prices.length ? Math.max(...prices) : 0;

    const offers = rRes.rows.map((r) => {
      const base = Number(r.unit_price);
      const disc = Number(r.discount_percent || 0);
      const finalPrice = Math.round(base * (1 - disc / 100));
      const offer = {
        id: r.id,
        pharmacyId: r.pharmacy_id,
        pharmacyName: r.pharmacy_name,
        governorate: r.governorate,
        pharmacyAddress: r.pharmacy_address,
        pharmacyPhone: r.pharmacy_phone,
        workingHours: r.working_hours,
        bankAccountName: r.bank_account_name ?? r.pharmacy_name,
        bankName: r.bank_name ?? '',
        bankAccountNumber: r.bank_account_number ?? '',
        transferReceiverName: r.transfer_receiver_name ?? '',
        transferReceiverPhone: r.transfer_receiver_phone ?? r.pharmacy_phone,
        coldChainEquipped: r.cold_chain_equipped,
        coldChainTier: r.cold_chain_tier,
        thermalStatus: r.batch_thermal_status,
        latitude: r.latitude,
        longitude: r.longitude,
        pharmacyRating: r.pharmacy_rating,
        medicineId: r.medicine_id,
        nameAr: r.name_ar,
        nameEn: r.name_en,
        scientificName: r.scientific_name,
        category: r.category,
        rareDiseaseTarget: r.rare_disease_target,
        dosageForm: r.dosage_form,
        strength: r.strength,
        storageCondition: r.storage_condition,
        requiresColdChain: r.requires_cold_chain,
        requiresPrescription: r.requires_prescription,
        isRareMedicine: r.is_rare_medicine,
        unitPrice: base,
        discountPercent: disc,
        finalPrice,
        stockQuantity: r.stock_quantity,
        isAvailable: r.is_available && r.stock_quantity > 0 && r.batch_thermal_status !== 'COMPROMISED',
      };
      return scorePharmacyOffer(offer, {
        userLat,
        userLng,
        minPrice,
        maxPrice,
        requiresColdChain: r.requires_cold_chain,
      });
    });

    if (sortBy === 'price') {
      offers.sort((a, b) => a.finalPrice - b.finalPrice);
    } else if (sortBy === 'distance') {
      offers.sort((a, b) => (a.distanceKm ?? 9999) - (b.distanceKm ?? 9999));
    } else {
      offers.sort((a, b) => b.suitabilityScore - a.suitabilityScore);
    }

    res.json(offers);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Clinical Drug-Interaction & Contraindication Safety Check
router.post('/safety/check', authenticateToken, async (req, res) => {
  try {
    const { medicineIds = [], patientId } = req.body || {};
    if (!Array.isArray(medicineIds) || medicineIds.length === 0) {
      return res.json({ safe: true, hasCritical: false, warnings: [] });
    }

    let patRow;
    if (patientId && req.user.role !== 'PATIENT') {
      patRow = (await pool.query('SELECT * FROM patients WHERE id = $1', [patientId])).rows[0];
    } else {
      patRow = (await pool.query('SELECT * FROM patients WHERE user_id = $1', [req.user.id])).rows[0];
    }

    const medsRes = await pool.query('SELECT * FROM medicines WHERE id = ANY($1::text[])', [medicineIds]);
    const remRes = patRow
      ? await pool.query('SELECT medicine_name FROM reminders WHERE user_id = $1 AND is_active = TRUE', [patRow.user_id])
      : { rows: [] };

    const safety = checkPatientSafety(patRow, medsRes.rows, remRes.rows);
    res.json(safety);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Smart Search with Similar / Alternative Medicines (by Scientific Name or Category)
router.get('/medicines/search-smart', async (req, res) => {
  try {
    const { q = '', governorate = 'الكل', category = 'الكل' } = req.query;
    const term = String(q).trim().toLowerCase();

    const allMedsRes = await pool.query('SELECT * FROM medicines ORDER BY is_rare_medicine DESC, name_ar ASC');
    const allMeds = allMedsRes.rows;

    let directMatches = allMeds;
    if (category && category !== 'الكل') {
      directMatches = directMatches.filter((m) => m.category === category);
    }
    if (term) {
      directMatches = directMatches.filter((m) => {
        const hay = `${m.name_ar} ${m.name_en} ${m.scientific_name} ${m.rare_disease_target} ${m.category} ${m.barcode || ''}`;
        return fuzzyIncludes(hay, term);
      });
    }

    // Find similar / generic alternatives sharing scientific_name OR same category (excluding direct matches)
    const directIds = new Set(directMatches.map((m) => m.id));
    const directSci = new Set(directMatches.map((m) => String(m.scientific_name || '').toLowerCase()).filter(Boolean));
    const directCats = new Set(directMatches.map((m) => String(m.category || '').toLowerCase()).filter(Boolean));

    const similarAlternatives = term
      ? allMeds.filter((m) => {
          if (directIds.has(m.id)) return false;
          const sci = String(m.scientific_name || '').toLowerCase();
          const cat = String(m.category || '').toLowerCase();
          return directSci.has(sci) || (directMatches.length > 0 && directCats.has(cat));
        })
      : [];

    // Fetch offers for all relevant medicines across ALL cities (or selected city)
    const targetIds = [...directMatches, ...similarAlternatives].map((m) => m.id);
    let offers = [];
    if (targetIds.length > 0) {
      let invQuery = `
        SELECT pi.*, ph.name AS pharmacy_name, ph.governorate, ph.address AS pharmacy_address,
               ph.phone AS pharmacy_phone, ph.working_hours, ph.cold_chain_equipped,
               ph.bank_account_name, ph.bank_name, ph.bank_account_number, ph.transfer_receiver_name, ph.transfer_receiver_phone,
               ph.cold_chain_tier, ph.latitude, ph.longitude, ph.rating AS pharmacy_rating,
               m.name_ar, m.name_en, m.scientific_name, m.category, m.rare_disease_target,
               m.dosage_form, m.strength, m.storage_condition, m.requires_cold_chain,
               m.requires_prescription, m.is_rare_medicine,
               COALESCE(
                 (SELECT b.thermal_status FROM pharmacy_batches b
                  WHERE b.pharmacy_id = pi.pharmacy_id AND b.medicine_id = pi.medicine_id AND b.remaining_quantity > 0
                  ORDER BY b.expiry_date ASC LIMIT 1),
                 'SAFE'
               ) AS batch_thermal_status
        FROM pharmacy_inventory pi
        JOIN pharmacies ph ON pi.pharmacy_id = ph.id
        JOIN medicines m ON pi.medicine_id = m.id
        WHERE ph.is_verified = TRUE AND pi.medicine_id = ANY($1::text[])
      `;
      const params = [targetIds];
      if (governorate && governorate !== 'الكل') {
        params.push(`%${governorate.trim()}%`);
        invQuery += ` AND ph.governorate ILIKE $${params.length}`;
      }
      const invRes = await pool.query(invQuery, params);
      const [uLat, uLng] = resolveGovCoords(governorate !== 'الكل' ? governorate : 'صنعاء');
      offers = invRes.rows.map((r) => {
        const finalPrice = Math.round(Number(r.unit_price) * (1 - Number(r.discount_percent || 0) / 100));
        return scorePharmacyOffer(
          {
            id: r.id,
            pharmacyId: r.pharmacy_id,
            pharmacyName: r.pharmacy_name,
            governorate: r.governorate,
            pharmacyAddress: r.pharmacy_address,
            pharmacyPhone: r.pharmacy_phone,
            workingHours: r.working_hours,
            bankAccountName: r.bank_account_name ?? r.pharmacy_name,
            bankName: r.bank_name ?? '',
            bankAccountNumber: r.bank_account_number ?? '',
            transferReceiverName: r.transfer_receiver_name ?? '',
            transferReceiverPhone: r.transfer_receiver_phone ?? r.pharmacy_phone,
            coldChainEquipped: r.cold_chain_equipped,
            coldChainTier: r.cold_chain_tier,
            thermalStatus: r.batch_thermal_status,
            latitude: r.latitude,
            longitude: r.longitude,
            pharmacyRating: r.pharmacy_rating,
            medicineId: r.medicine_id,
            nameAr: r.name_ar,
            nameEn: r.name_en,
            scientificName: r.scientific_name,
            category: r.category,
            finalPrice,
            unitPrice: Number(r.unit_price),
            discountPercent: Number(r.discount_percent || 0),
            stockQuantity: r.stock_quantity,
            requiresColdChain: r.requires_cold_chain,
            requiresPrescription: r.requires_prescription,
            isRareMedicine: r.is_rare_medicine,
            isAvailable: r.is_available && r.stock_quantity > 0 && r.batch_thermal_status !== 'COMPROMISED',
          },
          { userLat: uLat, userLng: uLng, minPrice: finalPrice, maxPrice: finalPrice, requiresColdChain: r.requires_cold_chain }
        );
      });
    }

    res.json({
      directMatches,
      similarAlternatives,
      offers,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

module.exports = router;
