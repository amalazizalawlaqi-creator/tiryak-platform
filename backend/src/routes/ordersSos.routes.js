const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { checkPatientSafety } = require('../services/interactionEngine');
const { appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

const ORDER_TRANSITIONS = {
  PENDING: ['CONFIRMED', 'CANCELLED'],
  CONFIRMED: ['PROCESSING', 'CANCELLED'],
  PROCESSING: ['SHIPPED', 'DELIVERED', 'CANCELLED'],
  SHIPPED: ['DELIVERED'],
  DELIVERED: [],
  CANCELLED: [],
};

// Orders List with Business Privacy Isolation for Admin!
router.get('/orders', authenticateToken, async (req, res) => {
  try {
    const role = req.user.role;
    if (role === 'PATIENT') {
      const ordRes = await pool.query(
        `SELECT o.*, ph.name AS pharmacy_name, ph.governorate AS pharmacy_gov,
                COALESCE(json_agg(json_build_object('medicineId', oi.medicine_id, 'nameAr', m.name_ar, 'quantity', oi.quantity, 'unitPrice', oi.unit_price, 'batchNo', oi.batch_no)) FILTER (WHERE oi.id IS NOT NULL), '[]') AS items
         FROM orders o
         JOIN patients pat ON o.patient_id = pat.id
         JOIN pharmacies ph ON o.pharmacy_id = ph.id
         LEFT JOIN order_items oi ON o.id = oi.order_id
         LEFT JOIN medicines m ON oi.medicine_id = m.id
         WHERE pat.user_id = $1
         GROUP BY o.id, ph.name, ph.governorate
         ORDER BY o.created_at DESC`,
        [req.user.id]
      );
      return res.json(ordRes.rows);
    }

    if (role === 'PHARMACIST') {
      const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1', [req.user.id]);
      const pharmacyId = phRes.rows[0]?.pharmacy_id;
      if (!pharmacyId) return res.json([]);
      const ordRes = await pool.query(
        `SELECT o.*, u_pat.name AS patient_name, u_pat.phone AS patient_phone,
                COALESCE(json_agg(json_build_object('medicineId', oi.medicine_id, 'nameAr', m.name_ar, 'quantity', oi.quantity, 'unitPrice', oi.unit_price, 'batchNo', oi.batch_no)) FILTER (WHERE oi.id IS NOT NULL), '[]') AS items
         FROM orders o
         JOIN patients pat ON o.patient_id = pat.id
         JOIN users u_pat ON pat.user_id = u_pat.id
         LEFT JOIN order_items oi ON o.id = oi.order_id
         LEFT JOIN medicines m ON oi.medicine_id = m.id
         WHERE o.pharmacy_id = $1
         GROUP BY o.id, u_pat.name, u_pat.phone
         ORDER BY o.created_at DESC`,
        [pharmacyId]
      );
      return res.json(ordRes.rows);
    }

    // ADMIN: Business Privacy Mode — sees governance/delivery status & urgency WITHOUT private retail financial totals!
    if (role === 'ADMIN') {
      const ordRes = await pool.query(
        `SELECT o.id, o.order_number, o.pharmacy_id, ph.name AS pharmacy_name, o.governorate,
                o.urgency_level, o.service_type, o.status, o.created_at,
                NULL::double precision AS total_amount,
                TRUE AS financial_privacy_redacted
         FROM orders o
         JOIN pharmacies ph ON o.pharmacy_id = ph.id
         ORDER BY o.created_at DESC LIMIT 100`
      );
      return res.json(ordRes.rows);
    }

    return res.status(403).json({ error: 'غير مصرح' });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Atomic Order Creation with Zero Silent Fallbacks, Safety Check & FEFO Stock Deduction
router.post('/orders', authenticateToken, requireRoles('PATIENT', 'DOCTOR', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const {
      pharmacyId,
      items = [],
      deliveryAddress,
      governorate = 'صنعاء',
      serviceType = 'HOME_DELIVERY',
      paymentMethod = 'CASH_ON_DELIVERY',
      paymentReference = '',
      paymentReceiptImageUrl = '',
      urgencyLevel = 'NORMAL',
      prescriptionId = null,
      notes = '',
      confirmCriticalOverride = false,
    } = req.body || {};

    if (!pharmacyId || !deliveryAddress?.trim() || !Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'الصيدلية وعنوان التوصيل وقائمة الأدوية مطلوبة' });
    }

    // Strict patient & pharmacy resolution (NO silent LIMIT 1 fallback!)
    const patRes = await client.query('SELECT * FROM patients WHERE user_id = $1 LIMIT 1', [req.user.id]);
    if (patRes.rows.length === 0) return res.status(404).json({ error: 'ملف المريض غير موجود' });
    const patient = patRes.rows[0];

    const phRes = await client.query('SELECT * FROM pharmacies WHERE id = $1 AND is_verified = TRUE LIMIT 1', [pharmacyId]);
    if (phRes.rows.length === 0) return res.status(404).json({ error: 'الصيدلية المحددة غير موجودة أو غير معتمدة' });

    const medIds = items.map((i) => i.medicineId).filter(Boolean);
    const medsRes = await client.query('SELECT * FROM medicines WHERE id = ANY($1::text[])', [medIds]);
    const medsMap = Object.fromEntries(medsRes.rows.map((m) => [m.id, m]));

    // Run Drug-Interaction Safety Check (blocks CRITICAL allergy conflicts unless explicitly confirmed)
    const remRes = await client.query('SELECT medicine_name FROM reminders WHERE user_id = $1 AND is_active = TRUE', [req.user.id]);
    const safety = checkPatientSafety(patient, medsRes.rows, remRes.rows);
    if (safety.hasCritical && !confirmCriticalOverride) {
      const critMsgs = safety.warnings.filter((w) => w.severity === 'CRITICAL').map((w) => w.message).join(' | ');
      return res.status(422).json({
        error: `تم إيقاف الطلب تلقائياً لوجود تحذير حساسية/تداخل حرج: ${critMsgs}`,
        safety,
      });
    }

    await client.query('BEGIN');

    let totalAmount = 0;
    const preparedItems = [];

    for (const it of items) {
      const med = medsMap[it.medicineId];
      if (!med) {
        await client.query('ROLLBACK');
        return res.status(404).json({ error: `الدواء (${it.medicineId}) غير مسجل` });
      }
      const qty = Number(it.quantity || 1);
      if (!Number.isInteger(qty) || qty <= 0) {
        await client.query('ROLLBACK');
        return res.status(400).json({ error: 'الكمية غير صالحة' });
      }

      // Lock inventory row & check real stock
      const invRes = await client.query(
        'SELECT * FROM pharmacy_inventory WHERE pharmacy_id = $1 AND medicine_id = $2 FOR UPDATE',
        [pharmacyId, med.id]
      );
      if (invRes.rows.length === 0 || !invRes.rows[0].is_available || invRes.rows[0].stock_quantity < qty) {
        await client.query('ROLLBACK');
        return res.status(409).json({
          error: `الكمية المطلوبة من (${med.name_ar}) غير متوفرة حالياً في هذه الصيدلية (أو معزولة حرارياً).`,
        });
      }

      const inv = invRes.rows[0];
      const unitPrice = Math.round(Number(inv.unit_price) * (1 - Number(inv.discount_percent || 0) / 100));
      const costPrice = Number(inv.cost_price || Math.round(unitPrice * 0.78));
      totalAmount += unitPrice * qty;

      // Atomic stock decrement
      await client.query(
        'UPDATE pharmacy_inventory SET stock_quantity = stock_quantity - $1, is_available = (stock_quantity - $1 > 0), updated_at = NOW() WHERE id = $2',
        [qty, inv.id]
      );

      // FEFO Batch selection (earliest valid non-expired & thermally safe batch)
      let batchId = null;
      let batchNo = null;
      const bRes = await client.query(
        `SELECT id, batch_no FROM pharmacy_batches
         WHERE pharmacy_id = $1 AND medicine_id = $2 AND remaining_quantity >= $3 AND thermal_status != 'COMPROMISED' AND expiry_date >= CURRENT_DATE
         ORDER BY expiry_date ASC LIMIT 1 FOR UPDATE`,
        [pharmacyId, med.id, qty]
      );
      if (bRes.rows[0]) {
        batchId = bRes.rows[0].id;
        batchNo = bRes.rows[0].batch_no;
        await client.query('UPDATE pharmacy_batches SET remaining_quantity = remaining_quantity - $1, updated_at = NOW() WHERE id = $2', [qty, batchId]);
      }

      preparedItems.push({ medicineId: med.id, batchId, batchNo, quantity: qty, unitPrice, costPrice });
    }

    const deliveryFee = serviceType === 'HOME_DELIVERY' ? 500 : 0;
    totalAmount += deliveryFee;
    const isPendingTransfer = ['BANK_TRANSFER', 'BANK_DEPOSIT', 'MONEY_TRANSFER'].includes(paymentMethod);
    const paymentStatus = paymentMethod === 'WALLET' ? 'PAID' : (isPendingTransfer ? 'PENDING_VERIFICATION' : 'UNPAID');

    const orderId = `ord_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const orderNumber = `TRK-${new Date().getFullYear()}-${crypto.randomInt(100000, 1000000)}`;
    const pickupQrToken = `PKP-${orderNumber}-${crypto.randomBytes(3).toString('hex').toUpperCase()}`;

    if (paymentMethod === 'WALLET') {
      await client.query('INSERT INTO wallets (user_id, available_balance, held_balance) VALUES ($1, 0, 0) ON CONFLICT (user_id) DO NOTHING', [req.user.id]);
      const wRes = await client.query('SELECT available_balance FROM wallets WHERE user_id = $1 FOR UPDATE', [req.user.id]);
      const bal = Number(wRes.rows[0]?.available_balance || 0);
      if (bal < totalAmount) {
        await client.query('ROLLBACK');
        return res.status(402).json({ error: `رصيد المحفظة (${bal} ر.ي) غير كافٍ لإتمام الطلب (${totalAmount} ر.ي)` });
      }
      await client.query('UPDATE wallets SET available_balance = available_balance - $1, updated_at = NOW() WHERE user_id = $2', [totalAmount, req.user.id]);
      await client.query(
        `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
         VALUES ($1, $2, 'ORDER_PAYMENT', $3, $4, 'دفع قيمة طلب دوائي عبر المحفظة')`,
        [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, req.user.id, totalAmount, orderNumber]
      );
    }

    const ordIns = await client.query(
      `INSERT INTO orders (
        id, order_number, patient_id, pharmacy_id, prescription_id, urgency_level,
        service_type, payment_method, payment_reference, payment_receipt_image_url, payment_status, governorate, delivery_address, delivery_fee, pickup_qr_token, total_amount, status, notes
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,'PENDING',$17) RETURNING *`,
      [orderId, orderNumber, patient.id, pharmacyId, prescriptionId, urgencyLevel, serviceType, paymentMethod, String(paymentReference || '').trim(), String(paymentReceiptImageUrl || ''), paymentStatus, governorate, deliveryAddress.trim(), deliveryFee, pickupQrToken, totalAmount, notes]
    );

    for (const pi of preparedItems) {
      await client.query(
        `INSERT INTO order_items (id, order_id, medicine_id, batch_id, batch_no, quantity, unit_price, cost_price)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`,
        [`oi_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, orderId, pi.medicineId, pi.batchId, pi.batchNo, pi.quantity, pi.unitPrice, pi.costPrice]
      );
    }

    const payLabel = paymentMethod === 'BANK_DEPOSIT'
      ? 'إيداع حساب'
      : (paymentMethod === 'MONEY_TRANSFER' ? 'حوالة مالية' : (paymentMethod === 'WALLET' ? 'محفظة ترياق' : 'كاش وقت الاستلام'));
    const svcLabel = serviceType === 'HOME_DELIVERY' ? 'مع التوصيل' : 'بدون توصيل (استلام)';
    const phmUsers = await client.query('SELECT user_id FROM pharmacists WHERE pharmacy_id = $1', [pharmacyId]);
    for (const pu of phmUsers.rows) {
      await client.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'طلب شراء دواء جديد', $3, 'order')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, pu.user_id, `عميل ${req.user.name} طلب شراء (${orderNumber}) • الدفع: ${payLabel} • ${svcLabel} • الإجمالي: ${totalAmount} ر.ي`]
      );
    }

    await appendAuditLog({ userId: req.user.id, action: 'ORDER_CREATED', resource: `order:${orderNumber}`, details: { pharmacyId, urgencyLevel, deliveryFee, paymentMethod } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) {
      io.to(`pharmacy:${pharmacyId}`).to('role:ADMIN').emit('order:new', { orderId, orderNumber, pharmacyId, urgencyLevel, paymentMethod, serviceType });
    }

    return res.status(201).json({ order: ordIns.rows[0], safety });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

router.patch('/orders/:id/status', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { id } = req.params;
    const nextStatus = String(req.body?.status || '').toUpperCase();
    await client.query('BEGIN');
    const oRes = await client.query('SELECT * FROM orders WHERE id = $1 FOR UPDATE', [id]);
    if (oRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'الطلب غير موجود' });
    }
    const order = oRes.rows[0];

    // Enforce pharmacy ownership for PHARMACIST (prevent IDOR across pharmacies)
    if (req.user.role === 'PHARMACIST') {
      const phRes = await client.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
      if (phRes.rows[0]?.pharmacy_id !== order.pharmacy_id) {
        await client.query('ROLLBACK');
        return res.status(403).json({ error: 'غير مصرح لك بتعديل طلب صيدلية أخرى' });
      }
    }

    const allowed = ORDER_TRANSITIONS[order.status] || [];
    if (!allowed.includes(nextStatus)) {
      await client.query('ROLLBACK');
      return res.status(400).json({ error: `لا يمكن الانتقال من ${order.status} إلى ${nextStatus}` });
    }

    // Restore inventory & FEFO batch stock atomically if order is cancelled!
    if (nextStatus === 'CANCELLED') {
      const oiRes = await client.query('SELECT * FROM order_items WHERE order_id = $1', [order.id]);
      for (const item of oiRes.rows) {
        await client.query(
          `UPDATE pharmacy_inventory SET stock_quantity = stock_quantity + $1, is_available = TRUE, updated_at = NOW()
           WHERE pharmacy_id = $2 AND medicine_id = $3`,
          [item.quantity, order.pharmacy_id, item.medicine_id]
        );
        if (item.batch_id) {
          await client.query(
            `UPDATE pharmacy_batches SET remaining_quantity = remaining_quantity + $1, updated_at = NOW() WHERE id = $2`,
            [item.quantity, item.batch_id]
          );
        }
      }
      if (order.payment_method === 'WALLET' && Number(order.total_amount) > 0) {
        const patU = await client.query('SELECT user_id FROM patients WHERE id = $1', [order.patient_id]);
        if (patU.rows[0]?.user_id) {
          await client.query('UPDATE wallets SET available_balance = available_balance + $1, updated_at = NOW() WHERE user_id = $2', [order.total_amount, patU.rows[0].user_id]);
          await client.query(
            `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
             VALUES ($1, $2, 'ESCROW_REFUND', $3, $4, 'استرداد قيمة طلب ملغى إلى المحفظة')`,
            [`wtx_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patU.rows[0].user_id, order.total_amount, order.order_number]
          );
        }
      }
    }

    const customMsg = (req.body?.fulfillmentMessage || '').trim();
    const isDelivery = order.service_type === 'HOME_DELIVERY';
    let autoMsg = customMsg || order.fulfillment_message || '';
    if (!customMsg) {
      if (nextStatus === 'CONFIRMED' || nextStatus === 'PROCESSING' || nextStatus === 'SHIPPED') {
        autoMsg = isDelivery
          ? 'تم التحقق من طلبك: الطلب جاهز وجاري توصيله إليك.'
          : 'تم التحقق من طلبك: الطلب جاهز ويمكنك الحضور لاستلامه من الصيدلية.';
      } else if (nextStatus === 'DELIVERED') {
        autoMsg = 'تم تسليم الطلب بنجاح. نتمنى لك دوام الصحة!';
      } else if (nextStatus === 'CANCELLED') {
        autoMsg = 'تم إلغاء الطلب وإعادة الكمية للمخزون.';
      }
    }

    const upd = await client.query(
      `UPDATE orders SET status = $1,
        payment_status = CASE WHEN $2::boolean THEN 'PAID' ELSE payment_status END,
        payment_confirmed_by = CASE WHEN $2::boolean THEN $3 ELSE payment_confirmed_by END,
        payment_confirmed_at = CASE WHEN $2::boolean THEN NOW() ELSE payment_confirmed_at END,
        fulfillment_message = $4,
        updated_at = NOW()
       WHERE id = $5 RETURNING *`,
      [nextStatus, Boolean(req.body?.confirmPayment), req.user.name, autoMsg, id]
    );
    const patU = await client.query('SELECT user_id FROM patients WHERE id = $1', [order.patient_id]);
    const patientUserId = patU.rows[0]?.user_id;
    if (patientUserId && autoMsg) {
      await client.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, $3, $4, 'order')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patientUserId, `حالة الطلب ${order.order_number}`, autoMsg]
      );
    }

    await appendAuditLog({ userId: req.user.id, action: 'ORDER_STATUS_UPDATED', resource: `order:${order.order_number}`, details: { from: order.status, to: nextStatus } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) {
      const target = io.to(`pharmacy:${order.pharmacy_id}`);
      if (patientUserId) target.to(`user:${patientUserId}`);
      target.emit('order:status', { orderId: id, orderNumber: order.order_number, status: nextStatus, message: autoMsg });
    }
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Pharmacist Confirms Payment & Delivery/Pickup Fulfillment for an Order
router.patch('/orders/:id/payment', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const { id } = req.params;
    const { paymentStatus = 'PAID', serviceType, status: reqStatus, fulfillmentMessage } = req.body || {};
    const oRes = await pool.query('SELECT * FROM orders WHERE id = $1', [id]);
    if (oRes.rows.length === 0) return res.status(404).json({ error: 'الطلب غير موجود' });
    const order = oRes.rows[0];

    if (req.user.role === 'PHARMACIST') {
      const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
      if (phRes.rows[0]?.pharmacy_id !== order.pharmacy_id) {
        return res.status(403).json({ error: 'غير مصرح لك بتعديل طلب صيدلية أخرى' });
      }
    }

    let nextDeliveryFee = Number(order.delivery_fee || 0);
    let nextTotal = Number(order.total_amount || 0);
    let nextService = order.service_type;
    if (serviceType && ['HOME_DELIVERY', 'PICKUP'].includes(serviceType) && serviceType !== order.service_type) {
      const itemsSubtotal = Math.max(0, nextTotal - nextDeliveryFee);
      nextService = serviceType;
      nextDeliveryFee = serviceType === 'HOME_DELIVERY' ? 500 : 0;
      nextTotal = itemsSubtotal + nextDeliveryFee;
    }

    let nextOrderStatus = order.status;
    if (reqStatus && ['CONFIRMED', 'PROCESSING', 'SHIPPED', 'DELIVERED'].includes(String(reqStatus).toUpperCase())) {
      nextOrderStatus = String(reqStatus).toUpperCase();
    } else if (paymentStatus === 'PAID' && order.status === 'PENDING') {
      nextOrderStatus = nextService === 'HOME_DELIVERY' ? 'SHIPPED' : 'CONFIRMED';
    }

    const autoMsg = fulfillmentMessage?.trim()
      ? fulfillmentMessage.trim()
      : (paymentStatus === 'PAID'
          ? (nextService === 'HOME_DELIVERY'
              ? 'تم التحقق من الدفع بنجاح: طلبك جاهز وجاري توصيله إليك.'
              : 'تم التحقق من الدفع بنجاح: طلبك جاهز ويمكنك الحضور لاستلامه من الصيدلية.')
          : order.fulfillment_message || '');

    const upd = await pool.query(
      `UPDATE orders
       SET payment_status = $1,
           payment_confirmed_by = $2,
           payment_confirmed_at = NOW(),
           service_type = $3,
           delivery_fee = $4,
           total_amount = $5,
           status = $6,
           fulfillment_message = $7,
           updated_at = NOW()
       WHERE id = $8 RETURNING *`,
      [paymentStatus, req.user.name, nextService, nextDeliveryFee, nextTotal, nextOrderStatus, autoMsg, id]
    );

    const patU = await pool.query('SELECT user_id FROM patients WHERE id = $1', [order.patient_id]);
    const patientUserId = patU.rows[0]?.user_id;
    if (patientUserId && autoMsg) {
      await pool.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, $3, $4, 'order')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patientUserId, `تحديث الطلب ${order.order_number}`, autoMsg]
      );
      const io = req.app.get('io');
      if (io) {
        io.to(`user:${patientUserId}`).to(`pharmacy:${order.pharmacy_id}`).emit('order:status', {
          orderId: id,
          orderNumber: order.order_number,
          status: nextOrderStatus,
          paymentStatus,
          message: autoMsg,
        });
      }
    }

    await appendAuditLog({ userId: req.user.id, action: 'ORDER_PAYMENT_CONFIRMED', resource: `order:${order.order_number}`, details: { paymentStatus, serviceType: nextService, status: nextOrderStatus } });
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Medicine Availability Inquiries (Non-purchase stock check with specific/nearest pharmacy)
router.get('/inquiries', authenticateToken, async (req, res) => {
  try {
    let query = `
      SELECT ai.*, u_pat.name AS patient_name, u_pat.phone AS patient_phone,
             ph.name AS pharmacy_name, ph.governorate AS pharmacy_gov, ph.address AS pharmacy_address
      FROM availability_inquiries ai
      JOIN patients pat ON ai.patient_id = pat.id
      JOIN users u_pat ON pat.user_id = u_pat.id
      LEFT JOIN pharmacies ph ON ai.pharmacy_id = ph.id
    `;
    const params = [];
    if (req.user.role === 'PATIENT') {
      params.push(req.user.id);
      query += ' WHERE pat.user_id = $1';
    } else if (req.user.role === 'PHARMACIST') {
      const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
      const pId = phRes.rows[0]?.pharmacy_id || '';
      params.push(pId);
      query += ' WHERE ai.pharmacy_id = $1 OR ai.pharmacy_id IS NULL';
    }
    query += ' ORDER BY ai.created_at DESC LIMIT 60';
    const rRes = await pool.query(query, params);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/inquiries', authenticateToken, requireRoles('PATIENT', 'ADMIN'), async (req, res) => {
  try {
    const { pharmacyId = null, medicineId = null, medicineName, governorate = 'صنعاء', quantity = 1, notes = '' } = req.body || {};
    if (!medicineName?.trim()) return res.status(400).json({ error: 'اسم الدواء المطلوب للاستفسار عن توفره مطلوب' });

    const patRes = await pool.query('SELECT id FROM patients WHERE user_id = $1 LIMIT 1', [req.user.id]);
    const patientId = patRes.rows[0]?.id;
    if (!patientId) return res.status(404).json({ error: 'ملف المريض غير موجود' });

    const id = `inq_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const ins = await pool.query(
      `INSERT INTO availability_inquiries (id, patient_id, pharmacy_id, medicine_id, medicine_name, governorate, quantity, notes, status)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'PENDING') RETURNING *`,
      [id, patientId, pharmacyId || null, medicineId || null, medicineName.trim(), governorate, Math.max(1, Number(quantity || 1)), notes.trim()]
    );

    if (pharmacyId) {
      const phmUsers = await pool.query('SELECT user_id FROM pharmacists WHERE pharmacy_id = $1', [pharmacyId]);
      for (const pu of phmUsers.rows) {
        await pool.query(
          `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, 'استفسار عن توفر دواء', $3, 'inquiry')`,
          [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, pu.user_id, `عميل يستفسر عن توفر: ${medicineName.trim()} (الكمية: ${quantity})`]
        );
      }
    }

    const io = req.app.get('io');
    if (io) {
      const t = pharmacyId ? io.to(`pharmacy:${pharmacyId}`) : io.to('role:PHARMACIST');
      t.emit('inquiry:new', { id, medicineName: medicineName.trim(), pharmacyId, governorate });
    }
    res.status(201).json(ins.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.patch('/inquiries/:id/reply', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const { id } = req.params;
    const { isAvailable = true, unitPriceYer = null, replyMessage = '' } = req.body || {};
    const inqRes = await pool.query('SELECT * FROM availability_inquiries WHERE id = $1', [id]);
    if (inqRes.rows.length === 0) return res.status(404).json({ error: 'الاستفسار غير موجود' });
    const inq = inqRes.rows[0];

    let pharmId = inq.pharmacy_id;
    let pharmName = 'الصيدلية';
    if (req.user.role === 'PHARMACIST') {
      const phRes = await pool.query(
        `SELECT p.pharmacy_id, ph.name FROM pharmacists p JOIN pharmacies ph ON p.pharmacy_id = ph.id WHERE p.user_id = $1 LIMIT 1`,
        [req.user.id]
      );
      const myPharmId = phRes.rows[0]?.pharmacy_id;
      if (inq.pharmacy_id && inq.pharmacy_id !== myPharmId) {
        return res.status(403).json({ error: 'غير مصرح لك بالرد على استفسار موجه لصيدلية أخرى' });
      }
      pharmId = myPharmId;
      pharmName = phRes.rows[0]?.name || 'الصيدلية';
    }

    const nextStatus = isAvailable ? 'AVAILABLE' : 'UNAVAILABLE';
    const priceNum = unitPriceYer !== null && unitPriceYer !== '' ? Number(unitPriceYer) : null;
    const defaultReply = isAvailable
      ? `متوفر لدينا في ${pharmName}${priceNum ? ` بسعر ${priceNum} ر.ي` : ''} ويمكنك إتمام الشراء الآن.`
      : `نعتذر، الدواء غير متوفر حالياً في ${pharmName}.`;
    const finalReply = replyMessage.trim() || defaultReply;

    const upd = await pool.query(
      `UPDATE availability_inquiries
       SET pharmacy_id = COALESCE(pharmacy_id, $1),
           status = $2,
           unit_price_yer = $3,
           pharmacy_reply = $4,
           replied_by = $5,
           replied_at = NOW()
       WHERE id = $6 RETURNING *`,
      [pharmId, nextStatus, priceNum, finalReply, req.user.name, id]
    );

    const patU = await pool.query('SELECT user_id FROM patients WHERE id = $1', [inq.patient_id]);
    const patientUserId = patU.rows[0]?.user_id;
    if (patientUserId) {
      await pool.query(
        `INSERT INTO notifications (id, user_id, title, body, type) VALUES ($1, $2, $3, $4, 'inquiry')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patientUserId, `رد الصيدلية على استفسار: ${inq.medicine_name}`, finalReply]
      );
      const io = req.app.get('io');
      if (io) {
        io.to(`user:${patientUserId}`).emit('inquiry:reply', {
          id,
          medicineName: inq.medicine_name,
          status: nextStatus,
          unitPriceYer: priceNum,
          reply: finalReply,
        });
      }
    }
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Emergency SOS Broadcasts & Claims
router.get('/sos', authenticateToken, async (req, res) => {
  try {
    let query = `
      SELECT s.*, u.name AS patient_name, u.phone AS patient_phone, ph.name AS claimed_pharmacy_name, ph.governorate AS claimed_pharmacy_gov
      FROM sos_requests s
      JOIN patients pat ON s.patient_id = pat.id
      JOIN users u ON pat.user_id = u.id
      LEFT JOIN pharmacies ph ON s.claimed_by_pharmacy_id = ph.id
    `;
    const params = [];
    if (req.user.role === 'PATIENT') {
      params.push(req.user.id);
      query += ' WHERE pat.user_id = $1';
    }
    query += ' ORDER BY s.created_at DESC LIMIT 50';
    const rRes = await pool.query(query, params);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/sos', authenticateToken, requireRoles('PATIENT', 'DOCTOR', 'ADMIN'), async (req, res) => {
  try {
    const { medicineId = null, medicineName, governorate = 'صنعاء', quantity = 1, notes = '', patientId: bodyPatId } = req.body || {};
    if (!medicineName?.trim()) return res.status(400).json({ error: 'اسم الدواء المطلوب للطوارئ مطلوب' });

    let patientId = bodyPatId;
    if (req.user.role === 'PATIENT') {
      const patRes = await pool.query('SELECT id FROM patients WHERE user_id = $1 LIMIT 1', [req.user.id]);
      patientId = patRes.rows[0]?.id;
    }
    if (!patientId) return res.status(400).json({ error: 'يرجى تحديد معرف المريض لإرسال نداء الطوارئ' });
    const id = `sos_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;

    const ins = await pool.query(
      `INSERT INTO sos_requests (id, patient_id, medicine_id, medicine_name, governorate, quantity, notes, status)
       VALUES ($1,$2,$3,$4,$5,$6,$7,'BROADCASTING') RETURNING *`,
      [id, patientId, medicineId, medicineName.trim(), governorate, Number(quantity), notes]
    );

    const io = req.app.get('io');
    if (io) {
      io.to('role:PHARMACIST').to('role:ADMIN').emit('sos:broadcast', {
        id,
        medicineName: medicineName.trim(),
        governorate,
        quantity: Number(quantity),
        createdAt: new Date().toISOString(),
      });
    }

    await appendAuditLog({ userId: req.user.id, action: 'SOS_BROADCAST', resource: `sos:${id}`, details: { medicineName, governorate } });
    res.status(201).json(ins.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/sos/:id/claim', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { id } = req.params;
    const phRes = await client.query(
      `SELECT p.pharmacy_id, p.is_verified, ph.name AS pharmacy_name, ph.is_verified AS pharm_verified
       FROM pharmacists p JOIN pharmacies ph ON p.pharmacy_id = ph.id
       WHERE p.user_id = $1 LIMIT 1`,
      [req.user.id]
    );
    const pharmacyId = req.user.role === 'PHARMACIST' ? phRes.rows[0]?.pharmacy_id : req.body?.pharmacyId;
    if (!pharmacyId) return res.status(400).json({ error: 'الصيدلية غير محددة' });
    if (req.user.role === 'PHARMACIST' && (!phRes.rows[0]?.is_verified || !phRes.rows[0]?.pharm_verified)) {
      return res.status(403).json({ error: 'حساب الصيدلية بانتظار اعتماد الإدارة للاستجابة لنداءات الطوارئ' });
    }

    await client.query('BEGIN');
    const sRes = await client.query('SELECT * FROM sos_requests WHERE id = $1 FOR UPDATE', [id]);
    if (sRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'طلب الطوارئ غير موجود' });
    }
    if (sRes.rows[0].status !== 'BROADCASTING') {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'تم حجز وتلبية نداء الطوارئ هذا بالفعل من صيدلية أخرى' });
    }

    const upd = await client.query(
      `UPDATE sos_requests SET status = 'CLAIMED', claimed_by_pharmacy_id = $1, claimed_at = NOW() WHERE id = $2 RETURNING *`,
      [pharmacyId, id]
    );
    const patU = await client.query('SELECT user_id FROM patients WHERE id = $1', [sRes.rows[0].patient_id]);
    const patientUserId = patU.rows[0]?.user_id;
    if (patientUserId) {
      const pharmName = phRes.rows[0]?.pharmacy_name || 'صيدلية معتمدة';
      await client.query(
        `INSERT INTO notifications (id, user_id, title, body, type)
         VALUES ($1, $2, 'تمت الاستجابة لنداء الطوارئ SOS', $3, 'sos')`,
        [`notif_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, patientUserId, `أعلنت ${pharmName} توفر دواء (${sRes.rows[0].medicine_name}) لطلبك العاجل.`]
      );
    }
    await appendAuditLog({ userId: req.user.id, action: 'SOS_CLAIMED', resource: `sos:${id}`, details: { pharmacyId } }, client);
    await client.query('COMMIT');

    const io = req.app.get('io');
    if (io) {
      const t = io.to('role:PHARMACIST').to('role:ADMIN');
      if (patientUserId) t.to(`user:${patientUserId}`);
      t.emit('sos:claimed', { id, pharmacyId });
    }
    res.json(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Inter-Pharmacy Cold-Chain Transfers (Real Stock Transfer + Thermal Gate!)
router.get('/shipments', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    let query = `
      SELECT sh.*, m.name_ar AS medicine_name,
             p1.name AS from_pharmacy_name, p1.governorate AS from_gov,
             p2.name AS to_pharmacy_name, p2.governorate AS to_gov
      FROM pharmacy_shipments sh
      JOIN medicines m ON sh.medicine_id = m.id
      JOIN pharmacies p1 ON sh.from_pharmacy_id = p1.id
      JOIN pharmacies p2 ON sh.to_pharmacy_id = p2.id
    `;
    const params = [];
    if (req.user.role === 'PHARMACIST') {
      const phRes = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
      const pId = phRes.rows[0]?.pharmacy_id || '';
      params.push(pId);
      query += ' WHERE sh.from_pharmacy_id = $1 OR sh.to_pharmacy_id = $1';
    }
    query += ' ORDER BY sh.created_at DESC';
    const rRes = await pool.query(query, params);
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/shipments', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    let { fromPharmacyId, toPharmacyId, medicineId, batchNo, quantity, dispatchTempC = 4.5 } = req.body || {};
    if (req.user.role === 'PHARMACIST') {
      const phRes = await client.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
      fromPharmacyId = phRes.rows[0]?.pharmacy_id;
    }
    const qty = Number(quantity);
    if (!fromPharmacyId || !toPharmacyId || !medicineId || !batchNo || !Number.isInteger(qty) || qty <= 0) {
      return res.status(400).json({ error: 'بيانات الشحنة بين الصيدليات غير مكتملة' });
    }
    if (fromPharmacyId === toPharmacyId) {
      return res.status(400).json({ error: 'لا يمكن التحويل لنفس الصيدلية' });
    }

    await client.query('BEGIN');
    const bRes = await client.query(
      `SELECT * FROM pharmacy_batches WHERE pharmacy_id = $1 AND medicine_id = $2 AND batch_no = $3 AND remaining_quantity >= $4 AND thermal_status != 'COMPROMISED' FOR UPDATE`,
      [fromPharmacyId, medicineId, batchNo, qty]
    );
    if (bRes.rows.length > 0) {
      await client.query('UPDATE pharmacy_batches SET remaining_quantity = remaining_quantity - $1, updated_at = NOW() WHERE id = $2', [qty, bRes.rows[0].id]);
      await client.query('UPDATE pharmacy_inventory SET stock_quantity = GREATEST(0, stock_quantity - $1), updated_at = NOW() WHERE pharmacy_id = $2 AND medicine_id = $3', [qty, fromPharmacyId, medicineId]);
    }

    const id = `shp_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const trackingNo = `TRK-SHP-${crypto.randomInt(10000, 100000)}`;
    const ins = await client.query(
      `INSERT INTO pharmacy_shipments (id, tracking_no, from_pharmacy_id, to_pharmacy_id, medicine_id, batch_no, quantity, dispatch_temp_c, status)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,'IN_TRANSIT') RETURNING *`,
      [id, trackingNo, fromPharmacyId, toPharmacyId, medicineId, batchNo, qty, Number(dispatchTempC)]
    );
    await appendAuditLog({ userId: req.user.id, action: 'INTER_PHARMACY_TRANSFER_DISPATCH', resource: `shipment:${trackingNo}`, details: { fromPharmacyId, toPharmacyId, medicineId, qty } }, client);
    await client.query('COMMIT');
    res.status(201).json(ins.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

router.patch('/shipments/:id/receive', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const { arrivalTempC = 5.0 } = req.body || {};
    const temp = Number(arrivalTempC);
    const status = temp >= 2.0 && temp <= 8.0 ? 'RECEIVED_SAFE' : 'REJECTED_THERMAL';

    await client.query('BEGIN');
    const shRes = await client.query('SELECT * FROM pharmacy_shipments WHERE id = $1 FOR UPDATE', [req.params.id]);
    if (shRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'الشحنة غير موجودة' });
    }
    const shp = shRes.rows[0];
    if (shp.status !== 'IN_TRANSIT') {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'تم البت في استلام هذه الشحنة مسبقاً' });
    }

    const upd = await client.query(
      `UPDATE pharmacy_shipments SET arrival_temp_c = $1, status = $2, received_at = NOW() WHERE id = $3 RETURNING *`,
      [temp, status, req.params.id]
    );

    if (status === 'RECEIVED_SAFE') {
      const medRes = await client.query('SELECT reference_price_yer FROM medicines WHERE id = $1', [shp.medicine_id]);
      const price = Number(medRes.rows[0]?.reference_price_yer || 5000);
      await client.query(
        `INSERT INTO pharmacy_inventory (id, pharmacy_id, medicine_id, unit_price, stock_quantity, is_available)
         VALUES ($1,$2,$3,$4,$5,TRUE)
         ON CONFLICT (pharmacy_id, medicine_id) DO UPDATE SET
           stock_quantity = pharmacy_inventory.stock_quantity + EXCLUDED.stock_quantity,
           is_available = TRUE, updated_at = NOW()`,
        [`inv_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, shp.to_pharmacy_id, shp.medicine_id, price, shp.quantity]
      );
      await client.query(
        `INSERT INTO pharmacy_batches (id, pharmacy_id, medicine_id, batch_no, supplier_name, quantity, remaining_quantity, expiry_date, arrival_temp_c, mkt_celsius, thermal_status, qr_code_token)
         VALUES ($1,$2,$3,$4,'تحويل مبرد بين الصيدليات',$5,$5,'2027-12-31',$6,$6,'SAFE',$7)`,
        [`bat_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, shp.to_pharmacy_id, shp.medicine_id, shp.batch_no, shp.quantity, temp, `QR-TRF-${shp.batch_no}-${crypto.randomBytes(2).toString('hex').toUpperCase()}`]
      );
    }

    await appendAuditLog({ userId: req.user.id, action: 'INTER_PHARMACY_TRANSFER_RECEIVE', resource: `shipment:${shp.tracking_no}`, details: { status, arrivalTempC: temp } }, client);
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
