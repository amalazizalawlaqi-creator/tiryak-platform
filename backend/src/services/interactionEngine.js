/**
 * Clinical Drug-Interaction, Allergy, Pairwise Co-Prescribing & Age/Weight Safety Engine
 * Cross-references requested medicines against patient medical profile, active regimen, and each other.
 */

function normalizeList(arr) {
  if (!Array.isArray(arr)) return [];
  return arr
    .map((x) => (typeof x === 'string' ? x : x?.name || x?.title || ''))
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
}

function calcAgeYears(dob) {
  if (!dob) return null;
  const d = new Date(dob);
  if (Number.isNaN(d.getTime())) return null;
  const diffMs = Date.now() - d.getTime();
  return Math.floor(diffMs / (365.25 * 24 * 3600 * 1000));
}

function checkPatientSafety(patientProfile, targetMedicines = [], activeReminders = []) {
  const warnings = [];
  const allergies = normalizeList(patientProfile?.drug_allergies);
  const diseases = [
    ...normalizeList(patientProfile?.rare_diseases),
    ...normalizeList(patientProfile?.chronic_conditions),
  ];
  const activeMeds = [
    ...normalizeList(patientProfile?.previous_medications),
    ...normalizeList(activeReminders.map((r) => r.medicine_name)),
  ];
  const patientAge = calcAgeYears(patientProfile?.date_of_birth);
  const patientWeight = patientProfile?.weight_kg ? Number(patientProfile.weight_kg) : null;

  for (const med of targetMedicines) {
    const medNames = `${med.name_ar} ${med.name_en} ${med.scientific_name}`.toLowerCase();

    // 1. Allergy Check (CRITICAL)
    for (const allergy of allergies) {
      const token = allergy.split('(')[0].trim();
      const parenMatch = allergy.match(/\(([^)]+)\)/);
      const engToken = parenMatch ? parenMatch[1].trim() : '';

      const contraText = JSON.stringify(med.contraindications || []).toLowerCase();
      const interText = JSON.stringify(med.drug_interactions || []).toLowerCase();

      if (
        (token.length >= 3 && (medNames.includes(token) || contraText.includes(token) || interText.includes(token))) ||
        (engToken.length >= 3 && (medNames.includes(engToken) || contraText.includes(engToken) || interText.includes(engToken)))
      ) {
        warnings.push({
          severity: 'CRITICAL',
          type: 'ALLERGY_CONFLICT',
          medicineId: med.id,
          medicineName: med.name_ar,
          message: `تحذير حساسية حرج: المريض لديه حساسية مسجلة تجاه (${allergy}) مما يتعارض مع ${med.name_ar}!`,
        });
      }
    }

    // 2. Contraindications vs Diseases
    const contraindications = Array.isArray(med.contraindications) ? med.contraindications : [];
    for (const contra of contraindications) {
      const cLower = String(contra).toLowerCase();
      for (const dis of diseases) {
        if (dis.includes(cLower) || cLower.includes(dis)) {
          warnings.push({
            severity: 'HIGH',
            type: 'DISEASE_CONTRAINDICATION',
            medicineId: med.id,
            medicineName: med.name_ar,
            message: `مانع استخدام سريري: (${contra}) مسجل في التاريخ المرضي ويتعارض مع ${med.name_ar}.`,
          });
        }
      }
    }

    // 3. Drug-to-Drug Interactions vs Active Regimen
    const interactions = Array.isArray(med.drug_interactions) ? med.drug_interactions : [];
    for (const inter of interactions) {
      const targetDrug = String(inter.drug || '').toLowerCase();
      const tokens = targetDrug.split(/[\s/()]+/).filter((t) => t.length >= 3);
      const matchedActive = activeMeds.find((am) => tokens.some((t) => am.includes(t)));
      if (matchedActive) {
        warnings.push({
          severity: inter.severity || 'MODERATE',
          type: 'DRUG_INTERACTION',
          medicineId: med.id,
          medicineName: med.name_ar,
          message: `تداخل دوائي محتمل بين (${med.name_ar}) ودوائك الحالي (${matchedActive}): ${inter.warning}`,
        });
      }
    }

    // 4. Pairwise Interactions among Target Medicines in the SAME Cart or Prescription
    for (const other of targetMedicines) {
      if (other.id === med.id) continue;
      const otherNames = `${other.name_ar} ${other.name_en} ${other.scientific_name}`.toLowerCase();
      for (const inter of interactions) {
        const targetDrug = String(inter.drug || '').toLowerCase();
        const tokens = targetDrug.split(/[\s/()]+/).filter((t) => t.length >= 3);
        if (tokens.some((t) => otherNames.includes(t))) {
          warnings.push({
            severity: inter.severity || 'HIGH',
            type: 'CO_PRESCRIBED_INTERACTION',
            medicineId: med.id,
            medicineName: med.name_ar,
            message: `تعارض مباشر داخل نفس الطلب/الوصفة بين (${med.name_ar}) و(${other.name_ar}): ${inter.warning}`,
          });
        }
      }
    }

    // 5. Pediatric Age & Low-Weight Safety Check
    const minAge = Number(med.min_age_years || 0);
    if (patientAge !== null && minAge > 0 && patientAge < minAge) {
      warnings.push({
        severity: 'HIGH',
        type: 'AGE_RESTRICTION',
        medicineId: med.id,
        medicineName: med.name_ar,
        message: `تحذير عمر المريض (${patientAge} سنة): دواء ${med.name_ar} مخصص لعمر ${minAge} سنوات فأكثر.`,
      });
    }
    if (patientWeight !== null && patientWeight < 35 && String(med.strength || '').includes('500')) {
      warnings.push({
        severity: 'MODERATE',
        type: 'WEIGHT_DOSAGE_CHECK',
        medicineId: med.id,
        medicineName: med.name_ar,
        message: `تنبيه جرعة للوزن (${patientWeight} كجم): يرجى مراجعة الطبيب لضبط تركيز ${med.name_ar} (${med.strength}) حسب الوزن.`,
      });
    }
  }

  const hasCritical = warnings.some((w) => w.severity === 'CRITICAL');
  return {
    safe: warnings.length === 0,
    hasCritical,
    warnings,
  };
}

module.exports = { checkPatientSafety };
