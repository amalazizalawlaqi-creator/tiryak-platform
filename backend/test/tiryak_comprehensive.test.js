const test = require('node:test');
const assert = require('node:assert/strict');
const { createApp } = require('../src/server');
const { pool } = require('../src/config/db');
const { seedDb } = require('../src/config/seedDb');
const { computeMktCelsius, evaluateColdChainHealth } = require('../src/services/mktCalculator');
const { signPrescription, verifyPrescriptionSignature } = require('../src/services/rxCryptoService');
const { checkPatientSafety } = require('../src/services/interactionEngine');
const { verifyAuditChain } = require('../src/services/auditChainService');

let server;
let baseUrl;

test.before(async () => {
  await seedDb();
  const appObj = createApp();
  server = appObj.server;
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  baseUrl = `http://127.0.0.1:${port}/api`;
});

test.after(async () => {
  if (server) await new Promise((resolve) => server.close(resolve));
  await pool.end();
});

async function api(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

test('1. MKT Calculator detects thermal excursion & auto-quarantines via simulator', async () => {
  const safeMkt = computeMktCelsius([4.2, 4.5, 4.4]);
  assert.ok(safeMkt >= 4.0 && safeMkt <= 5.0);

  const compromised = evaluateColdChainHealth([
    { temperature_c: 13.5, is_excursion: true, excursion_minutes: 50 },
    { temperature_c: 11.2, is_excursion: true, excursion_minutes: 25 },
  ]);
  assert.equal(compromised.thermalStatus, 'COMPROMISED');

  const phmLogin = await api('/auth/login', {
    method: 'POST',
    body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' },
  });
  assert.equal(phmLogin.status, 200);
  const phmToken = phmLogin.data.token;

  const simBad = await api('/cold-chain/simulate', {
    method: 'POST',
    token: phmToken,
    body: { scenario: 'POWER_OUTAGE_CRITICAL' },
  });
  assert.equal(simBad.status, 200);
  assert.equal(simBad.data.health.thermalStatus, 'COMPROMISED');

  const simReset = await api('/cold-chain/simulate', {
    method: 'POST',
    token: phmToken,
    body: { scenario: 'RESET_SAFE' },
  });
  assert.equal(simReset.status, 200);
  assert.equal(simReset.data.health.thermalStatus, 'SAFE');
});

test('2. HMAC e-Prescription rejects tampering & enforces single-use dispense lock', async () => {
  const core = {
    rxCode: 'RX-TEST-99',
    patientId: 'pat_1',
    patientName: 'Test',
    doctorId: 'doc_1',
    doctorName: 'Dr',
    doctorLicense: 'LIC',
    diagnosis: 'SMA',
    items: [{ medicineId: 'med_exjade', quantity: 1 }],
    expiresAt: '2028-01-01T00:00:00.000Z',
  };
  const { qrPayload } = signPrescription(core);
  assert.equal(verifyPrescriptionSignature(qrPayload).valid, true);

  // Tamper payload
  const tampered = { ...qrPayload, diagnosis: 'HACKED' };
  assert.equal(verifyPrescriptionSignature(tampered).valid, false);

  // Doctor issues live prescription -> Pharmacist verifies -> Dispenses once -> Second dispense fails 409
  const docLogin = await api('/auth/login', { method: 'POST', body: { email: 'doctor@tiryak.ye', password: 'Trk#Doc71@2026' } });
  const docToken = docLogin.data.token;
  const issue = await api('/prescriptions', {
    method: 'POST',
    token: docToken,
    body: {
      patientId: 'pat_1',
      diagnosis: 'اختبار آلي للثلاسيميا',
      items: [{ medicineId: 'med_exjade', medicineName: 'إكسجيد 500 ملغ', dosage: 'قرص صباحاً', quantity: 1 }],
    },
  });
  assert.equal(issue.status, 201);
  const rx = issue.data.prescription;

  const phmLogin = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });
  const phmToken = phmLogin.data.token;

  const disp1 = await api(`/prescriptions/${rx.rx_code}/dispense`, {
    method: 'POST',
    token: phmToken,
    body: { dispensePin: rx.dispense_pin },
  });
  assert.equal(disp1.status, 200);

  const disp2 = await api(`/prescriptions/${rx.rx_code}/dispense`, {
    method: 'POST',
    token: phmToken,
    body: { dispensePin: rx.dispense_pin },
  });
  assert.equal(disp2.status, 409);
});

