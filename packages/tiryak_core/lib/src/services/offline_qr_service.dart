import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'tiryak_api_client.dart';

/// Offline-First Cache, True RSA-2048 Offline QR Verifier & Automatic Sync Queue.
class TiryakOfflineService {
  static const _kProfileKey = 'tiryak_offline_profile';
  static const _kPrescriptionsKey = 'tiryak_offline_prescriptions';
  static const _kMedicinesKey = 'tiryak_offline_medicines';
  static const _kOffersKey = 'tiryak_offline_offers';
  static const _kPharmaciesKey = 'tiryak_offline_pharmacies';
  static const _kRemindersKey = 'tiryak_offline_reminders';
  static const _kSyncQueueKey = 'tiryak_offline_sync_queue';
  static const _kPubKeyModulus = 'tiryak_rsa_modulus_hex';
  static const _kPubKeyExp = 'tiryak_rsa_exp_hex';
  static const _kOfflineDispensedRx = 'tiryak_offline_dispensed_rx';

  // Default RSA-2048 Public Key matching backend/src/config/env.js
  static const defaultRsaModulusHex =
      'b3e96d7519e063ebdbc30de5c6ec27aeb1fb48c7c00416bc605e30a6efee07b2'
      'f202db7afadfd3a04d0f3790d69f0ff7753baff00fa46e49134154b42b9751a5'
      '2962e29fde7cefe564e68b66199587c837826e958c3e01168fe06befac40371f'
      '21c207e5823a130a51f7d38555284f83442c2af0f044f739ed9c1e6531c99c14'
      'dcab72d8575cb5f39f3575bca38439a981b47eff689699f4e7020d4e0489c12e'
      'a9fd3989e5a2622a0bcb7f89e9d675ac8ae47d15bd8153212d9d553de856ef20'
      '7d23e046554377e549ffe9460342f1a867072b9da75e0053d2cfb3dd5e56e7b3'
      '0ecb142acbc3430edf9ce572adc2c81997177aaec39ecc2a75e013b15b20a573';
  static const defaultRsaExponentHex = '010001';

  // DER DigestInfo prefix for SHA-256 in RSASSA-PKCS1-v1_5 (RFC 8017)
  static const _sha256Asn1PrefixHex = '3031300d060960864801650304020105000420';

  static String _cachedModulusHex = defaultRsaModulusHex;
  static String _cachedExpHex = defaultRsaExponentHex;

