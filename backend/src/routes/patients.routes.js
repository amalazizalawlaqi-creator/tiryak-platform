const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { signEmergencyCard } = require('../services/rxCryptoService');

const router = express.Router();

function buildEmergencyCardQr(user, profile) {
  const core = {
    type: 'TIRYAK_EMERGENCY_CARD',
    patientId: profile.id,
    name: user.name,
    bloodType: profile.blood_type || 'غير محدد',
    weightKg: profile.weight_kg,
    governorate: profile.governorate,
    emergencyContact: `${profile.emergency_contact_name} (${profile.emergency_contact_phone})`,
    rareDiseases: profile.rare_diseases || [],
    chronicConditions: profile.chronic_conditions || [],
    drugAllergies: profile.drug_allergies || [],
    currentMedications: (profile.previous_medications || []).slice(0, 6),
    updatedAt: new Date().toISOString(),
  };
  return signEmergencyCard(core);
}

router.get('/me/profile', authenticateToken, requireRoles('PATIENT', 'ADMIN'), async (req, res) => {
  try {
    const pRes = await pool.query('SELECT * FROM patients WHERE user_id = $1 LIMIT 1', [req.user.id]);
    let profile = pRes.rows[0];
    if (!profile) {
      const ins = await pool.query(
        'INSERT INTO patients (id, user_id) VALUES ($1, $2) RETURNING *',
        [`pat_${req.user.id}`, req.user.id]
      );
      profile = ins.rows[0];
    }
    const emergencyQrPayload = buildEmergencyCardQr(req.user, profile);
    return res.json({
      profile: {
        id: profile.id,
        userId: profile.user_id,
        name: req.user.name,
        email: req.user.email,
        phone: req.user.phone || '',
        dateOfBirth: profile.date_of_birth,
        gender: profile.gender || '',
        bloodType: profile.blood_type || 'غير محدد',
        weightKg: profile.weight_kg,
        governorate: profile.governorate || 'صنعاء',
        address: profile.address || '',
        emergencyContactName: profile.emergency_contact_name || '',
        emergencyContactPhone: profile.emergency_contact_phone || '',
        rareDiseases: profile.rare_diseases || [],
        chronicConditions: profile.chronic_conditions || [],
        drugAllergies: profile.drug_allergies || [],
        previousMedications: profile.previous_medications || [],
        medicalDocuments: profile.medical_documents || [],
        emergencyQrPayload,
      },
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/me/profile', authenticateToken, requireRoles('PATIENT'), async (req, res) => {
  try {
    const b = req.body || {};
    const pRes = await pool.query(
      `UPDATE patients SET
        date_of_birth = COALESCE($1, date_of_birth),
        gender = COALESCE($2, gender),
        blood_type = COALESCE($3, blood_type),
        weight_kg = COALESCE($4, weight_kg),
        governorate = COALESCE($5, governorate),
        address = COALESCE($6, address),
        emergency_contact_name = COALESCE($7, emergency_contact_name),
        emergency_contact_phone = COALESCE($8, emergency_contact_phone),
        rare_diseases = COALESCE($9::jsonb, rare_diseases),
        chronic_conditions = COALESCE($10::jsonb, chronic_conditions),
        drug_allergies = COALESCE($11::jsonb, drug_allergies),
        previous_medications = COALESCE($12::jsonb, previous_medications),
        medical_documents = COALESCE($13::jsonb, medical_documents),
        updated_at = NOW()
       WHERE user_id = $14
       RETURNING *`,
      [
        b.dateOfBirth || null,
        b.gender || null,
        b.bloodType || null,
        b.weightKg !== undefined ? Number(b.weightKg) : null,
        b.governorate || null,
        b.address || null,
        b.emergencyContactName || null,
        b.emergencyContactPhone || null,
        b.rareDiseases ? JSON.stringify(b.rareDiseases) : null,
        b.chronicConditions ? JSON.stringify(b.chronicConditions) : null,
        b.drugAllergies ? JSON.stringify(b.drugAllergies) : null,
        b.previousMedications ? JSON.stringify(b.previousMedications) : null,
        b.medicalDocuments ? JSON.stringify(b.medicalDocuments) : null,
        req.user.id,
      ]
    );
    const updated = pRes.rows[0];
    return res.json({
      ok: true,
      profile: {
        ...updated,
        emergencyQrPayload: buildEmergencyCardQr(req.user, updated),
      },
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Doctor / Admin clinical overview of a patient
router.get('/:patientId/clinical-summary', authenticateToken, requireRoles('DOCTOR', 'ADMIN'), async (req, res) => {
  try {
    const { patientId } = req.params;
    const pRes = await pool.query(
      `SELECT p.*, u.name, u.phone FROM patients p JOIN users u ON p.user_id = u.id WHERE p.id = $1`,
      [patientId]
    );
    if (pRes.rows.length === 0) return res.status(404).json({ error: 'ملف المريض غير موجود' });
    const p = pRes.rows[0];

    const remRes = await pool.query('SELECT medicine_name, dosage, time_of_day, taken_dates, missed_dates, created_at FROM reminders WHERE user_id = $1', [p.user_id]);
    let totalExpected = 0;
    let totalTaken = 0;
    for (const r of remRes.rows) {
      const created = r.created_at ? new Date(r.created_at) : new Date();
      const daysElapsed = Math.max(1, Math.min(30, Math.ceil((Date.now() - created.getTime()) / 86400000)));
      const takenLen = Array.isArray(r.taken_dates) ? r.taken_dates.length : 0;
      const missedLen = Array.isArray(r.missed_dates) ? r.missed_dates.length : 0;
      totalExpected += Math.max(daysElapsed, takenLen + missedLen);
      totalTaken += takenLen;
    }
    const adherencePercent = totalExpected > 0 ? Math.min(100, Math.round((totalTaken / totalExpected) * 100)) : 100;

    return res.json({
      patient: {
        id: p.id,
        name: p.name,
        phone: p.phone,
        bloodType: p.blood_type,
        weightKg: p.weight_kg,
        governorate: p.governorate,
        rareDiseases: p.rare_diseases,
        chronicConditions: p.chronic_conditions,
        drugAllergies: p.drug_allergies,
        previousMedications: p.previous_medications,
        medicalDocuments: p.medical_documents,
        adherencePercent,
        activeReminders: remRes.rows,
      },
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Reminders & Adherence Tracking
router.get('/reminders', authenticateToken, async (req, res) => {
  try {
    const rRes = await pool.query('SELECT * FROM reminders WHERE user_id = $1 ORDER BY time_of_day ASC', [req.user.id]);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/reminders', authenticateToken, async (req, res) => {
  try {
    const { medicineName, dosage, timeOfDay, foodRelation = 'بعد الأكل' } = req.body || {};
    if (!medicineName?.trim() || !timeOfDay?.trim()) {
      return res.status(400).json({ error: 'اسم الدواء ووقت الجرعة مطلوبان' });
    }
    const id = `rem_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const ins = await pool.query(
      `INSERT INTO reminders (id, user_id, medicine_name, dosage, time_of_day, food_relation)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING *`,
      [id, req.user.id, medicineName.trim(), dosage || 'جرعة واحدة', timeOfDay.trim(), foodRelation]
    );
    res.status(201).json(ins.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/reminders/:id/take', authenticateToken, async (req, res) => {
  try {
    const { id } = req.params;
    const today = new Date().toISOString().slice(0, 10);
    const rRes = await pool.query('SELECT * FROM reminders WHERE id = $1 AND user_id = $2', [id, req.user.id]);
    if (rRes.rows.length === 0) return res.status(404).json({ error: 'المنبه غير موجود' });
    const taken = Array.isArray(rRes.rows[0].taken_dates) ? [...rRes.rows[0].taken_dates] : [];
    if (!taken.includes(today)) taken.push(today);
    const upd = await pool.query(
      'UPDATE reminders SET taken_dates = $1::jsonb WHERE id = $2 RETURNING *',
      [JSON.stringify(taken), id]
    );
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/reminders/:id/miss', authenticateToken, async (req, res) => {
  try {
    const { id } = req.params;
    const today = new Date().toISOString().slice(0, 10);
    const rRes = await pool.query('SELECT * FROM reminders WHERE id = $1 AND user_id = $2', [id, req.user.id]);
    if (rRes.rows.length === 0) return res.status(404).json({ error: 'المنبه غير موجود' });
    const missed = Array.isArray(rRes.rows[0].missed_dates) ? [...rRes.rows[0].missed_dates] : [];
    if (!missed.includes(today)) missed.push(today);
    const upd = await pool.query(
      'UPDATE reminders SET missed_dates = $1::jsonb WHERE id = $2 RETURNING *',
      [JSON.stringify(missed), id]
    );
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/me/documents', authenticateToken, requireRoles('PATIENT'), async (req, res) => {
  try {
    const { title, lab = 'مختبر طبي', date, summary = '', attachmentBase64 = null } = req.body || {};
    if (!title?.trim()) return res.status(400).json({ error: 'عنوان التقرير الطبي مطلوب' });
    const pRes = await pool.query('SELECT medical_documents FROM patients WHERE user_id = $1', [req.user.id]);
    if (pRes.rows.length === 0) return res.status(404).json({ error: 'ملف المريض غير موجود' });
    const docs = Array.isArray(pRes.rows[0].medical_documents) ? [...pRes.rows[0].medical_documents] : [];
    docs.unshift({
      title: title.trim(),
      lab: lab.trim(),
      date: date || new Date().toISOString().slice(0, 10),
      summary: summary.trim(),
      ...(attachmentBase64 ? { attachmentBase64 } : {}),
    });
    await pool.query('UPDATE patients SET medical_documents = $1::jsonb, updated_at = NOW() WHERE user_id = $2', [JSON.stringify(docs), req.user.id]);
    res.status(201).json({ ok: true, documents: docs });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.delete('/reminders/:id', authenticateToken, async (req, res) => {
  try {
    await pool.query('DELETE FROM reminders WHERE id = $1 AND user_id = $2', [req.params.id, req.user.id]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

module.exports = router;
