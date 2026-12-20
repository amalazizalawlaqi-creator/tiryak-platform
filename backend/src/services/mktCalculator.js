/**
 * Time-Weighted Mean Kinetic Temperature (MKT) & Predictive Thermal Stability Engine
 * Uses USP <1079> / ICH Arrhenius equation with activation energy dH = 83.14472 kJ/mol.
 */

const DELTA_H_OVER_R = 10000.0; // dH / R = 83.14472 / 0.008314472 = 10,000 K

/**
 * Supports either:
 * - Array of numeric temperatures [4.2, 4.5, ...] (equal weights)
 * - Array of log objects [{ temperature_c, recorded_at, excursion_minutes }, ...] (time-weighted)
 */
function computeMktCelsius(samples = []) {
  if (!Array.isArray(samples) || samples.length === 0) {
    return 5.0;
  }

  const isLogObjs = typeof samples[0] === 'object' && samples[0] !== null;
  let weightedSumExp = 0;
  let totalWeight = 0;

  for (let i = 0; i < samples.length; i++) {
    const tempVal = isLogObjs ? Number(samples[i].temperature_c) : Number(samples[i]);
    const kelvin = tempVal + 273.15;
    if (!Number.isFinite(kelvin) || kelvin <= 0) continue;

    let weight = 1.0;
    if (isLogObjs) {
      const curTime = samples[i].recorded_at ? new Date(samples[i].recorded_at).getTime() : NaN;
      const nextTime = i + 1 < samples.length && samples[i + 1].recorded_at ? new Date(samples[i + 1].recorded_at).getTime() : NaN;
      if (Number.isFinite(curTime) && Number.isFinite(nextTime)) {
        const diffMins = Math.abs(curTime - nextTime) / 60000;
        weight = Math.max(1, Math.min(diffMins, 180));
      } else if (Number(samples[i].excursion_minutes) > 0) {
        weight = Math.max(1, Number(samples[i].excursion_minutes));
      }
    }

    weightedSumExp += weight * Math.exp(-DELTA_H_OVER_R / kelvin);
    totalWeight += weight;
  }

  if (totalWeight <= 0 || weightedSumExp <= 0) return 5.0;
  const meanExp = weightedSumExp / totalWeight;
  const mktKelvin = -DELTA_H_OVER_R / Math.log(meanExp);
  const mktC = mktKelvin - 273.15;
  return Math.round(mktC * 100) / 100;
}

function evaluateColdChainHealth(logs = [], minSafeC = 2.0, maxSafeC = 8.0) {
  if (!logs || logs.length === 0) {
    return {
      mktCelsius: 5.0,
      minTempC: 5.0,
      maxTempC: 5.0,
      latestTempC: 5.0,
      solarBatteryPercent: 100,
      excursionCount: 0,
      totalExcursionMinutes: 0,
      thermalStatus: 'SAFE',
      predictiveAlertAr: null,
      recommendationAr: 'سلسلة التبريد مستقرة ضمن النطاق القياسي (2°م - 8°م).',
    };
  }

  const temps = logs.map((l) => Number(l.temperature_c));
  const mktCelsius = computeMktCelsius(logs);
  const minTempC = Math.round(Math.min(...temps) * 10) / 10;
  const maxTempC = Math.round(Math.max(...temps) * 10) / 10;
  const latestTempC = Math.round(Number(logs[0].temperature_c) * 10) / 10;
  const solarBatteryPercent = Number(logs[0].solar_battery_percent ?? 100);

  let excursionCount = 0;
  let totalExcursionMinutes = 0;
  for (const l of logs) {
    const t = Number(l.temperature_c);
    if (t < minSafeC || t > maxSafeC || l.is_excursion) {
      excursionCount += 1;
      totalExcursionMinutes += Number(l.excursion_minutes || 5);
    }
  }

  // Predictive thermal trend analysis (detect upward drift or low solar battery before breach)
  let predictiveAlertAr = null;
  if (logs.length >= 3) {
    const newest = Number(logs[0].temperature_c);
    const oldestRecent = Number(logs[Math.min(2, logs.length - 1)].temperature_c);
    const drift = newest - oldestRecent;
    if (drift >= 1.5 && newest >= 6.5) {
      predictiveAlertAr = `تنبيه استباقي: ارتفاع متسارع في حرارة الثلاجة (+${drift.toFixed(1)}°م) — يُنصح بفحص الباب والكهرباء قبل تلف التشغيلات.`;
    } else if (solarBatteryPercent <= 25) {
      predictiveAlertAr = `تنبيه طاقة: بطارية الطاقة الشمسية منخفضة (${solarBatteryPercent}%)، يرجى تجهيز مصدر بديل فوراً.`;
    }
  }

  let thermalStatus = 'SAFE';
  let recommendationAr = 'سلسلة التبريد مستقرة وآمنة لصرف الأدوية البيولوجية.';

  // Freeze breach (< 0.5°C) or severe heat breach (MKT > 8.0°C or peak >= 12°C or prolonged >= 45 mins)
  if (minTempC < 0.5 || mktCelsius > maxSafeC || maxTempC >= 12.0 || totalExcursionMinutes >= 45) {
    thermalStatus = 'COMPROMISED';
    recommendationAr =
      'انحراف حراري حرج تجاوز حد MKT الآمن! تم عزل التشغيلات المبردة تلقائياً لمنع صرف أدوية تالفة.';
  } else if (latestTempC < minSafeC || latestTempC > maxSafeC || excursionCount > 0) {
    thermalStatus = 'WARNING';
    recommendationAr =
      'انحراف حراري مؤقت قيد المراقبة؛ MKT لا يزال ضمن الحد المقبول، يرجى فحص مصدر الطاقة فوراً.';
  }

  return {
    mktCelsius,
    minTempC,
    maxTempC,
    latestTempC,
    solarBatteryPercent,
    excursionCount,
    totalExcursionMinutes,
    thermalStatus,
    predictiveAlertAr,
    recommendationAr,
  };
}

module.exports = { computeMktCelsius, evaluateColdChainHealth };
