const express = require('express');
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const { pool } = require('../config/db');
const { signUserToken, authenticateToken } = require('../middleware/auth');
const { appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

async function buildSafeUser(userRow) {
  const safe = {
    id: userRow.id,
    name: userRow.name,
    email: userRow.email,
    phone: userRow.phone || '',
    role: userRow.role,
    isActive: userRow.is_active,
  };
  if (userRow.role === 'PATIENT') {
    const p = await pool.query('SELECT id, governorate, blood_type FROM patients WHERE user_id = $1 LIMIT 1', [userRow.id]);
    if (p.rows[0]) {
      safe.patientId = p.rows[0].id;
      safe.governorate = p.rows[0].governorate;
      safe.bloodType = p.rows[0].blood_type;
    }
  } else if (userRow.role === 'DOCTOR') {
    const d = await pool.query('SELECT id, specialization, is_verified FROM doctors WHERE user_id = $1 LIMIT 1', [userRow.id]);
    if (d.rows[0]) {
      safe.doctorId = d.rows[0].id;
      safe.specialization = d.rows[0].specialization;
      safe.isVerified = d.rows[0].is_verified;
    }
  } else if (userRow.role === 'PHARMACIST') {
    const ph = await pool.query(
      `SELECT p.id AS pharmacist_id, p.pharmacy_id, p.is_verified, ph.name AS pharmacy_name, ph.governorate, ph.cold_chain_equipped
       FROM pharmacists p LEFT JOIN pharmacies ph ON p.pharmacy_id = ph.id
       WHERE p.user_id = $1 LIMIT 1`,
      [userRow.id]
    );
    if (ph.rows[0]) {
      safe.pharmacistId = ph.rows[0].pharmacist_id;
      safe.pharmacyId = ph.rows[0].pharmacy_id;
      safe.pharmacyName = ph.rows[0].pharmacy_name;
      safe.governorate = ph.rows[0].governorate;
      safe.isVerified = ph.rows[0].is_verified;
    }
  }
  const wRes = await pool.query('SELECT available_balance, held_balance FROM wallets WHERE user_id = $1', [userRow.id]);
  if (wRes.rows[0]) {
    safe.walletBalance = wRes.rows[0].available_balance;
    safe.heldBalance = wRes.rows[0].held_balance;
  }
  return safe;
}

router.post('/login', async (req, res) => {
  try {
    const { email, password } = req.body || {};
    if (!email || !password) {
      return res.status(400).json({ error: 'البريد الإلكتروني وكلمة المرور مطلوبان' });
    }
    const uRes = await pool.query('SELECT * FROM users WHERE LOWER(email) = LOWER($1) LIMIT 1', [String(email).trim()]);
    const user = uRes.rows[0];
    if (!user) {
      return res.status(401).json({ error: 'بيانات الدخول غير صحيحة' });
    }
    const ok = await bcrypt.compare(String(password), user.password_hash);
    if (!ok) {
      return res.status(401).json({ error: 'بيانات الدخول غير صحيحة' });
    }
    if (!user.is_active) {
      return res.status(403).json({ error: 'تم تعطيل هذا الحساب من قبل الإدارة' });
    }

    const token = signUserToken(user);
    const safeUser = await buildSafeUser(user);
    await appendAuditLog({ userId: user.id, action: 'USER_LOGIN', resource: 'auth', details: { role: user.role } });
    return res.json({ token, user: safeUser });
  } catch (err) {
    return res.status(500).json({ error: 'تعذر إتمام تسجيل الدخول حالياً' });
  }
});

router.post('/register', async (req, res) => {
  const client = await pool.connect();
  try {
    const { name, email, phone = '', password, governorate = 'صنعاء' } = req.body || {};
    if (!name?.trim() || !email?.trim() || !password || String(password).length < 6) {
      return res.status(400).json({ error: 'الاسم والبريد الإلكتروني وكلمة المرور (6 أحرف+) مطلوبة' });
    }
    const dup = await client.query('SELECT id FROM users WHERE LOWER(email) = LOWER($1)', [email.trim()]);
    if (dup.rows.length > 0) {
      return res.status(409).json({ error: 'البريد الإلكتروني مسجل مسبقاً' });
    }

    const userId = `usr_pat_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const patId = `pat_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const hash = await bcrypt.hash(String(password), 10);

    await client.query('BEGIN');
    const uRes = await client.query(
      `INSERT INTO users (id, name, email, phone, role, password_hash, is_active)
       VALUES ($1, $2, $3, $4, 'PATIENT', $5, TRUE) RETURNING *`,
      [userId, name.trim(), email.trim().toLowerCase(), phone.trim(), hash]
    );
    await client.query(
      `INSERT INTO patients (id, user_id, governorate) VALUES ($1, $2, $3)`,
      [patId, userId, governorate]
    );
    await client.query(
      `INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, 0, 0) ON CONFLICT (user_id) DO NOTHING`,
      [userId]
    );
    await appendAuditLog({ userId, action: 'PATIENT_REGISTER', resource: 'patients', details: { governorate } }, client);
    await client.query('COMMIT');

    const token = signUserToken(uRes.rows[0]);
    const safeUser = await buildSafeUser(uRes.rows[0]);
    return res.status(201).json({ token, user: safeUser });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: 'تعذر إنشاء الحساب' });
  } finally {
    client.release();
  }
});