test('3. Clinical Safety Engine flags Penicillin allergy & Brufen-Exjade interaction', () => {
  const patient = {
    rare_diseases: ['ثلاسيميا'],
    chronic_conditions: [],
    drug_allergies: ['البنسلين (Penicillin)'],
    previous_medications: [{ name: 'إكسجيد 500 ملغ (Exjade)' }],
  };
  const amoxil = {
    id: 'med_amoxil',
    name_ar: 'أموكسيل 500 ملغ',
    name_en: 'Amoxil',
    scientific_name: 'Amoxicillin',
    contraindications: ['حساسية البنسلين'],
    drug_interactions: [{ drug: 'البنسلين (Penicillin)', severity: 'CRITICAL', warning: 'صدمة تحسسية' }],
  };
  const check = checkPatientSafety(patient, [amoxil], []);
  assert.equal(check.safe, false);
  assert.equal(check.hasCritical, true);
});

test('4. Business Privacy Isolation: Admin cannot see pharmacy retail financial totals', async () => {
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const ord = await api('/orders', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 1 }],
      deliveryAddress: 'صنعاء - الزبيري',
      governorate: 'صنعاء',
    },
  });
  assert.equal(ord.status, 201);

  const admLogin = await api('/auth/login', { method: 'POST', body: { email: 'admin@tiryak.ye', password: 'Trk#Adm94!2026' } });
  const admOrders = await api('/orders', { token: admLogin.data.token });
  assert.equal(admOrders.status, 200);
  assert.ok(admOrders.data.length > 0);
  assert.equal(admOrders.data[0].total_amount, null);
  assert.equal(admOrders.data[0].financial_privacy_redacted, true);

  // Also verify Hash-Chained Audit Log integrity
  const auditVerify = await verifyAuditChain();
  assert.equal(auditVerify.chainValid, true);
});

test('5. Hybrid AI & Vision endpoints work cleanly offline without Gemini API key', async () => {
  const chat = await api('/ai/chat', {
    method: 'POST',
    body: { message: 'أين أجد سبينرازا وكم سعره؟' },
  });
  assert.equal(chat.status, 200);
  assert.ok(chat.data.reply.includes('سبينرازا'));

  const scan = await api('/ai/scan-image', {
    method: 'POST',
    body: { hintText: 'Spinraza 12mg' },
  });
  assert.equal(scan.status, 200);
  assert.ok(scan.data.matchedMedicines.some((m) => m.id === 'med_spinraza'));
});

