const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { askClinicalAssistant, scanPrescriptionOrMedicineImage } = require('../services/aiService');
const { verifyAuditChain, appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

// Hybrid AI Clinical Assistant (Gemini RAG + Offline Fallback)
router.post('/ai/chat', async (req, res) => {
  try {
    const { message } = req.body || {};
    if (!message?.trim()) return res.status(400).json({ error: 'الرسالة مطلوبة' });

    let patientProfile = null;
    if (req.headers.authorization?.startsWith('Bearer ')) {
      // Best-effort profile enrichment if logged in
      try {
        const jwt = require('jsonwebtoken');
        const { JWT_SECRET } = require('../config/env');
        const dec = jwt.verify(req.headers.authorization.slice(7).trim(), JWT_SECRET);
        const pRes = await pool.query('SELECT rare_diseases, chronic_conditions, drug_allergies FROM patients WHERE user_id = $1', [dec.sub]);
        patientProfile = pRes.rows[0] || null;
      } catch (_) {}
    }

    const result = await askClinicalAssistant(message.trim(), patientProfile);
    res.json(result);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Cross-Platform Vision Scanner (Works on Android, Windows & Web!)
router.post('/ai/scan-image', async (req, res) => {
  try {
    const { imageBase64 = '', mimeType = 'image/jpeg', hintText = '' } = req.body || {};
    if (!imageBase64 && !hintText) {
      return res.status(400).json({ error: 'يرجى إرسال صورة أو نص للبحث' });
    }
    const result = await scanPrescriptionOrMedicineImage(imageBase64, mimeType, hintText);
    res.json(result);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Notifications
router.get('/notifications', authenticateToken, async (req, res) => {
  try {
    const nRes = await pool.query('SELECT * FROM notifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 30', [req.user.id]);
    res.json(nRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/notifications/read-all', authenticateToken, async (req, res) => {
  try {
    await pool.query('UPDATE notifications SET is_read = TRUE WHERE user_id = $1 AND is_read = FALSE', [req.user.id]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/notifications/:id/read', authenticateToken, async (req, res) => {
  try {
    await pool.query('UPDATE notifications SET is_read = TRUE WHERE id = $1 AND user_id = $2', [req.params.id, req.user.id]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Admin Governance Overview (Zero Private Pharmacy Retail Financial Exposure!)
router.get('/admin/overview', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  try {
    const counts = await pool.query(`
      SELECT
        (SELECT COUNT(*)::int FROM users WHERE role = 'PATIENT') AS patients_count,
        (SELECT COUNT(*)::int FROM doctors WHERE is_verified = TRUE) AS verified_doctors,
        (SELECT COUNT(*)::int FROM doctors WHERE is_verified = FALSE) AS pending_doctors,
        (SELECT COUNT(*)::int FROM pharmacies WHERE is_verified = TRUE) AS verified_pharmacies,
        (SELECT COUNT(*)::int FROM pharmacies WHERE is_verified = FALSE) AS pending_pharmacies,
        (SELECT COUNT(*)::int FROM medicines) AS medicines_count,
        (SELECT COUNT(*)::int FROM sos_requests WHERE status = 'BROADCASTING') AS active_sos_count,
        (SELECT COUNT(*)::int FROM pharmacy_batches WHERE thermal_status = 'COMPROMISED') AS compromised_batches
    `);

    const pendingDoctors = await pool.query(
      `SELECT d.*, u.name, u.email, u.phone FROM doctors d JOIN users u ON d.user_id = u.id WHERE d.is_verified = FALSE`
    );
    const pendingPharmacies = await pool.query(
      `SELECT ph.*, pm.practice_license_image_url, pm.license_number AS pharmacist_license,
              u.name AS pharmacist_name, u.email AS pharmacist_email, u.phone AS pharmacist_phone
       FROM pharmacies ph
       LEFT JOIN pharmacists pm ON pm.pharmacy_id = ph.id
       LEFT JOIN users u ON pm.user_id = u.id
       WHERE ph.is_verified = FALSE`
    );

    // Stockout Early-Warning Prediction (low stock <= 5 or expiring within 90 days)
    const stockAlerts = await pool.query(`
      SELECT m.id, m.name_ar, m.is_rare_medicine,
             COALESCE(SUM(pi.stock_quantity), 0)::int AS total_republic_stock
      FROM medicines m
      LEFT JOIN pharmacy_inventory pi ON m.id = pi.medicine_id AND pi.is_available = TRUE
      GROUP BY m.id
      HAVING COALESCE(SUM(pi.stock_quantity), 0) <= 10
      ORDER BY total_republic_stock ASC
    `);

    const govDemand = await pool.query(`
      SELECT governorate, COUNT(*)::int AS request_volume
      FROM orders
      GROUP BY governorate
      ORDER BY request_volume DESC
    `);

    const pendingTopups = await pool.query(`
      SELECT wt.*, u.name AS user_name, u.email AS user_email, u.phone AS user_phone
      FROM wallet_topup_requests wt
      JOIN users u ON wt.user_id = u.id
      WHERE wt.status = 'PENDING_VERIFICATION'
      ORDER BY wt.created_at DESC
    `);

    const pendingConsultationPayments = await pool.query(`
      SELECT c.id, c.subject, c.fee_yer, c.payment_method, c.payment_reference, c.payment_receipt_image_url,
             c.patient_name_input, c.disease_category, c.created_at,
             u_pat.name AS patient_name, u_doc.name AS doctor_name
      FROM consultations c
      JOIN patients pat ON c.patient_id = pat.id
      JOIN users u_pat ON pat.user_id = u_pat.id
      LEFT JOIN doctors doc ON c.doctor_id = doc.id
      LEFT JOIN users u_doc ON doc.user_id = u_doc.id
      WHERE c.status = 'PENDING_PAYMENT_VERIFICATION'
      ORDER BY c.created_at DESC
    `);

    const commTotals = await pool.query(`
      SELECT COALESCE(SUM(commission_amount_yer), 0)::double precision AS total_commission_yer,
             COALESCE(SUM(gross_amount_yer), 0)::double precision AS total_gross_yer,
             COUNT(*)::int AS total_count
      FROM platform_commissions
    `);
    const recentCommissions = await pool.query(`
      SELECT pc.*, u_doc.name AS doctor_name
      FROM platform_commissions pc
      LEFT JOIN doctors doc ON pc.doctor_id = doc.id
      LEFT JOIN users u_doc ON doc.user_id = u_doc.id
      ORDER BY pc.created_at DESC LIMIT 20
    `);

    res.json({
      stats: counts.rows[0],
      pendingDoctors: pendingDoctors.rows,
      pendingPharmacies: pendingPharmacies.rows,
      pendingTopups: pendingTopups.rows,
      pendingConsultationPayments: pendingConsultationPayments.rows,
      commissionSummary: {
        ...commTotals.rows[0],
        recent: recentCommissions.rows,
      },
      stockoutPredictions: stockAlerts.rows,
      anonymizedGovernorateDemand: govDemand.rows,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/admin/doctors/:id/verify', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  try {
    const { verified = true } = req.body || {};
    const upd = await pool.query('UPDATE doctors SET is_verified = $1, updated_at = NOW() WHERE id = $2 RETURNING *', [Boolean(verified), req.params.id]);
    if (upd.rows.length === 0) return res.status(404).json({ error: 'الطبيب غير موجود' });
    await appendAuditLog({ userId: req.user.id, action: 'ADMIN_VERIFY_DOCTOR', resource: `doctor:${req.params.id}`, details: { verified } });
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/admin/pharmacies/:id/verify', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  try {
    const { verified = true } = req.body || {};
    const upd = await pool.query('UPDATE pharmacies SET is_verified = $1, updated_at = NOW() WHERE id = $2 RETURNING *', [Boolean(verified), req.params.id]);
    if (upd.rows.length === 0) return res.status(404).json({ error: 'الصيدلية غير موجودة' });
    await pool.query('UPDATE pharmacists SET is_verified = $1 WHERE pharmacy_id = $2', [Boolean(verified), req.params.id]);
    await appendAuditLog({ userId: req.user.id, action: 'ADMIN_VERIFY_PHARMACY', resource: `pharmacy:${req.params.id}`, details: { verified } });
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Admin Verifies Wallet Top-Up Receipt and Credits User Wallet
router.patch('/admin/wallet-topups/:id/verify', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { approved = true, rejectionReason = '' } = req.body || {};
    await client.query('BEGIN');
    const rRes = await client.query('SELECT * FROM wallet_topup_requests WHERE id = $1 FOR UPDATE', [req.params.id]);
    if (rRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'طلب الشحن غير موجود' });
    }
    const reqRow = rRes.rows[0];
    if (reqRow.status !== 'PENDING_VERIFICATION') {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'تمت مراجعة طلب الشحن هذا مسبقاً' });
    }

    const nextStatus = approved ? 'APPROVED' : 'REJECTED';
    const upd = await client.query(
      `UPDATE wallet_topup_requests
       SET status = $1, reviewed_by = $2, rejection_reason = $3, reviewed_at = NOW()
       WHERE id = $4 RETURNING *`,
      [nextStatus, req.user.name, approved ? '' : (rejectionReason.trim() || 'تعذر التحقق من سند الإيداع'), req.params.id]
    );

    if (approved) {
      await client.query(
        `INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, $2, 0)
         ON CONFLICT (user_id) DO UPDATE SET available_balance = wallets.available_balance + $2, updated_at = NOW()`,
        [reqRow.user_id, reqRow.amount_yer]
      );
      await client.query(
        `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
         VALUES ($1, $2, 'TOPUP', $3, $4, 'شحن المحفظة بعد التحقق من سند الإيداع')`,
        [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, reqRow.user_id, reqRow.amount_yer, reqRow.id]
      );
    }

    await client.query(
      `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, $3, $4, 'wallet')`,
      [
        `notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`,
        reqRow.user_id,
        approved ? 'تم شحن محفظتك بنجاح' : 'تم رفض طلب شحن المحفظة',
        approved
          ? `تم التحقق من سند الإيداع وإضافة ${reqRow.amount_yer} ر.ي إلى رصيد محفظتك.`
          : `تعذر اعتماد طلب الشحن (${reqRow.amount_yer} ر.ي): ${rejectionReason || 'يرجى مراجعة بيانات السند'}`,
      ]
    );
    await appendAuditLog({ userId: req.user.id, action: approved ? 'WALLET_TOPUP_APPROVED' : 'WALLET_TOPUP_REJECTED', resource: `topup:${reqRow.id}`, details: { amount: reqRow.amount_yer } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) io.to(`user:${reqRow.user_id}`).emit('wallet:updated', { approved, amount: reqRow.amount_yer });
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Admin Verifies Direct Deposit/Transfer Receipt for a Consultation -> Starts 48h SLA & Notifies Doctor!
router.patch('/admin/consultations/:id/verify-payment', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { approved = true, rejectionReason = '' } = req.body || {};
    await client.query('BEGIN');
    const cRes = await client.query('SELECT * FROM consultations WHERE id = $1 FOR UPDATE', [req.params.id]);
    if (cRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'الاستشارة غير موجودة' });
    }
    const cons = cRes.rows[0];
    if (cons.status !== 'PENDING_PAYMENT_VERIFICATION') {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'هذه الاستشارة ليست بانتظار التحقق من السند' });
    }

    const patU = await client.query('SELECT user_id FROM patients WHERE id = $1', [cons.patient_id]);
    const patUserId = patU.rows[0]?.user_id;
    let docUserId = null;
    if (cons.doctor_id) {
      const dRes = await client.query('SELECT user_id FROM doctors WHERE id = $1', [cons.doctor_id]);
      docUserId = dRes.rows[0]?.user_id || null;
    }

    let upd;
    if (approved) {
      upd = await client.query(
        `UPDATE consultations
         SET status = 'SCHEDULED',
             escrow_status = 'HELD',
             expires_at = NOW() + INTERVAL '48 hours',
             updated_at = NOW()
         WHERE id = $1 RETURNING *`,
        [cons.id]
      );
      if (patUserId) {
        await client.query(
          `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
           VALUES ($1, $2, 'ESCROW_HOLD', $3, $4, 'حجز رسوم الاستشارة في الضمان (48 ساعة) بعد تأكيد السند')`,
          [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, cons.fee_yer, cons.id]
        );
        await client.query(
          `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'تم تأكيد دفع الاستشارة', $3, 'consultation')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, `تم التحقق من سند الدفع وتحويل استشارتك للطبيب (مهلة الضمان 48 ساعة).`]
        );
      }
      if (docUserId) {
        await client.query(
          `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'طلب استشارة مدفوع ومؤكد', $3, 'consultation')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, docUserId, `${cons.patient_name_input || 'مريض'}: ${cons.subject} (الرسوم مضمونة في المنصة)`]
        );
      }
    } else {
      const reason = rejectionReason.trim() || 'تعذر التحقق من صحة سند الإيداع أو الحوالة';
      upd = await client.query(
        `UPDATE consultations SET status = 'REJECTED', rejection_reason = $1, updated_at = NOW() WHERE id = $2 RETURNING *`,
        [reason, cons.id]
      );
      if (patUserId) {
        await client.query(
          `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'تعذر تأكيد سند الاستشارة', $3, 'consultation')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patUserId, reason]
        );
      }
    }

    await appendAuditLog({ userId: req.user.id, action: approved ? 'CONSULTATION_PAYMENT_VERIFIED' : 'CONSULTATION_PAYMENT_REJECTED', resource: `cons:${cons.id}`, details: { fee: cons.fee_yer } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) {
      if (approved && docUserId) {
        io.to(`user:${docUserId}`).emit('consultation:new', { consultationId: cons.id, subject: cons.subject });
      }
      if (patUserId) {
        io.to(`user:${patUserId}`).emit('consultation:update', { consultationId: cons.id, status: approved ? 'SCHEDULED' : 'REJECTED' });
      }
    }
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

router.get('/admin/audit-logs', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  try {
    const logs = await pool.query(
      `SELECT a.*, u.name AS actor_name, u.role AS actor_role
       FROM audit_logs a LEFT JOIN users u ON a.user_id = u.id
       ORDER BY a.seq DESC LIMIT 100`
    );
    res.json(logs.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/admin/audit-verify', authenticateToken, requireRoles('ADMIN'), async (req, res) => {
  try {
    const verification = await verifyAuditChain();
    res.json(verification);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

module.exports = router;
