const crypto = require('crypto');
const { RX_RSA_PRIVATE_KEY, RX_RSA_PUBLIC_KEY } = require('../config/env');

function canonicalRxBody(rxCore) {
  return JSON.stringify({
    rxCode: rxCore.rxCode,
    patientId: rxCore.patientId,
    patientName: rxCore.patientName,
    doctorId: rxCore.doctorId,
    doctorName: rxCore.doctorName,
    doctorLicense: rxCore.doctorLicense,
    diagnosis: rxCore.diagnosis,
    items: rxCore.items,
    expiresAt: rxCore.expiresAt,
  });
}

function canonicalEmergencyCardBody(cardCore) {
  return JSON.stringify({
    type: cardCore.type,
    patientId: cardCore.patientId,
    name: cardCore.name,
    bloodType: cardCore.bloodType,
    weightKg: cardCore.weightKg,
    governorate: cardCore.governorate,
    emergencyContact: cardCore.emergencyContact,
    rareDiseases: cardCore.rareDiseases,
    chronicConditions: cardCore.chronicConditions,
    drugAllergies: cardCore.drugAllergies,
    currentMedications: cardCore.currentMedications,
    updatedAt: cardCore.updatedAt,
  });
}

function getPublicKeyMeta() {
  const jwk = crypto.createPublicKey(RX_RSA_PUBLIC_KEY).export({ format: 'jwk' });
  return {
    algorithm: 'RSASSA-PKCS1-v1_5',
    hash: 'SHA-256',
    modulusHex: Buffer.from(jwk.n, 'base64url').toString('hex'),
    exponentHex: Buffer.from(jwk.e, 'base64url').toString('hex'),
    pem: RX_RSA_PUBLIC_KEY,
  };
}

function signRsaSha256(canonicalText) {
  const signer = crypto.createSign('RSA-SHA256');
  signer.update(canonicalText, 'utf8');
  return signer.sign(RX_RSA_PRIVATE_KEY, 'hex');
}

function verifyRsaSha256(canonicalText, signatureHex) {
  if (!signatureHex || typeof signatureHex !== 'string' || !/^[0-9a-fA-F]+$/.test(signatureHex)) {
    return false;
  }
  const verifier = crypto.createVerify('RSA-SHA256');
  verifier.update(canonicalText, 'utf8');
  return verifier.verify(RX_RSA_PUBLIC_KEY, signatureHex, 'hex');
}

function signPrescription(rxCore) {
  const sig = signRsaSha256(canonicalRxBody(rxCore));
  return {
    signature: sig,
    qrPayload: { ...rxCore, sigAlg: 'RSA-SHA256', sig },
  };
}

function verifyPrescriptionSignature(qrPayload) {
  if (!qrPayload || typeof qrPayload !== 'object' || !qrPayload.sig) {
    return { valid: false, reason: 'بيانات رمز QR ناقصة أو غير صالحة' };
  }
  const ok = verifyRsaSha256(canonicalRxBody(qrPayload), String(qrPayload.sig));
  if (!ok) {
    return { valid: false, reason: 'فشل التحقق التشفيري غير المتماثل (RSA-2048): الوصفة مزورة أو تم تعديلها!' };
  }
  if (qrPayload.expiresAt && new Date(qrPayload.expiresAt) < new Date()) {
    return { valid: false, reason: 'انتهت صلاحية هذه الوصفة الطبية' };
  }
  return { valid: true };
}

function signEmergencyCard(cardCore) {
  const sig = signRsaSha256(canonicalEmergencyCardBody(cardCore));
  return { ...cardCore, sigAlg: 'RSA-SHA256', sig };
}

function verifyEmergencyCardSignature(cardPayload) {
  if (!cardPayload || typeof cardPayload !== 'object' || !cardPayload.sig) {
    return { valid: false, reason: 'بيانات بطاقة الطوارئ ناقصة' };
  }
  const ok = verifyRsaSha256(canonicalEmergencyCardBody(cardPayload), String(cardPayload.sig));
  if (!ok) {
    return { valid: false, reason: 'فشل التحقق التشفيري لبطاقة الطوارئ!' };
  }
  return { valid: true };
}

function generateDispensePin() {
  return String(crypto.randomInt(1000, 10000));
}

module.exports = {
  canonicalRxBody,
  canonicalEmergencyCardBody,
  getPublicKeyMeta,
  signPrescription,
  verifyPrescriptionSignature,
  signEmergencyCard,
  verifyEmergencyCardSignature,
  generateDispensePin,
};