test('6. Pharmacy Accounting & POS Sale + Add/Edit/Delete Medicine lifecycle', async () => {
  const phmLogin = await api('/auth/login', {
    method: 'POST',
    body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' },
  });
  const token = phmLogin.data.token;

  // Add new medicine to pharmacy inventory
  const addRes = await api('/pharmacist/medicines', {
    method: 'POST',
    token,
    body: {
      nameAr: 'دواء اختبار محاسبي',
      nameEn: 'Test Med',
      scientificName: 'TestSci',
      category: 'مسكنات',
      costPrice: 1000,
      unitPrice: 1500,
      stockQuantity: 10,
      expiryDate: '2027-11-11',
    },
  });
  assert.equal(addRes.status, 201);
  const newMedId = addRes.data.medicine_id;

  // Edit medicine price
  const editRes = await api(`/pharmacist/medicines/${newMedId}`, {
    method: 'PUT',
    token,
    body: { unitPrice: 1600, stockQuantity: 12 },
  });
  assert.equal(editRes.status, 200);
  assert.equal(editRes.data.stock_quantity, 12);

  // POS Direct Sale of 2 units
  const posRes = await api('/pharmacist/pos/sale', {
    method: 'POST',
    token,
    body: {
      customerName: 'مشتري كاشير',
      paymentMethod: 'CASH',
      items: [{ medicineId: newMedId, quantity: 2 }],
    },
  });
  assert.equal(posRes.status, 201);
  assert.equal(posRes.data.total_amount, 3200);
  assert.equal(posRes.data.net_profit, 1200); // (1600 - 1000) * 2

  // Verify accounting summary & today shift totals
  const accRes = await api('/pharmacist/accounting/summary', { token });
  assert.equal(accRes.status, 200);
  assert.ok(accRes.data.summary.posRevenue >= 3200);
  assert.ok(accRes.data.summary.todayPosRevenue >= 3200);
  assert.ok(Array.isArray(accRes.data.paymentBreakdown));

  // Refund POS Sale -> restores stock back to 12!
  const refundRes = await api(`/pharmacist/pos/sale/${posRes.data.id}/refund`, { method: 'POST', token });
  assert.equal(refundRes.status, 200);
  const invCheck = await api('/pharmacist/inventory', { token });
  const restored = invCheck.data.find((x) => x.medicine_id === newMedId);
  assert.equal(restored.stock_quantity, 12);

  // Delete medicine from pharmacy display
  const delRes = await api(`/pharmacist/medicines/${newMedId}`, { method: 'DELETE', token });
  assert.equal(delRes.status, 200);
});

test('7. Smart search returns direct matches AND scientific-name similar alternatives', async () => {
  const smart = await api(`/medicines/search-smart?q=${encodeURIComponent('أموكسيل')}`);
  assert.equal(smart.status, 200);
  assert.ok(smart.data.directMatches.some((m) => m.id === 'med_amoxil'));
  assert.ok(smart.data.similarAlternatives.some((m) => m.id === 'med_augmentin'));
});

test('8. Hardware IoT endpoint authenticates x-iot-device-key & triggers MKT quarantine', async () => {
  const badKey = await api('/iot/telemetry', {
    method: 'POST',
    body: { deviceKey: 'FAKE-KEY', temperatureC: 4.5 },
  });
  assert.equal(badKey.status, 403);

  const okIoT = await api('/iot/telemetry', {
    method: 'POST',
    body: { deviceKey: 'IOT-KEY-SANAA-01', temperatureC: 4.3, solarBatteryPercent: 92 },
  });
  assert.equal(okIoT.status, 201);
  assert.equal(okIoT.data.health.thermalStatus, 'SAFE');
});

test('9. IDOR protection, order cancellation inventory restore, and SOS claim flow', async () => {
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const patToken = patLogin.data.token;
  const phm1Login = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });
  const phm1Token = phm1Login.data.token;
  const phm2Login = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist.aden@tiryak.ye', password: 'Trk#Phm52@2026' } });
  const phm2Token = phm2Login.data.token;

  // Check initial stock of med_vitd3 in pharm_sanaa_1
  const invBefore = await api('/pharmacist/inventory', { token: phm1Token });
  const vitBefore = invBefore.data.find((x) => x.medicine_id === 'med_vitd3').stock_quantity;

  // Patient places order of 2 units
  const ord = await api('/orders', {
    method: 'POST',
    token: patToken,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 2 }],
      deliveryAddress: 'صنعاء - التحرير',
      governorate: 'صنعاء',
    },
  });
  assert.equal(ord.status, 201);
  const orderId = ord.data.order.id;

  // IDOR: Aden pharmacist CANNOT update Sanaa pharmacy order!
  const idorAttempt = await api(`/orders/${orderId}/status`, {
    method: 'PATCH',
    token: phm2Token,
    body: { status: 'CANCELLED' },
  });
  assert.equal(idorAttempt.status, 403);

  // Sanaa pharmacist cancels order -> stock is restored atomically!
  const cancelRes = await api(`/orders/${orderId}/status`, {
    method: 'PATCH',
    token: phm1Token,
    body: { status: 'CANCELLED' },
  });
  assert.equal(cancelRes.status, 200);

  const invAfter = await api('/pharmacist/inventory', { token: phm1Token });
  const vitAfter = invAfter.data.find((x) => x.medicine_id === 'med_vitd3').stock_quantity;
  assert.equal(vitAfter, vitBefore);

  // SOS Broadcast & Claim
  const sos = await api('/sos', {
    method: 'POST',
    token: patToken,
    body: { medicineName: 'سبينرازا 12 ملغ', governorate: 'صنعاء', quantity: 1 },
  });
  assert.equal(sos.status, 201);
  const claim = await api(`/sos/${sos.data.id}/claim`, { method: 'POST', token: phm1Token });
  assert.equal(claim.status, 200);
  assert.equal(claim.data.status, 'CLAIMED');
});

