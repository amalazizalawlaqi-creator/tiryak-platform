const express = require('express');
const crypto = require('crypto');
const { pool } = require('../config/db');
const { authenticateToken, requireRoles } = require('../middleware/auth');
const { evaluateColdChainHealth } = require('../services/mktCalculator');
const { appendAuditLog } = require('../services/auditChainService');

const router = express.Router();

async function resolvePharmacyId(req) {
  if (req.user.role === 'PHARMACIST') {
    const res = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [req.user.id]);
    return res.rows[0]?.pharmacy_id || null;
  }
  return req.query.pharmacyId || req.body?.pharmacyId || null;
}

async function ingestTelemetryReading({
  pharmacyId,
  unitName = 'ثلاجة الأدوية البيولوجية #1',
  temperatureC,
  humidityPercent = 44.0,
  solarBatteryPercent = 90,
  sourceTier = 'TIER_2_IOT',
  excursionMinutes = 0,
  photoProofUrl = null,
  recordedBy = 'ESP32-Sensor',
  actorUserId = null,
  io = null,
}) {
  const client = await pool.connect();
  try {
    const temp = Number(temperatureC);
    const isExcursion = temp < 2.0 || temp > 8.0;
    const logId = `cc_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;

    await client.query('BEGIN');
    await client.query(
      `INSERT INTO cold_chain_logs (
        id, pharmacy_id, unit_name, temperature_c, humidity_percent, solar_battery_percent,
        source_tier, is_excursion, excursion_minutes, photo_proof_url, recorded_by
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)`,
      [
        logId, pharmacyId, unitName, temp, Number(humidityPercent), Number(solarBatteryPercent),
        sourceTier, isExcursion, isExcursion ? Math.max(5, Number(excursionMinutes || 10)) : 0,
        photoProofUrl, recordedBy,
      ]
    );

    const recentLogs = await client.query(
      'SELECT * FROM cold_chain_logs WHERE pharmacy_id = $1 ORDER BY recorded_at DESC LIMIT 24',
      [pharmacyId]
    );
    const health = evaluateColdChainHealth(recentLogs.rows);

    await client.query(
      `UPDATE pharmacy_batches b SET mkt_celsius = $1, thermal_status = $2, updated_at = NOW()
       FROM medicines m
       WHERE b.medicine_id = m.id AND b.pharmacy_id = $3 AND m.requires_cold_chain = TRUE`,
      [health.mktCelsius, health.thermalStatus, pharmacyId]
    );

    if (health.thermalStatus === 'COMPROMISED') {
      await client.query(
        `UPDATE pharmacy_inventory pi SET is_available = FALSE, updated_at = NOW()
         FROM medicines m
         WHERE pi.medicine_id = m.id AND pi.pharmacy_id = $1 AND m.requires_cold_chain = TRUE`,
        [pharmacyId]
      );
      await appendAuditLog(
        {
          userId: actorUserId,
          action: 'COLD_CHAIN_AUTO_QUARANTINE',
          resource: `pharmacy:${pharmacyId}`,
          details: { mktCelsius: health.mktCelsius, latestTempC: temp, sourceTier },
        },
        client
      );
    }

    await client.query('COMMIT');

    if (io && (isExcursion || health.predictiveAlertAr)) {
      const payload = {
        pharmacyId,
        temperatureC: temp,
        mktCelsius: health.mktCelsius,
        thermalStatus: health.thermalStatus,
        message: health.predictiveAlertAr || health.recommendationAr,
        timestamp: new Date().toISOString(),
      };
      io.to(`pharmacy:${pharmacyId}`).to('role:ADMIN').emit('cold_chain:alert', payload);
    }

    return { logId, health };
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

// Hardware IoT Endpoint (ESP32 / MQTT Bridge authenticated via x-iot-device-key)
router.post('/iot/telemetry', async (req, res) => {
  try {
    const deviceKey = String(req.headers['x-iot-device-key'] || req.body?.deviceKey || '').trim();
    if (!deviceKey) {
      return res.status(401).json({ error: 'مفتاح جهاز IoT (x-iot-device-key) مطلوب' });
    }
    const phRes = await pool.query('SELECT id, name FROM pharmacies WHERE iot_device_key = $1 LIMIT 1', [deviceKey]);
    if (phRes.rows.length === 0) {
      return res.status(403).json({ error: 'مفتاح جهاز IoT غير مسجل أو غير مصرح له' });
    }
    const { temperatureC, humidityPercent = 45, solarBatteryPercent = 95, unitName = 'ESP32-ColdUnit-01', excursionMinutes = 5 } = req.body || {};
    const temp = Number(temperatureC);
    if (!Number.isFinite(temp) || temp < -30 || temp > 60) {
      return res.status(400).json({ error: 'قراءة الحرارة غير صالحة' });
    }
    const result = await ingestTelemetryReading({
      pharmacyId: phRes.rows[0].id,
      unitName,
      temperatureC: temp,
      humidityPercent,
      solarBatteryPercent,
      sourceTier: 'TIER_2_IOT',
      excursionMinutes,
      recordedBy: `IoT:${deviceKey}`,
      io: req.app.get('io'),
    });
    return res.status(201).json({ ok: true, pharmacyName: phRes.rows[0].name, ...result });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Get Cold-Chain Health (MKT + Logs + Batches)
router.get('/cold-chain/status', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const pharmacyId = await resolvePharmacyId(req);
    if (!pharmacyId) return res.status(400).json({ error: 'يرجى تحديد الصيدلية' });

    const pharmRes = await pool.query('SELECT * FROM pharmacies WHERE id = $1', [pharmacyId]);
    if (pharmRes.rows.length === 0) return res.status(404).json({ error: 'الصيدلية غير موجودة' });

    const logsRes = await pool.query(
      'SELECT * FROM cold_chain_logs WHERE pharmacy_id = $1 ORDER BY recorded_at DESC LIMIT 36',
      [pharmacyId]
    );
    const batchesRes = await pool.query(
      `SELECT b.*, m.name_ar, m.name_en, m.requires_cold_chain
       FROM pharmacy_batches b
       JOIN medicines m ON b.medicine_id = m.id
       WHERE b.pharmacy_id = $1
       ORDER BY b.expiry_date ASC`,
      [pharmacyId]
    );

    const health = evaluateColdChainHealth(logsRes.rows);
    return res.json({
      pharmacy: pharmRes.rows[0],
      health,
      logs: logsRes.rows,
      batches: batchesRes.rows,
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Record IoT or Manual Temperature Telemetry + Auto MKT Quarantine
router.post('/cold-chain/telemetry', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const pharmacyId = await resolvePharmacyId(req);
    if (!pharmacyId) return res.status(400).json({ error: 'الصيدلية غير مرتبطة بالحساب' });

    const {
      unitName = 'ثلاجة الأدوية البيولوجية #1',
      temperatureC,
      humidityPercent = 44.0,
      solarBatteryPercent = 90,
      sourceTier = 'TIER_2_IOT',
      excursionMinutes = 0,
      photoProofUrl = null,
    } = req.body || {};

    const temp = Number(temperatureC);
    if (!Number.isFinite(temp) || temp < -30 || temp > 60) {
      return res.status(400).json({ error: 'قراءة الحرارة غير صالحة' });
    }

    const { health } = await ingestTelemetryReading({
      pharmacyId,
      unitName,
      temperatureC: temp,
      humidityPercent,
      solarBatteryPercent,
      sourceTier,
      excursionMinutes,
      photoProofUrl,
      recordedBy: req.user.name,
      actorUserId: req.user.id,
      io: req.app.get('io'),
    });

    return res.status(201).json({ ok: true, health });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// Interactive Defense Simulator (supports named scenario OR explicit temperatureC)
router.post('/cold-chain/simulate', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const { scenario: rawScenario, temperatureC, humidityPercent = 45, durationMinutes, pharmacyId: bodyPharmId } = req.body || {};
  const pharmacyId = req.user.role === 'PHARMACIST' ? await resolvePharmacyId(req) : (bodyPharmId || 'pharm_sanaa_1');
  if (!pharmacyId) return res.status(400).json({ error: 'الصيدلية غير محددة' });

  let scenario = rawScenario;
  if (!scenario) {
    if (temperatureC !== undefined) {
      const t = Number(temperatureC);
      if (t >= 2.0 && t <= 8.0) scenario = 'RESET_SAFE';
      else if (t > 8.0 && t < 12.0 && Number(durationMinutes || 10) < 45) scenario = 'POWER_OUTAGE_WARNING';
      else scenario = 'POWER_OUTAGE_CRITICAL';
    } else {
      scenario = 'POWER_OUTAGE_CRITICAL';
    }
  }

  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    if (scenario === 'RESET_SAFE') {
      await client.query('DELETE FROM cold_chain_logs WHERE pharmacy_id = $1 AND is_excursion = TRUE', [pharmacyId]);
      const safeTemp = temperatureC !== undefined ? Number(temperatureC) : 4.4;
      for (const t of [4.3, safeTemp, 4.5]) {
        await client.query(
          `INSERT INTO cold_chain_logs (id, pharmacy_id, unit_name, temperature_c, humidity_percent, solar_battery_percent, source_tier, is_excursion, excursion_minutes, recorded_by)
           VALUES ($1,$2,'ثلاجة الأدوية البيولوجية #1',$3,$4,98,'TIER_2_IOT',FALSE,0,'ESP32-Sensor-01')`,
          [`cc_reset_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, pharmacyId, t, Number(humidityPercent)]
        );
      }
      await client.query(
        `UPDATE pharmacy_batches SET thermal_status = 'SAFE', mkt_celsius = 4.4, updated_at = NOW() WHERE pharmacy_id = $1`,
        [pharmacyId]
      );
      await client.query(
        `UPDATE pharmacy_inventory SET is_available = TRUE, updated_at = NOW() WHERE pharmacy_id = $1 AND stock_quantity > 0`,
        [pharmacyId]
      );
    } else {
      const readings =
        scenario === 'POWER_OUTAGE_WARNING'
          ? [{ t: temperatureC !== undefined ? Number(temperatureC) : 8.6, bat: 35, mins: 10 }, { t: 9.2, bat: 28, mins: 10 }]
          : [{ t: 10.4, bat: 15, mins: 20 }, { t: temperatureC !== undefined ? Number(temperatureC) : 12.8, bat: 8, mins: Number(durationMinutes || 30) }];
      for (const r of readings) {
        await client.query(
          `INSERT INTO cold_chain_logs (id, pharmacy_id, unit_name, temperature_c, humidity_percent, solar_battery_percent, source_tier, is_excursion, excursion_minutes, recorded_by)
           VALUES ($1,$2,'ثلاجة الأدوية البيولوجية #1',$3,$4,$5,'TIER_2_IOT',TRUE,$6,'IoT-Simulator')`,
          [`cc_sim_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, pharmacyId, r.t, Number(humidityPercent), r.bat, r.mins]
        );
      }
    }

    const recent = await client.query('SELECT * FROM cold_chain_logs WHERE pharmacy_id = $1 ORDER BY recorded_at DESC LIMIT 24', [pharmacyId]);
    const health = evaluateColdChainHealth(recent.rows);

    await client.query(
      `UPDATE pharmacy_batches b SET mkt_celsius = $1, thermal_status = $2, updated_at = NOW()
       FROM medicines m WHERE b.medicine_id = m.id AND b.pharmacy_id = $3 AND m.requires_cold_chain = TRUE`,
      [health.mktCelsius, health.thermalStatus, pharmacyId]
    );
    if (health.thermalStatus === 'COMPROMISED') {
      await client.query(
        `UPDATE pharmacy_inventory pi SET is_available = FALSE, updated_at = NOW()
         FROM medicines m WHERE pi.medicine_id = m.id AND pi.pharmacy_id = $1 AND m.requires_cold_chain = TRUE`,
        [pharmacyId]
      );
    }

    await client.query('COMMIT');
    const io = req.app.get('io');
    if (io) {
      io.to(`pharmacy:${pharmacyId}`).to('role:ADMIN').emit('cold_chain:alert', {
        pharmacyId,
        temperatureC: health.latestTempC,
        mktCelsius: health.mktCelsius,
        thermalStatus: health.thermalStatus,
        message: health.recommendationAr,
        timestamp: new Date().toISOString(),
      });
    }
    return res.json({ ok: true, scenario, health });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// List Batches for Pharmacy (FEFO ordered)
router.get('/batches', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  try {
    const pharmacyId = await resolvePharmacyId(req);
    if (!pharmacyId) return res.status(400).json({ error: 'يرجى تحديد الصيدلية' });
    const bRes = await pool.query(
      `SELECT b.*, m.name_ar, m.name_en, m.requires_cold_chain
       FROM pharmacy_batches b JOIN medicines m ON b.medicine_id = m.id
       WHERE b.pharmacy_id = $1 ORDER BY b.expiry_date ASC`,
      [pharmacyId]
    );
    res.json(bRes.rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Add Batch / Supply Intake (FEFO + QR)
router.post('/batches', authenticateToken, requireRoles('PHARMACIST', 'ADMIN'), async (req, res) => {
  const client = await pool.connect();
  try {
    const pharmacyId = await resolvePharmacyId(req);
    const { medicineId, batchNo, supplierName = 'الموزع الطبي المعتمد', quantity, expiryDate, arrivalTempC = 5.0, unitPrice } = req.body || {};
    if (!pharmacyId || !medicineId || !batchNo || !quantity || !expiryDate) {
      return res.status(400).json({ error: 'الدواء ورقم التشغيلة والكمية وتاريخ الانتهاء مطلوبة' });
    }

    const qty = Number(quantity);
    const batchId = `bat_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`;
    const qrToken = `QR-BAT-${batchNo.toUpperCase()}-${crypto.randomBytes(2).toString('hex').toUpperCase()}`;

    await client.query('BEGIN');
    const bRes = await client.query(
      `INSERT INTO pharmacy_batches (
        id, pharmacy_id, medicine_id, batch_no, supplier_name, quantity, remaining_quantity,
        expiry_date, arrival_temp_c, mkt_celsius, thermal_status, qr_code_token
      ) VALUES ($1,$2,$3,$4,$5,$6,$6,$7,$8,$8,'SAFE',$9) RETURNING *`,
      [batchId, pharmacyId, medicineId, batchNo.trim(), supplierName, qty, expiryDate, Number(arrivalTempC), qrToken]
    );

    const medRes = await client.query('SELECT reference_price_yer FROM medicines WHERE id = $1', [medicineId]);
    const refPrice = Number(unitPrice || medRes.rows[0]?.reference_price_yer || 0);

    await client.query(
      `INSERT INTO pharmacy_inventory (id, pharmacy_id, medicine_id, unit_price, stock_quantity, is_available)
       VALUES ($1,$2,$3,$4,$5,TRUE)
       ON CONFLICT (pharmacy_id, medicine_id) DO UPDATE SET
         stock_quantity = pharmacy_inventory.stock_quantity + EXCLUDED.stock_quantity,
         unit_price = COALESCE($4, pharmacy_inventory.unit_price),
         is_available = TRUE,
         updated_at = NOW()`,
      [`inv_${Date.now()}_${crypto.randomBytes(2).toString('hex')}`, pharmacyId, medicineId, refPrice, qty]
    );

    await appendAuditLog({ userId: req.user.id, action: 'BATCH_SUPPLY_INTAKE', resource: `batch:${batchId}`, details: { batchNo, qty, expiryDate } }, client);
    await client.query('COMMIT');
    return res.status(201).json(bRes.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Bulk CSV Import for Pharmacy Inventory (Onboarding Accelerator!)
router.post('/inventory/import-csv', authenticateToken, requireRoles('PHARMACIST'), async (req, res) => {
  const client = await pool.connect();
  try {
    const pharmacyId = await resolvePharmacyId(req);
    const { rows = [] } = req.body || {}; // [{ medicineId, unitPrice, stockQuantity, batchNo, expiryDate }]
    if (!pharmacyId || !Array.isArray(rows) || rows.length === 0) {
      return res.status(400).json({ error: 'بيانات الاستيراد مطلوبة' });
    }

    await client.query('BEGIN');
    let imported = 0;
    for (const r of rows) {
      if (!r.medicineId || !r.stockQuantity) continue;
      const qty = Number(r.stockQuantity);
      const price = Number(r.unitPrice || 5000);
      await client.query(
        `INSERT INTO pharmacy_inventory (id, pharmacy_id, medicine_id, unit_price, stock_quantity, is_available)
         VALUES ($1,$2,$3,$4,$5,TRUE)
         ON CONFLICT (pharmacy_id, medicine_id) DO UPDATE SET
           stock_quantity = pharmacy_inventory.stock_quantity + EXCLUDED.stock_quantity,
           unit_price = EXCLUDED.unit_price,
           is_available = TRUE,
           updated_at = NOW()`,
        [`inv_${Date.now()}_${imported}`, pharmacyId, r.medicineId, price, qty]
      );
      if (r.batchNo && r.expiryDate) {
        await client.query(
          `INSERT INTO pharmacy_batches (id, pharmacy_id, medicine_id, batch_no, quantity, remaining_quantity, expiry_date, qr_code_token)
           VALUES ($1,$2,$3,$4,$5,$5,$6,$7)`,
          [`bat_${Date.now()}_${imported}`, pharmacyId, r.medicineId, r.batchNo, qty, r.expiryDate, `QR-${r.batchNo}-${crypto.randomBytes(2).toString('hex')}`]
        );
      }
      imported += 1;
    }
    await client.query('COMMIT');
    return res.json({ ok: true, importedCount: imported });
  } catch (err) {
    await client.query('ROLLBACK');
    return res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

// Patient / Pharmacist Batch QR Integrity Verification
router.get('/batches/verify/:qrToken', async (req, res) => {
  try {
    const { qrToken } = req.params;
    const bRes = await pool.query(
      `SELECT b.*, m.name_ar, m.name_en, m.scientific_name, m.storage_condition,
              ph.name AS pharmacy_name, ph.governorate, ph.cold_chain_tier
       FROM pharmacy_batches b
       JOIN medicines m ON b.medicine_id = m.id
       JOIN pharmacies ph ON b.pharmacy_id = ph.id
       WHERE b.qr_code_token = $1 OR b.batch_no = $1 LIMIT 1`,
      [qrToken]
    );
    if (bRes.rows.length === 0) {
      return res.status(404).json({ valid: false, error: 'رمز التشغيلة غير مسجل في منصة ترياق' });
    }
    const b = bRes.rows[0];
    return res.json({
      valid: b.thermal_status !== 'COMPROMISED',
      batch: b,
      messageAr:
        b.thermal_status === 'COMPROMISED'
          ? 'تحذير: تعرضت هذه التشغيلة لانقطاع تبريد حرج وتُمنع من الصرف!'
          : `تشغيلة أصلية وموثقة (${b.batch_no}) — متوسط الحرارة الحركية MKT: ${b.mkt_celsius}°م`,
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

module.exports = router;