// Self-Service Cloud Onboarding for Doctors & Pharmacies (no manual installation required!)
router.post('/onboarding/staff', async (req, res) => {
  const client = await pool.connect();
  try {
    const {
      role, // 'DOCTOR' or 'PHARMACIST'
      name,
      email,
      phone,
      password,
      licenseNumber,
      licenseImageUrl = '',
      practiceLicenseImageUrl = '',
      governorate = 'صنعاء',
      // Doctor fields
      specialization = 'طب عام وتخصصي',
      hospitalOrClinic = '',
      // Pharmacy fields
      pharmacyName = '',
      address = '',
      coldChainEquipped = true,
      latitude = 15.3694,
      longitude = 44.1910,
      bankAccountName = '',
      bankName = '',
      bankAccountNumber = '',
      transferReceiverName = '',
      transferReceiverPhone = '',
    } = req.body || {};

    if (!['DOCTOR', 'PHARMACIST'].includes(role)) {
      return res.status(400).json({ error: 'الدور يجب أن يكون DOCTOR أو PHARMACIST' });
    }
    if (!name?.trim() || !email?.trim() || !licenseNumber?.trim() || !password || String(password).length < 6) {
      return res.status(400).json({ error: 'جميع البيانات الأساسية ورقم الترخيص وكلمة المرور مطلوبة' });
    }
    if (role === 'DOCTOR' && !String(practiceLicenseImageUrl || '').trim()) {
      return res.status(400).json({ error: 'يرجى إرفاق صورة مزاولة المهنة عند تسجيل الطبيب للمراجعة الإدارية' });
    }
    if (role === 'PHARMACIST' && (!String(licenseImageUrl || '').trim() || !String(practiceLicenseImageUrl || '').trim())) {
      return res.status(400).json({ error: 'يرجى إرفاق صورة ترخيص الصيدلية وصورة مزاولة المهنة عند التسجيل' });
    }

    const dup = await client.query('SELECT id FROM users WHERE LOWER(email) = LOWER($1)', [email.trim()]);
    if (dup.rows.length > 0) {
      return res.status(409).json({ error: 'البريد الإلكتروني مسجل مسبقاً' });
    }

    const userId = `usr_${role.toLowerCase()}_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const hash = await bcrypt.hash(String(password), 10);

    await client.query('BEGIN');
    const uRes = await client.query(
      `INSERT INTO users (id, name, email, phone, role, password_hash, is_active)
       VALUES ($1, $2, $3, $4, $5, $6, TRUE) RETURNING *`,
      [userId, name.trim(), email.trim().toLowerCase(), (phone || '').trim(), role, hash]
    );

    if (role === 'DOCTOR') {
      await client.query(
        `INSERT INTO doctors (id, user_id, license_number, license_image_url, practice_license_image_url, specialization, hospital_or_clinic, governorate, is_verified)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, FALSE)`,
        [`doc_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, userId, licenseNumber.trim(), licenseImageUrl, practiceLicenseImageUrl, specialization, hospitalOrClinic || 'عيادة تخصصية', governorate]
      );
    } else {
      const pharmId = `pharm_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
      await client.query(
        `INSERT INTO pharmacies (id, name, license_no, license_image_url, governorate, address, phone, cold_chain_equipped, latitude, longitude, bank_account_name, bank_name, bank_account_number, transfer_receiver_name, transfer_receiver_phone, is_verified)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, FALSE)`,
        [
          pharmId,
          pharmacyName || `صيدلية ${name}`,
          licenseNumber.trim(),
          licenseImageUrl,
          governorate,
          address || governorate,
          phone || '',
          Boolean(coldChainEquipped),
          Number(latitude),
          Number(longitude),
          bankAccountName || pharmacyName || `صيدلية ${name}`,
          bankName || 'بنك الكريمي / الصرافة',
          bankAccountNumber || '',
          transferReceiverName || name.trim(),
          transferReceiverPhone || phone || '',
        ]
      );
      await client.query(
        `INSERT INTO pharmacists (id, user_id, pharmacy_id, license_number, practice_license_image_url, is_verified)
         VALUES ($1, $2, $3, $4, $5, FALSE)`,
        [`phm_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, userId, pharmId, licenseNumber.trim(), practiceLicenseImageUrl]
      );
    }
    await client.query(`INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, 0, 0) ON CONFLICT (user_id) DO NOTHING`, [userId]);

    await appendAuditLog({ userId, action: 'STAFF_SELF_ONBOARDING', resource: role.toLowerCase(), details: { licenseNumber, governorate } }, client);
    await client.query('COMMIT');

    const token = signUserToken(uRes.rows[0]);
    const safeUser = await buildSafeUser(uRes.rows[0]);
    return res.status(201).json({
      token,
      user: safeUser,
      message: 'تم تسجيل طلب الانضمام بنجاح، حسابك الآن قيد المراجعة والاعتماد من الإدارة.',
    });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: `تعذر تسجيل طلب الانضمام: ${err.message}` });
  } finally {
    client.release();
  }
});