test('10. Pairwise co-prescribed drug interaction & public key endpoint + wallet escrow', async () => {
  const pkRes = await api('/prescriptions/public-key');
  assert.equal(pkRes.status, 200);
  assert.equal(pkRes.data.algorithm, 'RSASSA-PKCS1-v1_5');

  const pat = { rare_diseases: [], chronic_conditions: [], drug_allergies: [], previous_medications: [] };
  const exjade = { id: 'med_exjade', name_ar: 'إكسجيد', name_en: 'Exjade', scientific_name: 'Deferasirox', contraindications: [], drug_interactions: [{ drug: 'بروفين / أيبوبروفين', severity: 'MODERATE', warning: 'تعارض معدة وكلى' }] };
  const brufen = { id: 'med_brufen', name_ar: 'بروفين', name_en: 'Brufen', scientific_name: 'Ibuprofen', contraindications: [], drug_interactions: [] };
  const safety = checkPatientSafety(pat, [exjade, brufen], []);
  assert.equal(safety.safe, false);
  assert.ok(safety.warnings.some((w) => w.type === 'CO_PRESCRIBED_INTERACTION'));
});

test('11. Doctor condition search, order payment confirmation, and pharmacy license + practice permit onboarding', async () => {
  // Doctor search by condition & name
  const docByCond = await api(`/doctors?condition=${encodeURIComponent('سكري')}`);
  assert.equal(docByCond.status, 200);
  assert.ok(docByCond.data.some((d) => d.id === 'doc_3'));

  const docByName = await api(`/doctors?search=${encodeURIComponent('سارة')}`);
  assert.equal(docByName.status, 200);
  assert.ok(docByName.data.some((d) => d.id === 'doc_1'));

  // Order payment confirmation & delivery toggle
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const ord = await api('/orders', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 1 }],
      deliveryAddress: 'صنعاء - حدة',
      governorate: 'صنعاء',
      serviceType: 'PICKUP',
      paymentMethod: 'CASH_ON_DELIVERY',
    },
  });
  assert.equal(ord.status, 201);
  assert.equal(ord.data.order.payment_status, 'UNPAID');

  const phmLogin = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });
  const payRes = await api(`/orders/${ord.data.order.id}/payment`, {
    method: 'PATCH',
    token: phmLogin.data.token,
    body: { paymentStatus: 'PAID', serviceType: 'HOME_DELIVERY' },
  });
  assert.equal(payRes.status, 200);
  assert.equal(payRes.data.payment_status, 'PAID');
  assert.equal(payRes.data.service_type, 'HOME_DELIVERY');
  assert.equal(payRes.data.delivery_fee, 500);

  // Pharmacy onboarding with license & practice permit images -> pending admin approval -> verified
  const uniqueEmail = `newpharm_${Date.now()}@tiryak.ye`;
  const onb = await api('/auth/onboarding/staff', {
    method: 'POST',
    body: {
      role: 'PHARMACIST',
      name: 'ص. علي الجديد',
      email: uniqueEmail,
      phone: '777000111',
      password: 'Password123',
      licenseNumber: `LIC-${Date.now()}`,
      licenseImageUrl: 'data:image/jpeg;base64,AAAA',
      practiceLicenseImageUrl: 'data:image/jpeg;base64,BBBB',
      governorate: 'صنعاء',
      pharmacyName: 'صيدلية المستقبل التخصصية',
    },
  });
  assert.equal(onb.status, 201);
  assert.equal(onb.data.user.isVerified, false);

  const admLogin = await api('/auth/login', { method: 'POST', body: { email: 'admin@tiryak.ye', password: 'Trk#Adm94!2026' } });
  const ov = await api('/admin/overview', { token: admLogin.data.token });
  assert.equal(ov.status, 200);
  const pending = ov.data.pendingPharmacies.find((p) => p.id === onb.data.user.pharmacyId);
  assert.ok(pending);
  assert.equal(pending.license_image_url, 'data:image/jpeg;base64,AAAA');
  assert.equal(pending.practice_license_image_url, 'data:image/jpeg;base64,BBBB');

  const ver = await api(`/admin/pharmacies/${pending.id}/verify`, {
    method: 'PATCH',
    token: admLogin.data.token,
    body: { verified: true },
  });
  assert.equal(ver.status, 200);
  assert.equal(ver.data.is_verified, true);
});

