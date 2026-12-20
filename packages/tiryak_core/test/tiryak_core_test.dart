import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tiryak_core/tiryak_core.dart';

void main() {
  test('Offline QR inspector cryptographically verifies RSA-2048 Emergency Card & Signed e-Prescription and rejects tampering', () {
    final emergencyCard = <String, dynamic>{
      'type': 'TIRYAK_EMERGENCY_CARD',
      'patientId': 'pat_1',
      'name': 'أحمد',
      'bloodType': 'O+',
      'weightKg': 64.5,
      'governorate': 'صنعاء',
      'emergencyContact': '7711',
      'rareDiseases': ['ثلاسيميا'],
      'chronicConditions': [],
      'drugAllergies': ['البنسلين'],
      'currentMedications': [],
      'updatedAt': '2026-12-17T00:00:00.000Z',
      'sigAlg': 'RSA-SHA256',
      'sig':
          '4a1581f55c7836207ab521d829c8a83b099397d06e0e651cd50959a89b20e1fc638b9a243cd5406159f8444dfb0cbd6db77e2c5651c98e16d4b2aa9f5f4fbb39ba12fc88ad30681173c4e6948c7d0643c123dd5a4c604678b925d4e5ef48d094fdb1c5ff05ea33182cc69a868f5c04b681804f77c842635d41f7bffb45238736ae8a32ff97b04b7878f595e4a263f44032aba93b230d5dce1a0666904b494f4756a55dba52ca83c8f2efcd5da1c1926dd3f8aa2ca59f27716bfc5c0711b249f996a2f45c10071bfc83eb87676362494e9fd6719348889eb8e49c120674964056200628256e9d44410a8d2495fd2e4d3dde433fef7e9f1d219efa12730417079c',
    };
    final emgRes = TiryakOfflineService.inspectQrOffline(jsonEncode(emergencyCard));
    expect(emgRes['valid'], true);
    expect(emgRes['kind'], 'EMERGENCY_CARD');

    final tamperedCard = Map<String, dynamic>.from(emergencyCard)..['bloodType'] = 'AB-';
    expect(TiryakOfflineService.inspectQrOffline(jsonEncode(tamperedCard))['valid'], false);

    final rxPayload = <String, dynamic>{
      'rxCode': 'RX-2026-1042',
      'patientId': 'pat_1',
      'patientName': 'أحمد',
      'doctorId': 'doc_1',
      'doctorName': 'د. سارة',
      'doctorLicense': 'MED-1',
      'diagnosis': 'ثلاسيميا',
      'items': [
        {'medicineId': 'med_exjade', 'quantity': 1}
      ],
      'expiresAt': '2029-01-01T00:00:00.000Z',
      'sigAlg': 'RSA-SHA256',
      'sig':
          '64c740bc02a6f9c90b292272e88b6599512d5d1d60ddb17f8099cc7cabda49f2e4764d72b0cb5b890dde3cbb54a0696a74b8b20e7c8d6643965d5ea4b53796dd0f56b80b4747df5f443cd9ad505ca4594a36ec74c8ee61c5f0bdc5ee5569ea341ce475596fca45f6596168ceb7716fd37946cb7bfc2e5c8d1a1f55a6fcd55a11e4b75ea220bd7a6af162e63ad86e710286f12764c4afdcac51f04d043590c8f3ea29680a1dea9c00ca333274fa9a85c5aff9d62572549bf0a55f82efa87d9586640ce79eb52fff82922a686739d8668fc74534261771d0235182f784082c98c76d94dd3768593de25e9ec96cb835bc32e572cc6992f5bed75bb732c5a5d32387',
    };
    final rxRes = TiryakOfflineService.inspectQrOffline(jsonEncode(rxPayload));
    expect(rxRes['valid'], true);
    expect(rxRes['kind'], 'SIGNED_PRESCRIPTION');

    // Forged signature must fail even if length >= 32!
    final forgedRx = Map<String, dynamic>.from(rxPayload)
      ..['sig'] = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    expect(TiryakOfflineService.inspectQrOffline(jsonEncode(forgedRx))['valid'], false);

    // Tampered diagnosis must fail RSA verification!
    final tamperedRx = Map<String, dynamic>.from(rxPayload)..['diagnosis'] = 'HACKED';
    expect(TiryakOfflineService.inspectQrOffline(jsonEncode(tamperedRx))['valid'], false);
  });

  testWidgets('TiryakFormValidator shows missing fields banner and moves focus to first missing field', (tester) async {
    final nameFocus = FocusNode();
    final ageFocus = FocusNode();
    final ageKey = GlobalKey();
    Set<String> missing = {};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                TextField(focusNode: nameFocus),
                TextField(key: ageKey, focusNode: ageFocus),
                ElevatedButton(
                  onPressed: () {
                    TiryakFormValidator.validateAndFocus(
                      ctx,
                      checks: [
                        TiryakFieldCheck(id: 'name', label: 'الاسم', isMissing: false, focusNode: nameFocus),
                        TiryakFieldCheck(id: 'age', label: 'العمر', isMissing: true, focusNode: ageFocus, key: ageKey),
                      ],
                      onMissingIds: (ids) => missing = ids,
                    );
                  },
                  child: const Text('Submit'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(missing, {'age'});
    expect(ageFocus.hasFocus, true);
    expect(find.textContaining('تبقى حقل ناقص: (العمر)'), findsOneWidget);

    // Wait out overlay auto-dismiss timer cleanly
    await tester.pump(const Duration(seconds: 5));
    nameFocus.dispose();
    ageFocus.dispose();
  });
}
