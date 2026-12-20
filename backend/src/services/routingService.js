/**
 * Multi-Criteria Pharmacy Routing & Shortage Redistribution Scoring Engine
 */

const GOVERNORATE_COORDS = {
  'صنعاء': [15.3694, 44.1910],
  'عدن': [12.7855, 45.0187],
  'تعز': [13.5795, 44.0209],
  'حضرموت - المكلا': [14.5425, 49.1242],
  'المكلا': [14.5425, 49.1242],
  'حضرموت': [14.5425, 49.1242],
  'الحديدة': [14.7979, 42.9545],
  'إب': [13.9667, 44.1833],
  'ذمار': [14.5426, 44.4051],
  'سيئون': [15.9432, 48.7873],
};

function haversineKm(lat1, lng1, lat2, lng2) {
  if ([lat1, lng1, lat2, lng2].some((v) => v === null || v === undefined || Number.isNaN(Number(v)))) {
    return null;
  }
  const toRad = (d) => (Number(d) * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return Math.round(R * c * 10) / 10;
}

function resolveGovCoords(gov) {
  if (!gov) return GOVERNORATE_COORDS['صنعاء'];
  const g = String(gov).trim();
  if (GOVERNORATE_COORDS[g]) return GOVERNORATE_COORDS[g];
  for (const [k, coords] of Object.entries(GOVERNORATE_COORDS)) {
    if (g.includes(k) || k.includes(g)) return coords;
  }
  return GOVERNORATE_COORDS['صنعاء'];
}

/**
 * Computes a weighted suitability score (0 - 100) for pharmacy fulfillment:
 * - Stock availability (30 pts)
 * - Cold-chain integrity & IoT tier (25 pts)
 * - Proximity / Distance (25 pts)
 * - Price competitiveness (10 pts)
 * - Rating & 24/7 availability (10 pts)
 */
function scorePharmacyOffer(offer, { userLat, userLng, minPrice, maxPrice, requiresColdChain }) {
  let score = 0;

  // 1. Stock (30)
  if (offer.isAvailable && offer.stockQuantity > 0) {
    score += Math.min(30, 20 + Math.min(offer.stockQuantity, 10));
  }

  // 2. Cold-chain integrity (25)
  if (!requiresColdChain) {
    score += offer.coldChainEquipped ? 25 : 18;
  } else {
    if (offer.thermalStatus === 'COMPROMISED') {
      score += 0;
    } else if (offer.coldChainEquipped) {
      score += offer.coldChainTier === 'TIER_2_IOT' || offer.coldChainTier === 'TIER_3_API' ? 25 : 20;
      if (offer.thermalStatus === 'WARNING') score -= 6;
    }
  }

  // 3. Distance (25)
  const dist = haversineKm(userLat, userLng, offer.latitude, offer.longitude);
  offer.distanceKm = dist;
  if (dist !== null) {
    // 0 km -> 25 pts, 50 km -> 15 pts, 300+ km -> 3 pts
    score += Math.max(2, Math.round(25 * Math.exp(-dist / 160)));
  } else {
    score += 12;
  }

  // 4. Price competitiveness (10)
  if (maxPrice > minPrice) {
    const ratio = (maxPrice - offer.finalPrice) / (maxPrice - minPrice);
    score += Math.round(ratio * 10);
  } else {
    score += 10;
  }

  // 5. Rating & 24/7 (10)
  score += Math.round((Number(offer.pharmacyRating || 4.5) / 5) * 7);
  if (String(offer.workingHours || '').includes('24')) score += 3;

  offer.suitabilityScore = Math.max(0, Math.min(100, score));
  return offer;
}

module.exports = { GOVERNORATE_COORDS, haversineKm, resolveGovCoords, scorePharmacyOffer };