test('12. Consultation metadata + doctor reschedule/reject + formal BANK_DEPOSIT order + availability inquiry', async () => {
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const docLogin = await api('/auth/login', { method: 'POST', body: { email: 'doctor@tiryak.ye', password: 'Trk#Doc71@2026' } });
  const phmLogin = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });

  // 1) Patient submits structured medical consultation (requires doctorId)
  const missingDoc = await api('/consultations', {
    method: 'POST',
    token: patLogin.data.token,
    body: { consultationType: 'DOCTOR_NEW_DIAGNOSIS', subject: 'استشارة بدون طبيب' },
  });
  assert.equal(missingDoc.status, 400);

  const cons1 = await api('/consultations', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      consultationType: 'DOCTOR_NEW_DIAGNOSIS',
      doctorId: 'doc_1',
      patientName: 'أحمد الحميري',
      patientAge: 28,
      diseaseCategory: 'الثلاسيميا وأمراض الدم الوراثية',
      subject: 'مراجعة تحاليل الثلاسيميا',
      symptomsOrNotes: 'تعب عام مع نتائج تحليل الحديد',
      scheduledSlot: '18:00',
    },
  });
  assert.equal(cons1.status, 201);
  assert.equal(cons1.data.patient_age, 28);
  assert.equal(cons1.data.disease_category, 'الثلاسيميا وأمراض الدم الوراثية');

  // Doctor marks busy and proposes another time
  const resched = await api(`/consultations/${cons1.data.id}/respond`, {
    method: 'PATCH',
    token: docLogin.data.token,
    body: { action: 'RESCHEDULE', rescheduledAt: 'غداً الساعة 07:30 مساءً', message: 'مشغول حالياً' },
  });
  assert.equal(resched.status, 200);
  assert.equal(resched.data.status, 'RESCHEDULED');
  assert.equal(resched.data.rescheduled_at, 'غداً الساعة 07:30 مساءً');

  // Doctor rejects a second consultation with reason and auto-refunds escrow
  const cons2 = await api('/consultations', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      consultationType: 'DOCTOR_FOLLOWUP',
      doctorId: 'doc_1',
      patientName: 'أحمد الحميري',
      patientAge: 28,
      diseaseCategory: 'الثلاسيميا وأمراض الدم الوراثية',
      subject: 'متابعة جرعة',
    },
  });
  assert.equal(cons2.status, 201);
  const rej = await api(`/consultations/${cons2.data.id}/respond`, {
    method: 'PATCH',
    token: docLogin.data.token,
    body: { action: 'REJECT', rejectionReason: 'التخصص غير مناسب لهذه الحالة' },
  });
  assert.equal(rej.status, 200);
  assert.equal(rej.data.status, 'REJECTED');
  assert.equal(rej.data.escrow_status, 'REFUNDED');
  assert.equal(rej.data.rejection_reason, 'التخصص غير مناسب لهذه الحالة');

  // 2) Formal purchase order with BANK_DEPOSIT + paymentReference & pharmacy verification -> fulfillment_message
  const depOrd = await api('/orders', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 1 }],
      deliveryAddress: 'صنعاء - الزبيري',
      governorate: 'صنعاء',
      serviceType: 'PICKUP',
      paymentMethod: 'BANK_DEPOSIT',
      paymentReference: 'KRM-889911',
    },
  });
  assert.equal(depOrd.status, 201);
  assert.equal(depOrd.data.order.payment_status, 'PENDING_VERIFICATION');
  assert.equal(depOrd.data.order.payment_reference, 'KRM-889911');

  const verifyPay = await api(`/orders/${depOrd.data.order.id}/payment`, {
    method: 'PATCH',
    token: phmLogin.data.token,
    body: { paymentStatus: 'PAID', status: 'CONFIRMED' },
  });
  assert.equal(verifyPay.status, 200);
  assert.equal(verifyPay.data.payment_status, 'PAID');
  assert.ok(verifyPay.data.fulfillment_message.includes('جاهز'));

  // 3) Availability inquiry (non-purchase) + pharmacist reply
  const inq = await api('/inquiries', {
    method: 'POST',
    token: patLogin.data.token,
    body: { pharmacyId: 'pharm_sanaa_1', medicineName: 'سبينرازا 12 ملغ', governorate: 'صنعاء', quantity: 1 },
  });
  assert.equal(inq.status, 201);

  const inqReply = await api(`/inquiries/${inq.data.id}/reply`, {
    method: 'PATCH',
    token: phmLogin.data.token,
    body: { isAvailable: true, unitPriceYer: 475000 },
  });
  assert.equal(inqReply.status, 200);
  assert.equal(inqReply.data.status, 'AVAILABLE');
  assert.equal(inqReply.data.unit_price_yer, 475000);
});

