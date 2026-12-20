const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { signPrescription, verifyPrescriptionSignature, generateDispensePin, getPublicKeyMeta } = require('../services/rxCryptoService');
const { checkPatientSafety } = require('../services/interactionEngine');
const { appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

// Public RSA-2048 Public Key Endpoint for Offline Verification
router.get('/prescriptions/public-key', (req, res) => {
  res.json(getPublicKeyMeta());
});

// Public verified specialists directory (supports filtering by condition/disease & doctor name!)
router.get('/doctors', async (req, res) => {
  try {
    const { governorate = 'الكل', specialization = '', condition = '', search = '' } = req.query;
    let query = `
      SELECT d.id, d.user_id, u.name, d.specialization, d.hospital_or_clinic, d.governorate,
             d.years_of_experience, d.consultation_fee_yer, d.follow_up_fee_yer, d.available_slots, d.bio
      FROM doctors d
      JOIN users u ON d.user_id = u.id
      WHERE d.is_verified = TRUE AND u.is_active = TRUE
    `;
    const params = [];
    if (governorate && governorate !== 'الكل') {
      params.push(`%${governorate.trim()}%`);
      query += ` AND d.governorate ILIKE $${params.length}`;
    }
    if (specialization.trim()) {
      params.push(`%${specialization.trim().toLowerCase()}%`);
      query += ` AND LOWER(d.specialization) LIKE $${params.length}`;
    }
    if (condition.trim() && condition !== 'الكل') {
      const condWords = condition.trim().toLowerCase().split(/[\s،,/]+/).filter((w) => w.length >= 2);
      if (condWords.length > 0) {
        const subClauses = condWords.map((w) => {
          params.push(`%${w}%`);
          return `(LOWER(d.specialization) LIKE $${params.length} OR LOWER(d.bio) LIKE $${params.length})`;
        });
        query += ` AND (${subClauses.join(' OR ')})`;
      }
    }
    if (search.trim()) {
      params.push(`%${search.trim().toLowerCase()}%`);
      query += ` AND (LOWER(u.name) LIKE $${params.length} OR LOWER(d.specialization) LIKE $${params.length} OR LOWER(d.hospital_or_clinic) LIKE $${params.length})`;
    }
    query += ' ORDER BY d.years_of_experience DESC';
    const dRes = await pool.query(query, params);
    res.json(dRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Doctor Analytics (patients, prescriptions, adherence overview)
router.get('/doctors/analytics', authenticateToken, requireRoles('DOCTOR', 'ADMIN'), async (req, res) => {
  try {
    const docRes = await pool.query('SELECT id FROM doctors WHERE user_id = $1', [req.user.id]);
    const doctorId = docRes.rows[0]?.id;

    const rxCountRes = doctorId
      ? await pool.query('SELECT COUNT(*)::int AS cnt FROM prescriptions WHERE doctor_id = $1', [doctorId])
      : { rows: [{ cnt: 0 }] };
    const consCountRes = doctorId
      ? await pool.query("SELECT COUNT(*)::int AS cnt FROM consultations WHERE doctor_id = $1 AND status IN ('PENDING','SCHEDULED','IN_PROGRESS')", [doctorId])
      : { rows: [{ cnt: 0 }] };

    const patientsRes = await pool.query(`
      SELECT p.id, u.name, u.phone, p.governorate, p.blood_type, p.rare_diseases, p.drug_allergies,
             (SELECT COUNT(*)::int FROM reminders r WHERE r.user_id = u.id AND r.is_active = TRUE) AS active_reminders,
             (SELECT COALESCE(SUM(jsonb_array_length(r.taken_dates)),0)::int FROM reminders r WHERE r.user_id = u.id) AS total_doses_taken
      FROM patients p
      JOIN users u ON p.user_id = u.id
      ORDER BY u.name ASC
      LIMIT 30
    `);

    res.json({
      issuedPrescriptions: rxCountRes.rows[0].cnt,
      openConsultations: consCountRes.rows[0].cnt,
      patients: patientsRes.rows,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// List Prescriptions (strictly scoped)
router.get('/prescriptions', authenticateToken, async (req, res) => {
  try {
    const role = req.user.role;
    let query = `
      SELECT pr.*, u_pat.name AS patient_name, u_doc.name AS doctor_name, doc.specialization, doc.license_number AS doctor_license
      FROM prescriptions pr
      JOIN patients pat ON pr.patient_id = pat.id
      JOIN users u_pat ON pat.user_id = u_pat.id
      JOIN doctors doc ON pr.doctor_id = doc.id
      JOIN users u_doc ON doc.user_id = u_doc.id
    `;
    const params = [];
    if (role === 'PATIENT') {
      params.push(req.user.id);
      query += ' WHERE pat.user_id = $1';
    } else if (role === 'DOCTOR') {
      params.push(req.user.id);
      query += ' WHERE doc.user_id = $1';
    }
    query += ' ORDER BY pr.created_at DESC';
    const rRes = await pool.query(query, params);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Doctor Issues Cryptographically Signed QR e-Prescription
router.post('/prescriptions', authenticateToken, requireRoles('DOCTOR'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { patientId, diagnosis, items = [], isUrgent = false, notes = '', validDays = 30 } = req.body || {};
    if (!patientId || !diagnosis?.trim() || !Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'المريض والتشخيص وقائمة الأدوية مطلوبة لإصدار الوصفة' });
    }

    const docRes = await client.query(
      `SELECT d.id, d.license_number, d.is_verified, u.name FROM doctors d JOIN users u ON d.user_id = u.id WHERE d.user_id = $1 LIMIT 1`,
      [req.user.id]
    );
    const doctor = docRes.rows[0];
    if (!doctor) return res.status(403).json({ error: 'ملف الطبيب غير موجود' });
    if (!doctor.is_verified) return res.status(403).json({ error: 'حساب الطبيب بانتظار اعتماد الإدارة لإصدار وصفات طبية' });

    const patRes = await client.query(
      `SELECT p.*, u.name FROM patients p JOIN users u ON p.user_id = u.id WHERE p.id = $1 LIMIT 1`,
      [patientId]
    );
    if (patRes.rows.length === 0) return res.status(404).json({ error: 'ملف المريض غير موجود' });
    const patient = patRes.rows[0];

    // Check clinical drug interactions before issuing!
    const medIds = items.map((i) => i.medicineId).filter(Boolean);
    const medsRes = medIds.length ? await client.query('SELECT * FROM medicines WHERE id = ANY($1::text[])', [medIds]) : { rows: [] };
    const remRes = await client.query('SELECT medicine_name FROM reminders WHERE user_id = $1 AND is_active = TRUE', [patient.user_id]);
    const safety = checkPatientSafety(patient, medsRes.rows, remRes.rows);

    const rxCode = `RX-${new Date().getFullYear()}-${crypto.randomInt(1000, 10000)}`;
    const dispensePin = generateDispensePin();
    const expiresAt = new Date(Date.now() + Number(validDays) * 86400 * 1000).toISOString();

    const rxCore = {
      rxCode,
      patientId: patient.id,
      patientName: patient.name,
      doctorId: doctor.id,
      doctorName: doctor.name,
      doctorLicense: doctor.license_number,
      diagnosis: diagnosis.trim(),
      items,
      expiresAt,
    };
    const { signature, qrPayload } = signPrescription(rxCore);

    const id = `rx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    await client.query('BEGIN');
    const ins = await client.query(
      `INSERT INTO prescriptions (
        id, rx_code, patient_id, doctor_id, diagnosis, items, is_urgent, notes,
        dispense_pin, hmac_signature, qr_payload, status, expires_at
      ) VALUES ($1,$2,$3,$4,$5,$6::jsonb,$7,$8,$9,$10,$11::jsonb,'ISSUED',$12) RETURNING *`,
      [id, rxCode, patient.id, doctor.id, diagnosis.trim(), JSON.stringify(items), Boolean(isUrgent), notes, dispensePin, signature, JSON.stringify(qrPayload), expiresAt]
    );
    await client.query(
      `INSERT INTO notifications (id, user_id, title, body, type)
       VALUES ($1, $2, 'وصفة طبية رقمية جديدة', $3, 'prescription')`,
      [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patient.user_id, `أصدر ${doctor.name} وصفة رقمية موقعة برقم ${rxCode} (رمز التأكيد: ${dispensePin})`]
    );
    await appendAuditLog({ userId: req.user.id, action: 'RX_ISSUED_SIGNED', resource: `rx:${rxCode}`, details: { patientId: patient.id, itemsCount: items.length } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) io.to(`user:${patient.user_id}`).emit('rx:issued', { rxCode, doctorName: doctor.name });

    return res.status(201).json({ prescription: ins.rows[0], safety });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Verify Signed e-Prescription QR or rxCode (Online & Offline Sync Verification)
router.post('/prescriptions/verify', authenticateToken, async (req, res) => {
  try {
    const { qrPayload, rxCode } = req.body || {};
    if (qrPayload && typeof qrPayload === 'object') {
      const check = verifyPrescriptionSignature(qrPayload);
      if (!check.valid) return res.status(400).json({ valid: false, error: check.reason });
    }
    const targetCode = qrPayload?.rxCode || rxCode;
    if (!targetCode) return res.status(400).json({ valid: false, error: 'رمز الوصفة أو بيانات QR مطلوبة' });

    const rRes = await pool.query(
      `SELECT pr.*, u_pat.name AS patient_name, u_doc.name AS doctor_name, doc.license_number AS doctor_license
       FROM prescriptions pr
       JOIN patients pat ON pr.patient_id = pat.id
       JOIN users u_pat ON pat.user_id = u_pat.id
       JOIN doctors doc ON pr.doctor_id = doc.id
       JOIN users u_doc ON doc.user_id = u_doc.id
       WHERE pr.rx_code = $1 LIMIT 1`,
      [String(targetCode).trim().toUpperCase()]
    );
    if (rRes.rows.length === 0) return res.status(404).json({ valid: false, error: 'الوصفة غير مسجلة في النظام' });
    const rx = rRes.rows[0];
    if (rx.status === 'DISPENSED') {
      return res.status(409).json({ valid: false, error: 'تم صرف هذه الوصفة مسبقاً (محمية بقفل الصرف لمرة واحدة)!', prescription: rx });
    }
    if (rx.status !== 'ISSUED' || new Date(rx.expires_at) < new Date()) {
      return res.status(400).json({ valid: false, error: 'الوصفة منتهية الصلاحية أو ملغاة', prescription: rx });
    }
    return res.json({ valid: true, prescription: rx });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Pharmacist Dispenses Signed e-Prescription (Single-Use Lock + FEFO Batch Deduction!)
router.post('/prescriptions/:rxCode/dispense', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { rxCode } = req.params;
    const { dispensePin, pharmacyId: bodyPharmId } = req.body || {};

    let pharmacyId = bodyPharmId;
    if (req.user.role === 'PHARMACIST') {
      const ph = await client.query(
        `SELECT p.pharmacy_id, p.is_verified, ph.is_verified AS pharm_verified
         FROM pharmacists p JOIN pharmacies ph ON p.pharmacy_id = ph.id
         WHERE p.user_id = $1 LIMIT 1`,
        [req.user.id]
      );
      if (ph.rows.length === 0) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });
      if (!ph.rows[0].is_verified || !ph.rows[0].pharm_verified) {
        return res.status(403).json({ error: 'الصيدلية بانتظار اعتماد الإدارة قبل صرف الوصفات الرقمية' });
      }
      pharmacyId = ph.rows[0].pharmacy_id;
    }
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    await client.query('BEGIN');
    const rxRes = await client.query('SELECT * FROM prescriptions WHERE rx_code = $1 FOR UPDATE', [rxCode.trim().toUpperCase()]);
    if (rxRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'الوصفة غير موجودة' });
    }
    const rx = rxRes.rows[0];
    if (rx.status !== 'ISSUED') {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'هذه الوصفة مصروفة مسبقاً أو ملغاة (Single-Use Lock)' });
    }
    if (!dispensePin || String(dispensePin).trim() !== String(rx.dispense_pin)) {
      await client.query('ROLLBACK');
      return res.status(403).json({ error: 'رمز التأكيد (PIN) من المريض مطلوب وصحيح لصرف الوصفة' });
    }

    // FEFO Batch Deduction for each item if stocked
    const dispensedBatches = [];
    for (const item of rx.items || []) {
      const qty = Number(item.quantity || 1);
      if (!item.medicineId) continue;

      const batchRes = await client.query(
        `SELECT * FROM pharmacy_batches
         WHERE pharmacy_id = $1 AND medicine_id = $2 AND remaining_quantity >= $3 AND thermal_status != 'COMPROMISED' AND expiry_date >= CURRENT_DATE
         ORDER BY expiry_date ASC LIMIT 1 FOR UPDATE`,
        [pharmacyId, item.medicineId, qty]
      );
      if (batchRes.rows.length > 0) {
        const b = batchRes.rows[0];
        await client.query('UPDATE pharmacy_batches SET remaining_quantity = remaining_quantity - $1, updated_at = NOW() WHERE id = $2', [qty, b.id]);
        await client.query('UPDATE pharmacy_inventory SET stock_quantity = GREATEST(0, stock_quantity - $1), updated_at = NOW() WHERE pharmacy_id = $2 AND medicine_id = $3', [qty, pharmacyId, item.medicineId]);
        dispensedBatches.push(b.batch_no);
      }
    }

    const upd = await client.query(
      `UPDATE prescriptions SET
        status = 'DISPENSED',
        dispensed_pharmacy_id = $1,
        dispensed_by_user_id = $2,
        dispensed_batch_no = $3,
        dispensed_at = NOW()
       WHERE id = $4 RETURNING *`,
      [pharmacyId, req.user.id, dispensedBatches.join(', ') || 'DIRECT', rx.id]
    );

    await appendAuditLog(
      { userId: req.user.id, action: 'RX_DISPENSED_FEFO', resource: `rx:${rx.rx_code}`, details: { pharmacyId, batches: dispensedBatches } },
      client
    );
    await client.query('COMMIT');
    return res.json({ ok: true, prescription: upd.rows[0], dispensedBatches });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Time-Boxed & Escrow-Protected Consultations (Follow-up / Lab Review / Pharmacist Rx)
router.get('/consultations', authenticateToken, async (req, res) => {
  try {
    let query = `
      SELECT c.*, u_pat.name AS patient_name, u_pat.phone AS patient_phone,
             u_doc.name AS doctor_name, doc.specialization, ph.name AS pharmacy_name
      FROM consultations c
      JOIN patients pat ON c.patient_id = pat.id
      JOIN users u_pat ON pat.user_id = u_pat.id
      LEFT JOIN doctors doc ON c.doctor_id = doc.id
      LEFT JOIN users u_doc ON doc.user_id = u_doc.id
      LEFT JOIN pharmacies ph ON c.pharmacy_id = ph.id
    `;
    const params = [];
    if (req.user.role === 'PATIENT') {
      params.push(req.user.id);
      query += ' WHERE pat.user_id = $1';
    } else if (req.user.role === 'DOCTOR') {
      params.push(req.user.id);
      query += " WHERE doc.user_id = $1 AND c.status <> 'PENDING_PAYMENT_VERIFICATION'";
    } else if (req.user.role === 'PHARMACIST') {
      const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1', [req.user.id]);
      const pId = phRes.rows[0]?.pharmacy_id;
      params.push(pId || '');
      query += ` WHERE c.consultation_type = 'PHARMACIST_RX_REVIEW' AND (c.pharmacy_id = $1 OR c.pharmacy_id IS NULL)`;
    }
    query += ' ORDER BY c.created_at DESC';
    const rRes = await pool.query(query, params);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/consultations', authenticateToken, requireRoles('PATIENT', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const {
      doctorId = null,
      pharmacyId = null,
      consultationType = 'DOCTOR_LAB_REVIEW',
      paymentMethod = 'WALLET',
      paymentReference = '',
      paymentReceiptImageUrl = '',
      patientName = '',
      patientAge = null,
      diseaseCategory = '',
      subject,
      symptomsOrNotes = '',
      attachmentUrl = null,
      scheduledSlot = '18:00',
    } = req.body || {};
    if (!subject?.trim()) return res.status(400).json({ error: 'عنوان الاستشارة مطلوب' });
    if (consultationType !== 'PHARMACIST_RX_REVIEW' && !doctorId) {
      return res.status(400).json({ error: 'يرجى تحديد اسم الدكتور المطلوب للاستشارة' });
    }

    const patRes = await client.query('SELECT id FROM patients WHERE user_id = $1', [req.user.id]);
    const patientId = patRes.rows[0]?.id;
    if (!patientId) return res.status(404).json({ error: 'ملف المريض غير موجود' });

    const payMethod = String(paymentMethod || 'WALLET').toUpperCase();
    const isDirectDeposit = ['BANK_DEPOSIT', 'MONEY_TRANSFER'].includes(payMethod);
    if (consultationType !== 'PHARMACIST_RX_REVIEW' && isDirectDeposit && !String(paymentReceiptImageUrl || '').trim()) {
      return res.status(400).json({ error: 'يرجى إرفاق صورة سند الإيداع أو الحوالة للتحقق قبل إرسال الاستشارة للطبيب' });
    }

    let fee = 0;
    let escrowStatus = 'NONE';
    let initialStatus = 'PENDING';
    let doctorUserId = null;
    let expiresAtSql = "NOW() + INTERVAL '48 hours'";
    if (consultationType !== 'PHARMACIST_RX_REVIEW' && doctorId) {
      const docRes = await client.query('SELECT user_id, consultation_fee_yer, follow_up_fee_yer FROM doctors WHERE id = $1', [doctorId]);
      if (docRes.rows[0]) {
        doctorUserId = docRes.rows[0].user_id;
        fee = Number(consultationType === 'DOCTOR_FOLLOWUP' ? docRes.rows[0].follow_up_fee_yer : docRes.rows[0].consultation_fee_yer);
        if (isDirectDeposit) {
          escrowStatus = 'NONE';
          initialStatus = 'PENDING_PAYMENT_VERIFICATION';
          expiresAtSql = 'NULL';
        } else {
          escrowStatus = 'HELD';
          initialStatus = 'SCHEDULED';
        }
      }
    }

    const displayPatient = (patientName || req.user.name || '').trim();
    const ageParsed = patientAge !== null && patientAge !== '' ? parseInt(patientAge, 10) : null;
    const safeAge = Number.isInteger(ageParsed) && ageParsed > 0 && ageParsed < 130 ? ageParsed : null;
    const modeLabel = consultationType === 'DOCTOR_FOLLOWUP'
      ? 'متابعة حالة مريض'
      : (consultationType === 'DOCTOR_NEW_DIAGNOSIS' ? 'تشخيص جديد' : (consultationType === 'PHARMACIST_RX_REVIEW' ? 'روشتة صيدلي' : 'مراجعة فحوصات'));
    const headerParts = [
      `المريض: ${displayPatient}`,
      ifAge(safeAge),
      diseaseCategory ? `المرض/التخصص: ${diseaseCategory}` : '',
      `النوع: ${modeLabel}`,
    ].filter(Boolean);
    const firstMsgText = `${headerParts.join(' • ')}\n${symptomsOrNotes.trim() || subject.trim()}`;

    const id = `cons_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const initMessages = [
      {
        senderRole: 'PATIENT',
        senderName: displayPatient,
        text: firstMsgText,
        sentAt: new Date().toISOString(),
      },
    ];

    await client.query('BEGIN');
    if (fee > 0 && !isDirectDeposit) {
      await client.query('INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, 0, 0) ON CONFLICT (user_id) DO NOTHING', [req.user.id]);
      const wRes = await client.query('SELECT available_balance FROM wallets WHERE user_id = $1 FOR UPDATE', [req.user.id]);
      const bal = Number(wRes.rows[0]?.available_balance || 0);
      if (bal < fee) {
        await client.query('ROLLBACK');
        return res.status(402).json({
          error: `رصيد المحفظة (${bal} ر.ي) غير كافٍ لحجز الاستشارة (${fee} ر.ي). يمكنك شحن المحفظة أو الدفع بإرفاق سند إيداع/حوالة.`,
        });
      }
      await client.query(
        'UPDATE wallets SET available_balance = available_balance - $1, held_balance = held_balance + $1, updated_at = NOW() WHERE user_id = $2',
        [fee, req.user.id]
      );
      await client.query(
        `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
         VALUES ($1, $2, 'ESCROW_HOLD', $3, $4, 'حجز رسوم الاستشارة في الضمان لمدة 48 ساعة')`,
        [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, req.user.id, fee, id]
      );
    }

    const ins = await client.query(
      `INSERT INTO consultations (
        id, patient_id, doctor_id, pharmacy_id, consultation_type,
        payment_method, payment_reference, payment_receipt_image_url,
        patient_name_input, patient_age, disease_category,
        subject, symptoms_or_notes, attachment_url, scheduled_slot, fee_yer, escrow_status, status, max_messages, used_messages, messages, expires_at
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,10,1,$19::jsonb, ${expiresAtSql})
      RETURNING *`,
      [id, patientId, doctorId, pharmacyId, consultationType, payMethod, String(paymentReference || '').trim(), String(paymentReceiptImageUrl || ''), displayPatient, safeAge, diseaseCategory || '', subject.trim(), symptomsOrNotes, attachmentUrl, scheduledSlot, fee, escrowStatus, initialStatus, JSON.stringify(initMessages)]
    );

    if (initialStatus === 'PENDING_PAYMENT_VERIFICATION') {
      const admUsers = await client.query("SELECT id FROM users WHERE role = 'ADMIN'");
      for (const adm of admUsers.rows) {
        await client.query(
          `INSERT INTO notifications (id, user_id, title, body, type)
           VALUES ($1, $2, 'سند دفع استشارة بانتظار التحقق', $3, 'payment')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, adm.id, `${displayPatient} أرسل سند دفع (${fee} ر.ي) لاستشارة: ${subject.trim()}`]
        );
      }
    } else if (doctorUserId) {
      await client.query(
        `INSERT INTO notifications (id, user_id, title, body, type)
         VALUES ($1, $2, 'طلب استشارة طبية جديد', $3, 'consultation')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, doctorUserId, `${displayPatient} (${modeLabel}): ${subject.trim()}`]
      );
    }
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) {
      if (initialStatus === 'PENDING_PAYMENT_VERIFICATION') {
        io.to('role:ADMIN').emit('consultation:payment_pending', { consultationId: id, patientName: displayPatient, fee });
      } else if (doctorUserId) {
        io.to(`user:${doctorUserId}`).emit('consultation:new', {
          consultationId: id,
          patientName: displayPatient,
          diseaseCategory,
          subject: subject.trim(),
        });
      }
    }

    res.status(201).json(ins.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

function ifAge(age) {
  return age ? `العمر: ${age} سنة` : '';
}

async function refundEscrowForConsultation(client, cons, reasonNote) {
  if (cons.escrow_status !== 'HELD' || Number(cons.fee_yer) <= 0) return null;
  const fee = Number(cons.fee_yer);
  const patUserRes = await client.query('SELECT user_id FROM patients WHERE id = $1', [cons.patient_id]);
  const patUserId = patUserRes.rows[0]?.user_id;
  if (patUserId) {
    await client.query(
      `UPDATE wallets SET available_balance = available_balance + $1, held_balance = GREATEST(0, held_balance - $1), updated_at = NOW() WHERE user_id = $2`,
      [fee, patUserId]
    );
    await client.query(
      `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
       VALUES ($1, $2, 'ESCROW_REFUND', $3, $4, $5)`,
      [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, fee, cons.id, reasonNote]
    );
  }
  return patUserId;
}

async function assertConsultationAccess(user, cons) {
  if (user.role === 'ADMIN') return true;
  if (user.role === 'PATIENT') {
    const p = await pool.query('SELECT id FROM patients WHERE user_id = $1', [user.id]);
    return p.rows[0]?.id === cons.patient_id;
  }
  if (user.role === 'DOCTOR') {
    const d = await pool.query('SELECT id FROM doctors WHERE user_id = $1', [user.id]);
    return d.rows[0]?.id === cons.doctor_id;
  }
  if (user.role === 'PHARMACIST') {
    const ph = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1', [user.id]);
    const myPharmId = ph.rows[0]?.pharmacy_id;
    return cons.consultation_type === 'PHARMACIST_RX_REVIEW' && (cons.pharmacy_id === myPharmId || cons.pharmacy_id === null);
  }
  return false;
}

// Send Time-Boxed Message in Consultation (enforces ownership, max_messages & COMPLETED lock)
router.post('/consultations/:id/messages', authenticateToken, async (req, res) => {
  try {
    const { id } = req.params;
    const { text } = req.body || {};
    if (!text?.trim()) return res.status(400).json({ error: 'نص الرسالة مطلوب' });

    const cRes = await pool.query('SELECT * FROM consultations WHERE id = $1', [id]);
    if (cRes.rows.length === 0) return res.status(404).json({ error: 'الاستشارة غير موجودة' });
    const cons = cRes.rows[0];

    if (!(await assertConsultationAccess(req.user, cons))) {
      return res.status(403).json({ error: 'غير مصرح لك بالوصول إلى هذه الاستشارة' });
    }
    if (cons.status === 'PENDING_PAYMENT_VERIFICATION') {
      return res.status(403).json({ error: 'بانتظار تحقق الإدارة من سند الإيداع قبل بدء الجلسة مع الطبيب.' });
    }
    if (cons.status === 'COMPLETED' || cons.status === 'CANCELLED' || cons.status === 'REFUNDED' || cons.status === 'REJECTED') {
      return res.status(403).json({ error: 'تم إغلاق هذه الاستشارة؛ يمكنك حجز جلسة متابعة جديدة عند الحاجة.' });
    }
    if (req.user.role === 'PATIENT' && cons.used_messages >= cons.max_messages) {
      return res.status(403).json({ error: `تم الوصول للحد الأقصى للرسائل في هذه الجلسة (${cons.max_messages} رسائل).` });
    }

    const msgs = Array.isArray(cons.messages) ? [...cons.messages] : [];
    msgs.push({
      senderRole: req.user.role,
      senderName: req.user.name,
      text: text.trim(),
      sentAt: new Date().toISOString(),
    });

    const newUsed = req.user.role === 'PATIENT' ? cons.used_messages + 1 : cons.used_messages;
    const newStatus = req.user.role === 'DOCTOR' || req.user.role === 'PHARMACIST' ? 'IN_PROGRESS' : cons.status;

    const upd = await pool.query(
      `UPDATE consultations SET messages = $1::jsonb, used_messages = $2, status = $3, updated_at = NOW()
       WHERE id = $4 RETURNING *`,
      [JSON.stringify(msgs), newUsed, newStatus, id]
    );
    if (req.user.role === 'DOCTOR') {
      const patUserRes = await pool.query('SELECT user_id FROM patients WHERE id = $1', [cons.patient_id]);
      const patUserId = patUserRes.rows[0]?.user_id;
      if (patUserId) {
        await pool.query(
          `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'رد جديد من الطبيب', $3, 'consultation')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, `${req.user.name}: ${text.trim()}`]
        );
        const io = req.app.get('io');
        if (io) io.to(`user:${patUserId}`).emit('consultation:update', { consultationId: id, status: newStatus, doctorName: req.user.name, message: text.trim() });
      }
    }
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Pharmacist Quotes Medicines for a Photo Prescription (PHARMACIST_RX_REVIEW)
router.post('/consultations/:id/quote', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const { id } = req.params;
    const { items = [], notes = '' } = req.body || {}; // [{ medicineId, quantity }]
    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'يرجى اختيار دواء واحد على الأقل لتسعير الروشتة' });
    }

    const cRes = await pool.query('SELECT * FROM consultations WHERE id = $1', [id]);
    if (cRes.rows.length === 0) return res.status(404).json({ error: 'طلب الروشتة غير موجود' });
    const cons = cRes.rows[0];
    if (!(await assertConsultationAccess(req.user, cons))) {
      return res.status(403).json({ error: 'غير مصرح لك بتسعير هذه الروشتة' });
    }

    const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
    const pharmacyId = phRes.rows[0]?.pharmacy_id;

    const medIds = items.map((i) => i.medicineId).filter(Boolean);
    const invRes = await pool.query(
      `SELECT pi.medicine_id, pi.unit_price, pi.discount_percent, pi.stock_quantity, m.name_ar
       FROM pharmacy_inventory pi JOIN medicines m ON pi.medicine_id = m.id
       WHERE pi.pharmacy_id = $1 AND pi.medicine_id = ANY($2::text[])`,
      [pharmacyId, medIds]
    );
    const invMap = Object.fromEntries(invRes.rows.map((r) => [r.medicine_id, r]));

    const quoteItems = [];
    let quoteTotal = 0;
    for (const it of items) {
      const row = invMap[it.medicineId];
      if (!row) continue;
      const qty = Math.max(1, Number(it.quantity || 1));
      const unitPrice = Math.round(Number(row.unit_price) * (1 - Number(row.discount_percent || 0) / 100));
      quoteTotal += unitPrice * qty;
      quoteItems.push({ medicineId: row.medicine_id, nameAr: row.name_ar, quantity: qty, unitPrice });
    }
    if (quoteItems.length === 0) {
      return res.status(400).json({ error: 'الأدوية المختارة غير موجودة في مخزون صيدليتك' });
    }

    const msgs = Array.isArray(cons.messages) ? [...cons.messages] : [];
    msgs.push({
      senderRole: 'PHARMACIST',
      senderName: req.user.name,
      text: `تم تجهيز وتسعير الروشتة (${quoteItems.map((q) => `${q.nameAr} ×${q.quantity}`).join('، ')}) — الإجمالي: ${quoteTotal} ر.ي. ${notes}`,
      sentAt: new Date().toISOString(),
    });

    const upd = await pool.query(
      `UPDATE consultations
       SET pharmacy_id = COALESCE(pharmacy_id, $1),
           quote_items = $2::jsonb,
           quote_total_yer = $3,
           quote_status = 'QUOTED',
           status = 'IN_PROGRESS',
           messages = $4::jsonb,
           updated_at = NOW()
       WHERE id = $5 RETURNING *`,
      [pharmacyId, JSON.stringify(quoteItems), quoteTotal, JSON.stringify(msgs), id]
    );
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Doctor Accepts, Rejects (with reason), or Proposes Another Time (Reschedule)
router.patch('/consultations/:id/respond', authenticateToken, requireRoles('DOCTOR', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { id } = req.params;
    const { action = 'ACCEPT', message = '', rejectionReason = '', rescheduledAt = '' } = req.body || {};
    const act = String(action).toUpperCase();
    if (!['ACCEPT', 'REJECT', 'RESCHEDULE'].includes(act)) {
      return res.status(400).json({ error: 'الإجراء يجب أن يكون ACCEPT أو REJECT أو RESCHEDULE' });
    }

    const cRes = await client.query('SELECT * FROM consultations WHERE id = $1 FOR UPDATE', [id]);
    if (cRes.rows.length === 0) {
      return res.status(404).json({ error: 'الاستشارة غير موجودة' });
    }
    const cons = cRes.rows[0];
    if (!(await assertConsultationAccess(req.user, cons))) {
      return res.status(403).json({ error: 'غير مصرح لك بالرد على هذه الاستشارة' });
    }
    if (['COMPLETED', 'REFUNDED', 'REJECTED', 'PENDING_PAYMENT_VERIFICATION'].includes(cons.status)) {
      return res.status(409).json({ error: 'الاستشارة مغلقة أو بانتظار التحقق من سند الدفع' });
    }
    if (act === 'REJECT' && !rejectionReason.trim() && !message.trim()) {
      return res.status(400).json({ error: 'يرجى كتابة سبب الرفض أو الموعد البديل للمريض' });
    }
    if (act === 'RESCHEDULE' && !rescheduledAt.trim()) {
      return res.status(400).json({ error: 'يرجى تحديد الوقت الجديد المتاح للدكتور' });
    }

    const patUserRes = await client.query('SELECT user_id FROM patients WHERE id = $1', [cons.patient_id]);
    const patUserId = patUserRes.rows[0]?.user_id;
    const msgs = Array.isArray(cons.messages) ? [...cons.messages] : [];
    let nextStatus = 'ACCEPTED';
    let nextEscrow = cons.escrow_status;
    let nextReason = cons.rejection_reason || '';
    let nextResched = cons.rescheduled_at || '';
    let notifTitle = 'تم قبول استشارتك الطبية';
    let notifBody = message.trim() || `قبل ${req.user.name} استشارتك ويمكنك متابعة الردود الآن.`;

    await client.query('BEGIN');
    if (act === 'ACCEPT') {
      nextStatus = 'ACCEPTED';
      msgs.push({
        senderRole: 'DOCTOR',
        senderName: req.user.name,
        text: message.trim() || 'تم قبول الاستشارة، أهلاً بك. يمكنك المتابعة وإرسال التفاصيل هنا.',
        sentAt: new Date().toISOString(),
      });
    } else if (act === 'RESCHEDULE') {
      nextStatus = 'RESCHEDULED';
      nextResched = rescheduledAt.trim();
      const bodyText = message.trim()
        ? `الدكتور مشغول حالياً: ${message.trim()} — الموعد المقترح للدخول: ${nextResched}`
        : `الدكتور مشغول حالياً، وقد حدد لك موعداً مناسباً للدخول في: ${nextResched}`;
      notifTitle = 'تحديد موعد بديل للاستشارة';
      notifBody = bodyText;
      msgs.push({
        senderRole: 'DOCTOR',
        senderName: req.user.name,
        text: bodyText,
        sentAt: new Date().toISOString(),
      });
    } else {
      nextStatus = 'REJECTED';
      nextReason = (rejectionReason || message).trim();
      nextResched = rescheduledAt.trim();
      await refundEscrowForConsultation(client, cons, 'استرداد رسوم الاستشارة بعد اعتذار الطبيب');
      if (cons.escrow_status === 'HELD') nextEscrow = 'REFUNDED';
      notifTitle = 'رد الطبيب على طلب الاستشارة';
      notifBody = nextResched
        ? `تعذر قبول الاستشارة (${nextReason}) — الوقت المقترح لاحقاً: ${nextResched}`
        : `اعتذر ${req.user.name} عن الاستشارة: ${nextReason}`;
      msgs.push({
        senderRole: 'DOCTOR',
        senderName: req.user.name,
        text: notifBody,
        sentAt: new Date().toISOString(),
      });
    }

    const upd = await client.query(
      `UPDATE consultations
       SET status = $1,
           escrow_status = $2,
           rejection_reason = $3,
           rescheduled_at = $4,
           scheduled_slot = CASE WHEN $4 <> '' THEN $4 ELSE scheduled_slot END,
           messages = $5::jsonb,
           updated_at = NOW()
       WHERE id = $6 RETURNING *`,
      [nextStatus, nextEscrow, nextReason, nextResched, JSON.stringify(msgs), id]
    );

    if (patUserId) {
      await client.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, $3, $4, 'consultation')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, notifTitle, notifBody]
      );
    }
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io && patUserId) {
      io.to(`user:${patUserId}`).emit('consultation:update', {
        consultationId: id,
        status: nextStatus,
        doctorName: req.user.name,
        rescheduledAt: nextResched,
        rejectionReason: nextReason,
        message: notifBody,
      });
    }
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Complete (Release Escrow) or Cancel (Auto-Refund Escrow) with Ownership + Real Wallet Ledger
router.patch('/consultations/:id/complete', authenticateToken, requireRoles('DOCTOR', 'PHARMACIST', 'PATIENT', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { id } = req.params;
    const { action = 'COMPLETE', doctorSummary = '' } = req.body || {};
    const cRes = await client.query('SELECT * FROM consultations WHERE id = $1 FOR UPDATE', [id]);
    if (cRes.rows.length === 0) {
      return res.status(404).json({ error: 'الاستشارة غير موجودة' });
    }
    const cons = cRes.rows[0];
    if (!(await assertConsultationAccess(req.user, cons))) {
      return res.status(403).json({ error: 'غير مصرح لك بإغلاق هذه الاستشارة' });
    }
    if (cons.status === 'COMPLETED' || cons.status === 'REFUNDED') {
      return res.status(409).json({ error: 'تمت تسوية هذه الاستشارة مسبقاً' });
    }

    let status = 'COMPLETED';
    let escrowStatus = cons.escrow_status === 'HELD' ? 'RELEASED' : cons.escrow_status;
    if (action === 'REFUND_CANCEL') {
      status = 'REFUNDED';
      escrowStatus = cons.escrow_status === 'HELD' ? 'REFUNDED' : cons.escrow_status;
    }

    let commissionYer = 0;
    let doctorNetYer = 0;
    await client.query('BEGIN');
    if (cons.escrow_status === 'HELD' && Number(cons.fee_yer) > 0) {
      const fee = Number(cons.fee_yer);
      const patUserRes = await client.query('SELECT user_id FROM patients WHERE id = $1', [cons.patient_id]);
      const patUserId = patUserRes.rows[0]?.user_id;

      if (action === 'REFUND_CANCEL') {
        await refundEscrowForConsultation(client, cons, 'استرداد رسوم الاستشارة إلى محفظة المريض');
      } else {
        const commissionRate = 0.15;
        commissionYer = Math.round(fee * commissionRate);
        doctorNetYer = Math.max(0, fee - commissionYer);

        if (patUserId) {
          await client.query('UPDATE wallets SET held_balance = GREATEST(0, held_balance - $1), updated_at = NOW() WHERE user_id = $2', [fee, patUserId]);
          await client.query(
            `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
             VALUES ($1, $2, 'ESCROW_RELEASE', $3, $4, 'تحرير الضمان بعد إتمام الاستشارة')`,
            [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, fee, id]
          );
        }
        if (cons.doctor_id) {
          const docUserRes = await client.query('SELECT user_id FROM doctors WHERE id = $1', [cons.doctor_id]);
          const docUserId = docUserRes.rows[0]?.user_id;
          if (docUserId) {
            await client.query(
              `INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, $2, 0)
               ON CONFLICT (user_id) DO UPDATE SET available_balance = wallets.available_balance + $2, updated_at = NOW()`,
              [docUserId, doctorNetYer]
            );
            await client.query(
              `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
               VALUES ($1, $2, 'CONSULTATION_EARNING', $3, $4, $5)`,
              [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, docUserId, doctorNetYer, id, `مستحقات استشارة مكتملة (بعد خصم عمولة المنصة ${commissionYer} ر.ي)`]
            );
          }
        }

        // Record 15% Platform Commission & credit Admin treasury wallet
        await client.query(
          `INSERT INTO platform_commissions (id, source_type, source_id, doctor_id, gross_amount_yer, commission_rate, commission_amount_yer, provider_net_yer)
           VALUES ($1, 'CONSULTATION', $2, $3, $4, $5, $6, $7)`,
          [`comm_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, id, cons.doctor_id, fee, commissionRate, commissionYer, doctorNetYer]
        );
        const admRes = await client.query("SELECT id FROM users WHERE role = 'ADMIN' ORDER BY created_at ASC LIMIT 1");
        if (admRes.rows[0]?.id && commissionYer > 0) {
          await client.query(
            `INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, $2, 0)
             ON CONFLICT (user_id) DO UPDATE SET available_balance = wallets.available_balance + $2, updated_at = NOW()`,
            [admRes.rows[0].id, commissionYer]
          );
          await client.query(
            `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
             VALUES ($1, $2, 'PLATFORM_COMMISSION', $3, $4, 'عمولة منصة ترياق (15%) من استشارة طبية')`,
            [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, admRes.rows[0].id, commissionYer, id]
          );
        }
      }
    }

    const upd = await client.query(
      `UPDATE consultations
       SET status = $1,
           escrow_status = $2,
           platform_commission_yer = $3,
           doctor_net_yer = $4,
           doctor_summary = COALESCE(NULLIF($5,''), doctor_summary),
           updated_at = NOW()
       WHERE id = $6 RETURNING *`,
      [status, escrowStatus, commissionYer, doctorNetYer, doctorSummary, id]
    );
    await client.query('COMMIT');
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

module.exports = router;