  Future<void> savePublicKey(String modulusHex, String exponentHex) async {
    _cachedModulusHex = modulusHex;
    _cachedExpHex = exponentHex;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPubKeyModulus, modulusHex);
    await prefs.setString(_kPubKeyExp, exponentHex);
  }

  Future<void> loadPublicKey() async {
    final prefs = await SharedPreferences.getInstance();
    _cachedModulusHex = prefs.getString(_kPubKeyModulus) ?? defaultRsaModulusHex;
    _cachedExpHex = prefs.getString(_kPubKeyExp) ?? defaultRsaExponentHex;
  }

  Future<void> markRxDispensedOffline(String rxCode) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kOfflineDispensedRx) ?? <String>[];
    if (!list.contains(rxCode)) {
      list.add(rxCode);
      await prefs.setStringList(_kOfflineDispensedRx, list);
    }
  }

  Future<bool> isRxDispensedOffline(String rxCode) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kOfflineDispensedRx) ?? <String>[];
    return list.contains(rxCode);
  }

  Future<void> saveMedicalProfile(Map<String, dynamic> profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kProfileKey, jsonEncode(profile));
  }

  Future<Map<String, dynamic>?> getCachedMedicalProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kProfileKey);
    if (raw == null || raw.isEmpty) return null;
    return Map<String, dynamic>.from(jsonDecode(raw));
  }

  Future<void> savePrescriptions(List<dynamic> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPrescriptionsKey, jsonEncode(list));
  }

  Future<List<Map<String, dynamic>>> getCachedPrescriptions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPrescriptionsKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveMedicines(List<dynamic> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMedicinesKey, jsonEncode(list));
  }

  Future<List<Map<String, dynamic>>> getCachedMedicines() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kMedicinesKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveOffers(List<dynamic> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kOffersKey, jsonEncode(list));
  }

  Future<List<Map<String, dynamic>>> getCachedOffers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kOffersKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> savePharmacies(List<dynamic> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPharmaciesKey, jsonEncode(list));
  }

  Future<List<Map<String, dynamic>>> getCachedPharmacies() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPharmaciesKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> saveReminders(List<Map<String, dynamic>> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRemindersKey, jsonEncode(list));
  }

  Future<List<Map<String, dynamic>>> getCachedReminders() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kRemindersKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> enqueueOfflineAction(Map<String, dynamic> action) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await getOfflineQueue();
    existing.add({...action, 'queuedAt': DateTime.now().toIso8601String()});
    await prefs.setString(_kSyncQueueKey, jsonEncode(existing));
  }

  Future<List<Map<String, dynamic>>> getOfflineQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSyncQueueKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> clearOfflineQueue() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kSyncQueueKey);
  }

  /// Automatically syncs queued offline actions once network/backend returns.
  Future<int> syncPendingQueue(TiryakApiClient api) async {
    final queue = await getOfflineQueue();
    if (queue.isEmpty) return 0;

    final remaining = <Map<String, dynamic>>[];
    int syncedCount = 0;

    for (final item in queue) {
      try {
        final method = (item['method'] ?? 'POST').toString().toUpperCase();
        final path = (item['path'] ?? '').toString();
        final body = item['body'] is Map ? Map<String, dynamic>.from(item['body']) : <String, dynamic>{};
        if (path.isEmpty) continue;

        if (method == 'POST') {
          await api.post(path, body);
        } else if (method == 'PUT') {
          await api.put(path, body);
        } else if (method == 'PATCH') {
          await api.patch(path, body);
        }
        syncedCount++;
      } catch (e) {
        if (e is TiryakApiException && e.statusCode >= 400 && e.statusCode < 500) {
          continue;
        }
        remaining.add(item);
      }
    }

    final prefs = await SharedPreferences.getInstance();
    if (remaining.isEmpty) {
      await prefs.remove(_kSyncQueueKey);
    } else {
      await prefs.setString(_kSyncQueueKey, jsonEncode(remaining));
    }
    return syncedCount;
  }

  /// True Asymmetric RSASSA-PKCS1-v1_5 + SHA-256 verification using RSA-2048 Public Key
  static bool verifyRsaSha256Signature(
    String canonicalMessage,
    String signatureHex, {
    String? modulusHex,
    String? exponentHex,
  }) {
    try {
      final cleanSig = signatureHex.trim().toLowerCase();
      if (cleanSig.isEmpty || !RegExp(r'^[0-9a-f]+$').hasMatch(cleanSig)) return false;

      final n = BigInt.parse((modulusHex ?? _cachedModulusHex).trim(), radix: 16);
      final e = BigInt.parse((exponentHex ?? _cachedExpHex).trim(), radix: 16);
      final sigInt = BigInt.parse(cleanSig, radix: 16);
      if (sigInt >= n) return false;

      final emInt = sigInt.modPow(e, n);
      final kBytes = ((n.bitLength + 7) ~/ 8);
      final emHex = emInt.toRadixString(16).padLeft(kBytes * 2, '0');

      final digestHex = sha256.convert(utf8.encode(canonicalMessage)).toString().toLowerCase();
      final tHex = '$_sha256Asn1PrefixHex$digestHex';
      final psBytesLen = kBytes - (tHex.length ~/ 2) - 3;
      if (psBytesLen < 8) return false;

      final expectedEmHex = '0001${'ff' * psBytesLen}00$tHex';
      return emHex == expectedEmHex;
    } catch (_) {
      return false;
    }
  }

  static String _canonicalRxBody(Map<String, dynamic> rx) {
    return jsonEncode({
      'rxCode': rx['rxCode'],
      'patientId': rx['patientId'],
      'patientName': rx['patientName'],
      'doctorId': rx['doctorId'],
      'doctorName': rx['doctorName'],
      'doctorLicense': rx['doctorLicense'],
      'diagnosis': rx['diagnosis'],
      'items': rx['items'],
      'expiresAt': rx['expiresAt'],
    });
  }

  static String _canonicalEmergencyCardBody(Map<String, dynamic> card) {
    return jsonEncode({
      'type': card['type'],
      'patientId': card['patientId'],
      'name': card['name'],
      'bloodType': card['bloodType'],
      'weightKg': card['weightKg'],
      'governorate': card['governorate'],
      'emergencyContact': card['emergencyContact'],
      'rareDiseases': card['rareDiseases'],
      'chronicConditions': card['chronicConditions'],
      'drugAllergies': card['drugAllergies'],
      'currentMedications': card['currentMedications'],
      'updatedAt': card['updatedAt'],
    });
  }

  /// Parses & cryptographically verifies Emergency Card OR Signed e-Prescription QR completely offline!
  static Map<String, dynamic> inspectQrOffline(String rawQr) {
    try {
      final data = jsonDecode(rawQr.trim());
      if (data is! Map<String, dynamic>) {
        return {'valid': false, 'error': 'صيغة QR غير معروفة'};
      }
      if (data['type'] == 'TIRYAK_EMERGENCY_CARD') {
        final sig = (data['sig'] ?? '').toString();
        final sigValid = verifyRsaSha256Signature(_canonicalEmergencyCardBody(data), sig);
        return {
          'valid': sigValid,
          'kind': 'EMERGENCY_CARD',
          'payload': data,
          if (!sigValid) 'error': 'فشل التوقيع التشفيري RSA-2048 لبطاقة الطوارئ (مزورة أو معدلة)!',
        };
      }
      if (data['rxCode'] != null && data['sig'] != null) {
        final expStr = data['expiresAt']?.toString();
        final expired = expStr != null && DateTime.tryParse(expStr)?.isBefore(DateTime.now()) == true;
        final sig = data['sig'].toString();
        final sigValid = verifyRsaSha256Signature(_canonicalRxBody(data), sig);
        return {
          'valid': !expired && sigValid,
          'kind': 'SIGNED_PRESCRIPTION',
          'expired': expired,
          'cryptoVerified': sigValid,
          'payload': data,
          if (!sigValid)
            'error': 'فشل التحقق التشفيري غير المتماثل (RSA-2048): الوصفة مزورة أو تم تعديلها!'
          else if (expired)
            'error': 'انتهت صلاحية هذه الوصفة الطبية',
        };
      }
      return {'valid': false, 'error': 'رمز QR لا ينتمي لمنظومة ترياق'};
    } catch (_) {
      return {'valid': false, 'error': 'تعذر قراءة بيانات رمز QR (تأكد من لصق النص الكامل للرمز)'};
    }
  }
}