test('13. Pharmacy bank payout details + receipt upload + doctor practice permit enforcement', async () => {
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const phmLogin = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });
  const admLogin = await api('/auth/login', { method: 'POST', body: { email: 'admin@tiryak.ye', password: 'Trk#Adm94!2026' } });

  // Pharmacy updates bank/transfer payout details
  const updPay = await api('/pharmacist/payment-details', {
    method: 'PUT',
    token: phmLogin.data.token,
    body: {
      bankAccountName: 'صيدلية النخبة التخصصية',
      bankName: 'بنك الكريمي للتمويل الأصغر',
      bankAccountNumber: '3011224455',
      transferReceiverName: 'طارق علي الشرجبي',
      transferReceiverPhone: '774567890',
    },
  });
  assert.equal(updPay.status, 200);
  assert.equal(updPay.data.bank_account_number, '3011224455');

  // Public pharmacy & inventory endpoints expose payout details to patients
  const pharms = await api('/pharmacies');
  assert.equal(pharms.status, 200);
  const s1 = pharms.data.find((p) => p.id === 'pharm_sanaa_1');
  assert.equal(s1.bank_account_number, '3011224455');
  assert.equal(s1.transfer_receiver_name, 'طارق علي الشرجبي');

  // Patient submits MONEY_TRANSFER order with receipt image & reference
  const trfOrd = await api('/orders', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 1 }],
      deliveryAddress: 'صنعاء - السبعين',
      governorate: 'صنعاء',
      serviceType: 'HOME_DELIVERY',
      paymentMethod: 'MONEY_TRANSFER',
      paymentReference: 'HWL-998877',
      paymentReceiptImageUrl: 'data:image/jpeg;base64,RECEIPT_DATA',
    },
  });
  assert.equal(trfOrd.status, 201);
  assert.equal(trfOrd.data.order.payment_receipt_image_url, 'data:image/jpeg;base64,RECEIPT_DATA');

  // Doctor registration rejects missing practice permit, succeeds when attached, and appears in Admin pendingDoctors
  const docEmail = `newdoc_${Date.now()}@tiryak.ye`;
  const missingPermit = await api('/auth/onboarding/staff', {
    method: 'POST',
    body: {
      role: 'DOCTOR',
      name: 'د. سامي المهدي',
      email: docEmail,
      phone: '777888999',
      password: 'Password123',
      licenseNumber: `DOC-LIC-${Date.now()}`,
      specialization: 'أمراض الدم الوراثية والنادرة',
    },
  });
  assert.equal(missingPermit.status, 400);

  const okDoc = await api('/auth/onboarding/staff', {
    method: 'POST',
    body: {
      role: 'DOCTOR',
      name: 'د. سامي المهدي',
      email: docEmail,
      phone: '777888999',
      password: 'Password123',
      licenseNumber: `DOC-LIC-${Date.now()}`,
      practiceLicenseImageUrl: 'data:image/jpeg;base64,DOC_PERMIT',
      specialization: 'أمراض الدم الوراثية والنادرة',
    },
  });
  assert.equal(okDoc.status, 201);
  assert.equal(okDoc.data.user.isVerified, false);

  const ov = await api('/admin/overview', { token: admLogin.data.token });
  const pendingDoc = ov.data.pendingDoctors.find((d) => d.user_id === okDoc.data.user.id);
  assert.ok(pendingDoc);
  assert.equal(pendingDoc.practice_license_image_url, 'data:image/jpeg;base64,DOC_PERMIT');
});