router.get('/me', authenticateToken, async (req, res) => {
  try {
    const safe = await buildSafeUser(req.user);
    res.json({ user: safe });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/logout', authenticateToken, async (req, res) => {
  try {
    if (req.user.jti) {
      await pool.query(
        `INSERT INTO revoked_tokens (token_jti, expires_at) VALUES ($1, to_timestamp($2))
         ON CONFLICT (token_jti) DO NOTHING`,
        [req.user.jti, req.user.exp || Math.floor(Date.now() / 1000) + 86400]
      );
    }
    return res.json({ ok: true, message: 'تم تسجيل الخروج بنجاح' });
  } catch (err) {
    return res.status(500).json({ error: 'تعذر تسجيل الخروج' });
  }
});

router.get('/wallet', authenticateToken, async (req, res) => {
  try {
    await pool.query('INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, 0, 0) ON CONFLICT (user_id) DO NOTHING', [req.user.id]);
    const wRes = await pool.query('SELECT * FROM wallets WHERE user_id = $1', [req.user.id]);
    const txRes = await pool.query('SELECT * FROM wallet_transactions WHERE user_id = $1 ORDER BY created_at DESC LIMIT 25', [req.user.id]);
    const topupRes = await pool.query(
      `SELECT id, amount_yer, payment_method, payment_reference, status, rejection_reason, created_at, reviewed_at
       FROM wallet_topup_requests WHERE user_id = $1 ORDER BY created_at DESC LIMIT 15`,
      [req.user.id]
    );
    res.json({
      wallet: wRes.rows[0],
      transactions: txRes.rows,
      topupRequests: topupRes.rows,
      platformAccounts: {
        bankAccountName: 'منصة ترياق للرعاية الدوائية',
        bankName: 'بنك الكريمي للتمويل الأصغر الإسلامي',
        bankAccountNumber: '3099887766',
        transferReceiverName: 'الإدارة المالية - منصة ترياق',
        transferReceiverPhone: '770000001',
      },
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Submit Wallet Top-Up Verification Request (Requires Deposit/Transfer Receipt — Admin Approves Before Crediting)
router.post('/wallet/topup', authenticateToken, async (req, res) => {
  try {
    const amount = Number(req.body?.amount || 0);
    const paymentMethod = String(req.body?.paymentMethod || 'BANK_DEPOSIT').toUpperCase();
    const paymentReference = String(req.body?.paymentReference || '').trim();
    const receiptImageUrl = String(req.body?.receiptImageUrl || '').trim();

    if (!Number.isFinite(amount) || amount <= 0 || amount > 1000000) {
      return res.status(400).json({ error: 'مبلغ الشحن غير صالح' });
    }
    if (!['BANK_DEPOSIT', 'MONEY_TRANSFER'].includes(paymentMethod)) {
      return res.status(400).json({ error: 'طريقة الدفع يجب أن تكون إيداع حساب أو حوالة مالية' });
    }
    if (!receiptImageUrl) {
      return res.status(400).json({ error: 'يرجى إرفاق صورة سند الإيداع أو الحوالة ليتم التحقق وإضافة الرصيد' });
    }

    const id = `top_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const ins = await pool.query(
      `INSERT INTO wallet_topup_requests (id, user_id, amount_yer, payment_method, payment_reference, receipt_image_url, status)
       VALUES ($1, $2, $3, $4, $5, $6, 'PENDING_VERIFICATION') RETURNING id, amount_yer, payment_method, payment_reference, status, created_at`,
      [id, req.user.id, amount, paymentMethod, paymentReference, receiptImageUrl]
    );

    const admUsers = await pool.query("SELECT id FROM users WHERE role = 'ADMIN'");
    for (const adm of admUsers.rows) {
      await pool.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'طلب شحن محفظة بسند مرفق', $3, 'wallet')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, adm.id, `${req.user.name} طلب شحن محفظته بمبلغ ${amount} ر.ي`]
      );
    }

    const io = req.app.get('io');
    if (io) io.to('role:ADMIN').emit('wallet:topup_new', { id, userName: req.user.name, amount });

    return res.status(201).json({
      ok: true,
      pendingVerification: true,
      request: ins.rows[0],
      message: 'تم إرسال طلب الشحن وسند الإيداع للمراجعة، سيُضاف الرصيد لمحفظتك فور التحقق الإداري.',
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

module.exports = router;
