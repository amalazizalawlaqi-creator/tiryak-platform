const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

async function getPharmacistPharmId(userId) {
  const res = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [userId]);
  return res.rows[0]?.pharmacy_id || null;
}

// 1. Get Full Inventory for Pharmacist (with Cost Price, Margin, Expiry & Stock Status)
router.get('/inventory', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const pharmacyId =
      req.user.role === 'PHARMACIST' ? await getPharmacistPharmId(req.user.id) : req.query.pharmacyId;
    if (!pharmacyId) return res.status(400).json({ error: 'الصيدلية غير مرتبطة بالحساب' });

    const rRes = await pool.query(
      `SELECT pi.*, m.name_ar, m.name_en, m.scientific_name, m.category, m.dosage_form,
              m.strength, m.storage_condition, m.requires_cold_chain, m.requires_prescription,
              m.is_rare_medicine, m.barcode, m.reference_price_yer, m.rare_disease_target, m.usage_instructions,
              COALESCE(
                (SELECT b.thermal_status FROM pharmacy_batches b
                 WHERE b.pharmacy_id = pi.pharmacy_id AND b.medicine_id = pi.medicine_id AND b.remaining_quantity > 0
                 ORDER BY b.expiry_date ASC LIMIT 1),
                'SAFE'
              ) AS batch_thermal_status
       FROM pharmacy_inventory pi
       JOIN medicines m ON pi.medicine_id = m.id
       WHERE pi.pharmacy_id = $1
       ORDER BY m.name_ar ASC`,
      [pharmacyId]
    );
    res.json(rRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 2. Add New Medicine (or Link Existing Catalog Medicine) to Pharmacy Inventory
router.post('/medicines', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  const client = await pool.connect();
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const {
      medicineId,
      nameAr,
      nameEn = '',
      scientificName = '',
      category = 'عام وتخصصي',
      dosageForm = 'أقراص',
      strength = '500mg',
      rareDiseaseTarget = '',
      storageCondition = 'يحفظ في درجة حرارة الغرفة (أقل من 25°م)',
      requiresColdChain = false,
      requiresPrescription = false,
      isRareMedicine = false,
      costPrice = 0,
      unitPrice,
      discountPercent = 0,
      stockQuantity = 10,
      expiryDate = '2027-12-31',
    } = req.body || {};

    if ((!medicineId && !nameAr?.trim()) || unitPrice === undefined) {
      return res.status(400).json({ error: 'اسم الدواء وسعر البيع مطلوبان' });
    }

    await client.query('BEGIN');

    let targetMedId = medicineId;
    if (!targetMedId) {
      targetMedId = `med_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
      await client.query(
        `INSERT INTO medicines (
          id, name_ar, name_en, scientific_name, category, rare_disease_target,
          dosage_form, strength, storage_condition, requires_cold_chain, requires_prescription,
          is_rare_medicine, reference_price_yer
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)`,
        [
          targetMedId,
          nameAr.trim(),
          (nameEn || nameAr).trim(),
          (scientificName || nameEn || nameAr).trim(),
          category,
          rareDiseaseTarget || 'استخدام علاجي',
          dosageForm,
          strength,
          storageCondition,
          Boolean(requiresColdChain),
          Boolean(requiresPrescription),
          Boolean(isRareMedicine),
          Number(unitPrice),
        ]
      );
    }

    const invId = `inv_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const invRes = await client.query(
      `INSERT INTO pharmacy_inventory (
        id, pharmacy_id, medicine_id, cost_price, unit_price, discount_percent, stock_quantity, expiry_date, is_available
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
      ON CONFLICT (pharmacy_id, medicine_id) DO UPDATE SET
        cost_price = EXCLUDED.cost_price,
        unit_price = EXCLUDED.unit_price,
        discount_percent = EXCLUDED.discount_percent,
        stock_quantity = EXCLUDED.stock_quantity,
        expiry_date = EXCLUDED.expiry_date,
        is_available = (EXCLUDED.stock_quantity > 0),
        updated_at = NOW()
      RETURNING *`,
      [
        invId,
        pharmacyId,
        targetMedId,
        Number(costPrice || 0),
        Number(unitPrice),
        Number(discountPercent || 0),
        Number(stockQuantity || 0),
        expiryDate || '2027-12-31',
        Number(stockQuantity || 0) > 0,
      ]
    );

    await client.query('COMMIT');
    res.status(201).json(invRes.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// 3. Update Medicine Price / Cost / Stock / Expiry in Pharmacy Inventory
router.put('/medicines/:medicineId', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const { medicineId } = req.params;
    const { costPrice, unitPrice, discountPercent, stockQuantity, expiryDate, isAvailable } = req.body || {};

    const upd = await pool.query(
      `UPDATE pharmacy_inventory SET
        cost_price = COALESCE($1, cost_price),
        unit_price = COALESCE($2, unit_price),
        discount_percent = COALESCE($3, discount_percent),
        stock_quantity = COALESCE($4, stock_quantity),
        expiry_date = COALESCE($5, expiry_date),
        is_available = COALESCE($6, (COALESCE($4, stock_quantity) > 0)),
        updated_at = NOW()
       WHERE pharmacy_id = $7 AND medicine_id = $8
       RETURNING *`,
      [
        costPrice !== undefined ? Number(costPrice) : null,
        unitPrice !== undefined ? Number(unitPrice) : null,
        discountPercent !== undefined ? Number(discountPercent) : null,
        stockQuantity !== undefined ? Number(stockQuantity) : null,
        expiryDate || null,
        isAvailable !== undefined ? Boolean(isAvailable) : null,
        pharmacyId,
        medicineId,
      ]
    );

    if (upd.rows.length === 0) return res.status(404).json({ error: 'الدواء غير موجود في مخزون الصيدلية' });
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 4. Delete Medicine from Pharmacy Display & Inventory
router.delete('/medicines/:medicineId', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const del = await pool.query(
      'DELETE FROM pharmacy_inventory WHERE pharmacy_id = $1 AND medicine_id = $2 RETURNING id',
      [pharmacyId, req.params.medicineId]
    );
    if (del.rows.length === 0) return res.status(404).json({ error: 'الدواء غير موجود في مخزون الصيدلية' });
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 5. POS Cashier Direct Sale (Atomic Stock Deduction + Invoice + Profit Calculation)
router.post('/pos/sale', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  const client = await pool.connect();
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const { items = [], customerName = 'عميل مباشر', paymentMethod = 'CASH', discountAmount = 0, notes = '' } = req.body || {};
    if (!Array.isArray(items) || items.length === 0) {
      return res.status(400).json({ error: 'يرجى إضافة دواء واحد على الأقل للفاتورة' });
    }

    await client.query('BEGIN');

    let subtotal = 0;
    let totalCost = 0;
    const invoiceItems = [];

    for (const it of items) {
      const qty = Number(it.quantity || 1);
      if (!it.medicineId || !Number.isInteger(qty) || qty <= 0) {
        await client.query('ROLLBACK');
        return res.status(400).json({ error: 'بيانات الكمية أو الدواء غير صالحة' });
      }

      const invRes = await client.query(
        `SELECT pi.*, m.name_ar FROM pharmacy_inventory pi
         JOIN medicines m ON pi.medicine_id = m.id
         WHERE pi.pharmacy_id = $1 AND pi.medicine_id = $2 FOR UPDATE`,
        [pharmacyId, it.medicineId]
      );
      if (invRes.rows.length === 0 || invRes.rows[0].stock_quantity < qty) {
        await client.query('ROLLBACK');
        return res.status(409).json({
          error: `الكمية المطلوبة من (${invRes.rows[0]?.name_ar || it.medicineId}) تتجاوز الرصيد المتوفر في المخزون.`,
        });
      }

      const inv = invRes.rows[0];
      const sellPrice = Math.round(Number(inv.unit_price) * (1 - Number(inv.discount_percent || 0) / 100));
      const costPrice = Number(inv.cost_price || Math.round(sellPrice * 0.78));

      subtotal += sellPrice * qty;
      totalCost += costPrice * qty;

      await client.query(
        `UPDATE pharmacy_inventory
         SET stock_quantity = stock_quantity - $1, is_available = (stock_quantity - $1 > 0), updated_at = NOW()
         WHERE id = $2`,
        [qty, inv.id]
      );

      // Deduct from earliest valid non-expired, thermally safe batch if present
      const bRes = await client.query(
        `SELECT id FROM pharmacy_batches
         WHERE pharmacy_id = $1 AND medicine_id = $2 AND remaining_quantity >= $3
           AND thermal_status != 'COMPROMISED' AND expiry_date >= CURRENT_DATE
         ORDER BY expiry_date ASC LIMIT 1 FOR UPDATE`,
        [pharmacyId, it.medicineId, qty]
      );
      if (bRes.rows[0]) {
        await client.query('UPDATE pharmacy_batches SET remaining_quantity = remaining_quantity - $1, updated_at = NOW() WHERE id = $2', [qty, bRes.rows[0].id]);
      }

      invoiceItems.push({
        medicineId: it.medicineId,
        nameAr: inv.name_ar,
        quantity: qty,
        unitPrice: sellPrice,
        costPrice,
        lineTotal: sellPrice * qty,
      });
    }

    const disc = Math.max(0, Number(discountAmount || 0));
    const totalAmount = Math.max(0, subtotal - disc);
    const netProfit = Math.round(totalAmount - totalCost);

    const saleId = `pos_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const invoiceNumber = `INV-${new Date().getFullYear()}-${Math.floor(10000 + Math.random() * 90000)}`;

    const saleRes = await client.query(
      `INSERT INTO pos_sales (
        id, invoice_number, pharmacy_id, cashier_user_id, customer_name, payment_method,
        items, subtotal, discount_amount, total_amount, total_cost, net_profit, notes
      ) VALUES ($1,$2,$3,$4,$5,$6,$7::jsonb,$8,$9,$10,$11,$12,$13) RETURNING *`,
      [saleId, invoiceNumber, pharmacyId, req.user.id, customerName.trim(), paymentMethod, JSON.stringify(invoiceItems), subtotal, disc, totalAmount, totalCost, netProfit, notes]
    );

    await appendAuditLog({ userId: req.user.id, action: 'POS_INVOICE_CREATED', resource: `pos:${invoiceNumber}`, details: { pharmacyId, itemsCount: invoiceItems.length } }, client);
    await client.query('COMMIT');
    res.status(201).json(saleRes.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// 5b. POS Invoice Refund / Return (Atomic Stock Restore + Audit Log)
router.post('/pos/sale/:id/refund', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  const client = await pool.connect();
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    await client.query('BEGIN');
    const sRes = await client.query('SELECT * FROM pos_sales WHERE id = $1 AND pharmacy_id = $2 FOR UPDATE', [req.params.id, pharmacyId]);
    if (sRes.rows.length === 0) {
      await client.query('ROLLBACK');
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }
    const sale = sRes.rows[0];
    if (String(sale.notes || '').includes('[REFUNDED]')) {
      await client.query('ROLLBACK');
      return res.status(409).json({ error: 'تم إرجاع هذه الفاتورة مسبقاً' });
    }

    for (const it of sale.items || []) {
      if (!it.medicineId) continue;
      const qty = Number(it.quantity || 1);
      await client.query(
        `UPDATE pharmacy_inventory
         SET stock_quantity = stock_quantity + $1, is_available = TRUE, updated_at = NOW()
         WHERE pharmacy_id = $2 AND medicine_id = $3`,
        [qty, pharmacyId, it.medicineId]
      );
      await client.query(
        `UPDATE pharmacy_batches
         SET remaining_quantity = remaining_quantity + $1, updated_at = NOW()
         WHERE id = (
           SELECT id FROM pharmacy_batches WHERE pharmacy_id = $2 AND medicine_id = $3 ORDER BY expiry_date DESC LIMIT 1
         )`,
        [qty, pharmacyId, it.medicineId]
      );
    }

    await client.query(
      `UPDATE pos_sales SET total_amount = 0, total_cost = 0, net_profit = 0, notes = CONCAT(COALESCE(notes,''), ' [REFUNDED]') WHERE id = $1`,
      [sale.id]
    );
    await appendAuditLog({ userId: req.user.id, action: 'POS_INVOICE_REFUNDED', resource: `pos:${sale.invoice_number}`, details: { pharmacyId } }, client);
    await client.query('COMMIT');
    res.json({ ok: true, message: 'تم إرجاع الفاتورة واسترداد الأصناف للمخزون بنجاح' });
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// 6. Pharmacy Financial Accounting Summary & Ledger (Strictly Private to Pharmacy!)
router.get('/accounting/summary', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const posTotals = await pool.query(
      `SELECT COUNT(*)::int AS invoices_count,
              COALESCE(SUM(total_amount), 0)::double precision AS pos_revenue,
              COALESCE(SUM(total_cost), 0)::double precision AS pos_cost,
              COALESCE(SUM(net_profit), 0)::double precision AS pos_profit,
              COUNT(*) FILTER (WHERE created_at::date = CURRENT_DATE)::int AS today_invoices_count,
              COALESCE(SUM(total_amount) FILTER (WHERE created_at::date = CURRENT_DATE), 0)::double precision AS today_pos_revenue,
              COALESCE(SUM(net_profit) FILTER (WHERE created_at::date = CURRENT_DATE), 0)::double precision AS today_pos_profit
       FROM pos_sales WHERE pharmacy_id = $1`,
      [pharmacyId]
    );

    const paymentSplitRes = await pool.query(
      `SELECT payment_method, COUNT(*)::int AS cnt, COALESCE(SUM(total_amount), 0)::double precision AS total
       FROM pos_sales WHERE pharmacy_id = $1 GROUP BY payment_method`,
      [pharmacyId]
    );

    const onlineTotals = await pool.query(
      `SELECT COUNT(DISTINCT o.id)::int AS online_orders_count,
              COALESCE(SUM(o.total_amount), 0)::double precision AS online_revenue,
              COALESCE((
                SELECT SUM((oi.unit_price - oi.cost_price) * oi.quantity)
                FROM order_items oi
                JOIN orders o2 ON oi.order_id = o2.id
                WHERE o2.pharmacy_id = $1 AND o2.status != 'CANCELLED'
              ), 0)::double precision AS online_profit
       FROM orders o WHERE o.pharmacy_id = $1 AND o.status != 'CANCELLED'`,
      [pharmacyId]
    );

    const expTotals = await pool.query(
      `SELECT COALESCE(SUM(amount), 0)::double precision AS total_expenses FROM accounting_expenses WHERE pharmacy_id = $1`,
      [pharmacyId]
    );

    const recentSales = await pool.query(
      'SELECT * FROM pos_sales WHERE pharmacy_id = $1 ORDER BY created_at DESC LIMIT 25',
      [pharmacyId]
    );

    const recentExpenses = await pool.query(
      'SELECT * FROM accounting_expenses WHERE pharmacy_id = $1 ORDER BY expense_date DESC LIMIT 25',
      [pharmacyId]
    );

    const invStats = await pool.query(
      `SELECT COUNT(*)::int AS total_skus,
              COALESCE(SUM(stock_quantity), 0)::int AS total_units,
              COALESCE(SUM(stock_quantity * cost_price), 0)::double precision AS inventory_cost_value,
              COALESCE(SUM(stock_quantity * unit_price), 0)::double precision AS inventory_retail_value,
              COUNT(*) FILTER (WHERE stock_quantity <= 5)::int AS low_stock_count,
              COUNT(*) FILTER (WHERE expiry_date <= (CURRENT_DATE + INTERVAL '90 days'))::int AS expiring_soon_count
       FROM pharmacy_inventory WHERE pharmacy_id = $1`,
      [pharmacyId]
    );

    const p = posTotals.rows[0];
    const o = onlineTotals.rows[0];
    const exp = expTotals.rows[0].total_expenses;
    const realOnlineProfit = Math.round(o.online_profit);
    const totalRevenue = Math.round(p.pos_revenue + o.online_revenue);
    const netProfitAfterExpenses = Math.round(p.pos_profit + realOnlineProfit - exp);

    res.json({
      summary: {
        totalRevenue,
        posRevenue: Math.round(p.pos_revenue),
        onlineRevenue: Math.round(o.online_revenue),
        invoicesCount: p.invoices_count,
        onlineOrdersCount: o.online_orders_count,
        todayInvoicesCount: p.today_invoices_count,
        todayPosRevenue: Math.round(p.today_pos_revenue),
        todayPosProfit: Math.round(p.today_pos_profit),
        totalExpenses: Math.round(exp),
        grossProfit: Math.round(p.pos_profit + realOnlineProfit),
        netProfitAfterExpenses,
        ...invStats.rows[0],
      },
      paymentBreakdown: paymentSplitRes.rows,
      recentSales: recentSales.rows,
      recentExpenses: recentExpenses.rows,
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/accounting/expenses', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });

    const { title, category = 'PURCHASE_STOCK', amount, notes = '' } = req.body || {};
    if (!title?.trim() || !amount || Number(amount) <= 0) {
      return res.status(400).json({ error: 'وصف المصروف والمبلغ الصحيح مطلوبان' });
    }
    const id = `exp_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const ins = await pool.query(
      `INSERT INTO accounting_expenses (id, pharmacy_id, title, category, amount, notes, recorded_by)
       VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING *`,
      [id, pharmacyId, title.trim(), category, Number(amount), notes, req.user.name]
    );
    res.status(201).json(ins.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.delete('/accounting/expenses/:id', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    await pool.query('DELETE FROM accounting_expenses WHERE id = $1 AND pharmacy_id = $2', [req.params.id, pharmacyId]);
    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Update Pharmacy Bank Account & Transfer Receiver Details (shown to patients during checkout)
router.put('/payment-details', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  try {
    const pharmacyId = await getPharmacistPharmId(req.user.id);
    if (!pharmacyId) return res.status(400).json({ error: 'حساب الصيدلي غير مرتبط بصيدلية' });
    const {
      bankAccountName = '',
      bankName = '',
      bankAccountNumber = '',
      transferReceiverName = '',
      transferReceiverPhone = '',
    } = req.body || {};

    const upd = await pool.query(
      `UPDATE pharmacies
       SET bank_account_name = $1,
           bank_name = $2,
           bank_account_number = $3,
           transfer_receiver_name = $4,
           transfer_receiver_phone = $5,
           updated_at = NOW()
       WHERE id = $6 RETURNING id, name, bank_account_name, bank_name, bank_account_number, transfer_receiver_name, transfer_receiver_phone`,
      [bankAccountName.trim(), bankName.trim(), bankAccountNumber.trim(), transferReceiverName.trim(), transferReceiverPhone.trim(), pharmacyId]
    );
    res.json(upd.rows[0]);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

module.exports = router;