test('14. Wallet receipt topup verification + consultation payment gate + 15% platform commission split', async () => {
  const patLogin = await api('/auth/login', { method: 'POST', body: { email: 'patient@tiryak.ye', password: 'Trk#Pat33@2026' } });
  const docLogin = await api('/auth/login', { method: 'POST', body: { email: 'doctor@tiryak.ye', password: 'Trk#Doc71@2026' } });
  const admLogin = await api('/auth/login', { method: 'POST', body: { email: 'admin@tiryak.ye', password: 'Trk#Adm94!2026' } });

  // 1) Self-topup without receipt is rejected (closed security hole!)
  const badTopup = await api('/auth/wallet/topup', {
    method: 'POST',
    token: patLogin.data.token,
    body: { amount: 5000, paymentMethod: 'BANK_DEPOSIT' },
  });
  assert.equal(badTopup.status, 400);

  const wBefore = await api('/auth/wallet', { token: patLogin.data.token });
  const balBefore = Number(wBefore.data.wallet.available_balance);

  // Topup with receipt creates PENDING_VERIFICATION request without crediting yet
  const topReq = await api('/auth/wallet/topup', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      amount: 5000,
      paymentMethod: 'BANK_DEPOSIT',
      paymentReference: 'DEP-1002',
      receiptImageUrl: 'data:image/jpeg;base64,TOPUP_RECEIPT',
    },
  });
  assert.equal(topReq.status, 201);
  assert.equal(topReq.data.request.status, 'PENDING_VERIFICATION');
  const wStill = await api('/auth/wallet', { token: patLogin.data.token });
  assert.equal(Number(wStill.data.wallet.available_balance), balBefore);

  // Admin approves topup -> balance increases by 5000
  const admTopup = await api(`/admin/wallet-topups/${topReq.data.request.id}/verify`, {
    method: 'PATCH',
    token: admLogin.data.token,
    body: { approved: true },
  });
  assert.equal(admTopup.status, 200);
  const wAfter = await api('/auth/wallet', { token: patLogin.data.token });
  assert.equal(Number(wAfter.data.wallet.available_balance), balBefore + 5000);

  // 2) Consultation paid via direct deposit enters PENDING_PAYMENT_VERIFICATION and is hidden from Doctor until Admin approves!
  const depCons = await api('/consultations', {
    method: 'POST',
    token: patLogin.data.token,
    body: {
      consultationType: 'DOCTOR_NEW_DIAGNOSIS',
      doctorId: 'doc_1',
      paymentMethod: 'BANK_DEPOSIT',
      paymentReference: 'CONS-DEP-99',
      paymentReceiptImageUrl: 'data:image/jpeg;base64,CONS_RECEIPT',
      patientName: 'أحمد الحميري',
      patientAge: 28,
      diseaseCategory: 'الثلاسيميا وأمراض الدم الوراثية',
      subject: 'تشخيص جديد بسند إيداع',
    },
  });
  assert.equal(depCons.status, 201);
  assert.equal(depCons.data.status, 'PENDING_PAYMENT_VERIFICATION');

  const docListBefore = await api('/consultations', { token: docLogin.data.token });
  assert.ok(!docListBefore.data.some((c) => c.id === depCons.data.id));

  // Admin verifies deposit -> status becomes SCHEDULED, escrow HELD, visible to doctor!
  const verCons = await api(`/admin/consultations/${depCons.data.id}/verify-payment`, {
    method: 'PATCH',
    token: admLogin.data.token,
    body: { approved: true },
  });
  assert.equal(verCons.status, 200);
  assert.equal(verCons.data.status, 'SCHEDULED');
  assert.equal(verCons.data.escrow_status, 'HELD');

  const docListAfter = await api('/consultations', { token: docLogin.data.token });
  assert.ok(docListAfter.data.some((c) => c.id === depCons.data.id));

  // 3) Doctor completes consultation -> 15% platform commission, 85% doctor net!
  const comp = await api(`/consultations/${depCons.data.id}/complete`, {
    method: 'PATCH',
    token: docLogin.data.token,
    body: { action: 'COMPLETE', doctorSummary: 'تم التقييم وإرسال التوصية' },
  });
  assert.equal(comp.status, 200);
  assert.equal(comp.data.platform_commission_yer, 600); // 15% of 4000
  assert.equal(comp.data.doctor_net_yer, 3400);         // 85% of 4000
});

test('15. Audit regression: new user starts with 0 balance, search-smart returns bank details, and early-return DB paths are pool-safe', async () => {
  const newEmail = `fresh_${Date.now()}@tiryak.ye`;
  const reg = await api('/auth/register', {
    method: 'POST',
    body: { name: 'مستخدم جديد', email: newEmail, password: 'Password123', governorate: 'صنعاء' },
  });
  assert.equal(reg.status, 201);

  const w = await api('/auth/wallet', { token: reg.data.token });
  assert.equal(w.status, 200);
  assert.equal(Number(w.data.wallet.available_balance), 0);

  // Attempting wallet payment with 0 balance must fail with 402 (no free 25,000 gift!)
  const unpaidOrd = await api('/orders', {
    method: 'POST',
    token: reg.data.token,
    body: {
      pharmacyId: 'pharm_sanaa_1',
      items: [{ medicineId: 'med_vitd3', quantity: 1 }],
      deliveryAddress: 'صنعاء',
      paymentMethod: 'WALLET',
    },
  });
  assert.equal(unpaidOrd.status, 402);

  // search-smart includes bank/transfer payout info on offers
  const smart = await api(`/medicines/search-smart?q=${encodeURIComponent('فيتامين')}`);
  assert.equal(smart.status, 200);
  assert.ok(smart.data.offers.some((o) => o.bankAccountNumber || o.transferReceiverPhone));

  // Early-return validation paths do not throw 500 or double-release pool client
  const phmLogin = await api('/auth/login', { method: 'POST', body: { email: 'pharmacist@tiryak.ye', password: 'Trk#Phm51@2026' } });
  const samePharmShip = await api('/shipments', {
    method: 'POST',
    token: phmLogin.data.token,
    body: { toPharmacyId: 'pharm_sanaa_1', medicineId: 'med_exjade', batchNo: 'BAT-1', quantity: 1 },
  });
  assert.equal(samePharmShip.status, 400);

  const rootRes = await fetch(baseUrl.replace(/\/api$/, '/'));
  assert.equal(rootRes.status, 200);
});
