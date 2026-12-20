import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

class HealthProfileTab extends StatefulWidget {
  final VoidCallback onOpenAuthSheet;
  final VoidCallback onBackHome;
  const HealthProfileTab({super.key, required this.onOpenAuthSheet, required this.onBackHome});

  @override
  State<HealthProfileTab> createState() => _HealthProfileTabState();
}

class _HealthProfileTabState extends State<HealthProfileTab> {
  Future<void> _editProfileSheet(Map<String, dynamic> profile) async {
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();

    final bloodCtrl = TextEditingController(text: (profile['bloodType'] ?? 'O+').toString());
    final weightCtrl = TextEditingController(text: '${profile['weightKg'] ?? 65}');
    final rareCtrl = TextEditingController(text: ((profile['rareDiseases'] as List?) ?? []).join('، '));
    final chronicCtrl = TextEditingController(text: ((profile['chronicConditions'] as List?) ?? []).join('، '));
    final allergyCtrl = TextEditingController(text: ((profile['drugAllergies'] as List?) ?? []).join('، '));
    final emgPhoneCtrl = TextEditingController(text: (profile['emergencyContactPhone'] ?? '').toString());

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: Theme.of(ctx).brightness == Brightness.dark ? TiryakColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('تحديث الملف الطبي الشخصي', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: TextField(controller: bloodCtrl, decoration: const InputDecoration(labelText: 'فصيلة الدم'))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: weightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الوزن (كجم)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: rareCtrl, decoration: const InputDecoration(labelText: 'الأمراض النادرة (افصل بفاصلة)')),
              const SizedBox(height: 10),
              TextField(controller: chronicCtrl, decoration: const InputDecoration(labelText: 'الأمراض المزمنة (افصل بفاصلة)')),
              const SizedBox(height: 10),
              TextField(controller: allergyCtrl, decoration: const InputDecoration(labelText: 'الحساسية الدوائية (مثال: البنسلين)')),
              const SizedBox(height: 10),
              TextField(controller: emgPhoneCtrl, decoration: const InputDecoration(labelText: 'رقم الطوارئ')),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  List<String> splitList(String s) => s
                      .split(RegExp(r'[,،]+'))
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList();
                  await api.put('/patients/me/profile', {
                    'bloodType': bloodCtrl.text.trim(),
                    'weightKg': double.tryParse(weightCtrl.text.trim()) ?? 65,
                    'rareDiseases': splitList(rareCtrl.text),
                    'chronicConditions': splitList(chronicCtrl.text),
                    'drugAllergies': splitList(allergyCtrl.text),
                    'emergencyContactPhone': emgPhoneCtrl.text.trim(),
                  });
                  await state.loadPrivateData();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('حفظ الملف الطبي'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addDocumentDialog() async {
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();
    final titleCtrl = TextEditingController();
    final labCtrl = TextEditingController(text: 'مختبرات طبية');
    final sumCtrl = TextEditingController();
    final titleFocus = FocusNode();
    Set<String> missing = {};
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('إضافة نتيجة فحص أو تقرير طبي'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: titleFocus,
                controller: titleCtrl,
                onChanged: (_) => setDlg(() => missing.remove('title')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'اسم الفحص / التقرير *'),
                  hasError: missing.contains('title'),
                  errorText: 'يرجى إدخال اسم الفحص أو التقرير',
                ),
              ),
              const SizedBox(height: 8),
              TextField(controller: labCtrl, decoration: const InputDecoration(labelText: 'المختبر / المستشفى')),
              const SizedBox(height: 8),
              TextField(controller: sumCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'النتيجة / الملخص')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(
                      id: 'title',
                      label: 'اسم الفحص / التقرير',
                      isMissing: titleCtrl.text.trim().isEmpty,
                      focusNode: titleFocus,
                    ),
                  ],
                );
                if (!ok) return;
                await api.post('/patients/me/documents', {
                  'title': titleCtrl.text.trim(),
                  'lab': labCtrl.text.trim(),
                  'summary': sumCtrl.text.trim(),
                });
                await state.loadPrivateData();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('حفظ التقرير'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    labCtrl.dispose();
    sumCtrl.dispose();
    titleFocus.dispose();
  }

  Future<void> _openWalletTopupDialog() async {
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();
    final amtCtrl = TextEditingController(text: '5000');
    final refCtrl = TextEditingController();
    final amtFocus = FocusNode();
    final amtKey = GlobalKey();
    final receiptKey = GlobalKey();
    Set<String> missing = {};
    final picker = ImagePicker();
    String method = 'BANK_DEPOSIT';
    String? receiptName;
    String? receiptB64;
    bool busy = false;
    final pAcc = state.platformAccounts ?? {};
    final bankAcc = (pAcc['bankAccountNumber'] ?? '3099887766').toString();
    final bankName = (pAcc['bankName'] ?? 'بنك الكريمي للتمويل الأصغر').toString();
    final accName = (pAcc['bankAccountName'] ?? 'منصة ترياق للرعاية الدوائية').toString();
    final recName = (pAcc['transferReceiverName'] ?? 'الإدارة المالية - منصة ترياق').toString();
    final recPhone = (pAcc['transferReceiverPhone'] ?? '770000001').toString();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('شحن محفظة ترياق بسند إيداع / حوالة', style: TextStyle(fontSize: 15.5)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('إيداع بنكي', style: TextStyle(fontSize: 12)),
                      selected: method == 'BANK_DEPOSIT',
                      onSelected: (_) => setDlg(() => method = 'BANK_DEPOSIT'),
                    ),
                    ChoiceChip(
                      label: const Text('حوالة مالية', style: TextStyle(fontSize: 12)),
                      selected: method == 'MONEY_TRANSFER',
                      onSelected: (_) => setDlg(() => method = 'MONEY_TRANSFER'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: TiryakColors.cyan.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(method == 'BANK_DEPOSIT' ? 'حساب المنصة: $accName' : 'المستلم: $recName',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      Text(method == 'BANK_DEPOSIT' ? '$bankName • $bankAcc' : 'هاتف الحوالة: $recPhone',
                          style: const TextStyle(fontSize: 12, color: TiryakColors.emerald, fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        onPressed: () {
                          final v = method == 'BANK_DEPOSIT' ? bankAcc : recPhone;
                          Clipboard.setData(ClipboardData(text: v));
                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('تم نسخ: $v')));
                        },
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        label: const Text('نسخ الرقم', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: amtKey,
                  focusNode: amtFocus,
                  controller: amtCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setDlg(() => missing.remove('amt')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'المبلغ المودع (ر.ي) *', isDense: true),
                    hasError: missing.contains('amt'),
                    errorText: 'يرجى إدخال مبلغ صحيح أكبر من 0',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: refCtrl, decoration: const InputDecoration(labelText: 'رقم السند / الحوالة', isDense: true)),
                const SizedBox(height: 8),
                TiryakRequiredSection(
                  key: receiptKey,
                  hasError: missing.contains('receipt'),
                  errorText: 'مطلوب تصوير أو إرفاق صورة سند الإيداع / الحوالة',
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final f = await picker.pickImage(source: ImageSource.camera, maxWidth: 1000, imageQuality: 80);
                            if (f == null) return;
                            final bytes = await f.readAsBytes();
                            setDlg(() {
                              receiptName = f.name;
                              receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                              missing.remove('receipt');
                            });
                          },
                          icon: const Icon(Icons.camera_alt_outlined, size: 16),
                          label: const Text('تصوير السند', style: TextStyle(fontSize: 11.5)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                            if (f == null) return;
                            final bytes = await f.readAsBytes();
                            setDlg(() {
                              receiptName = f.name;
                              receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                              missing.remove('receipt');
                            });
                          },
                          icon: const Icon(Icons.upload_file_rounded, size: 16),
                          label: const Text('إرفاق السند *', style: TextStyle(fontSize: 11.5)),
                        ),
                      ),
                    ],
                  ),
                ),
                if (receiptName != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TiryakStatusBadge(label: 'مرفق: $receiptName', color: TiryakColors.success),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: busy
                  ? null
                  : () async {
                      final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
                      final ok = TiryakFormValidator.validateAndFocus(
                        ctx,
                        onMissingIds: (ids) => setDlg(() => missing = ids),
                        checks: [
                          TiryakFieldCheck(
                            id: 'amt',
                            label: 'المبلغ المودع',
                            isMissing: amt <= 0,
                            focusNode: amtFocus,
                            key: amtKey,
                          ),
                          TiryakFieldCheck(
                            id: 'receipt',
                            label: 'صورة سند الإيداع',
                            isMissing: receiptB64 == null,
                            key: receiptKey,
                          ),
                        ],
                      );
                      if (!ok) return;
                      setDlg(() => busy = true);
                      try {
                        await api.post('/auth/wallet/topup', {
                          'amount': amt,
                          'paymentMethod': method,
                          'paymentReference': refCtrl.text.trim(),
                          'receiptImageUrl': receiptB64,
                        });
                        await state.loadPrivateData();
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('تم إرسال طلب الشحن وسند الإيداع، سيُضاف الرصيد فور مراجعة الإدارة!'),
                              backgroundColor: TiryakColors.success,
                            ),
                          );
                        }
                      } catch (e) {
                        setDlg(() => busy = false);
                        if (ctx.mounted) TiryakFormValidator.showBanner(ctx, '$e');
                      }
                    },
              child: Text(busy ? 'جاري الإرسال...' : 'إرسال للمراجعة'),
            ),
          ],
        ),
      ),
    );
    amtCtrl.dispose();
    refCtrl.dispose();
    amtFocus.dispose();
  }

  Future<void> _addReminderDialog() async {
    final state = context.read<PatientState>();
    final medCtrl = TextEditingController();
    final doseCtrl = TextEditingController(text: 'قرص واحد');
    final timeCtrl = TextEditingController(text: '08:00');
    final medFocus = FocusNode();
    final doseFocus = FocusNode();
    final timeFocus = FocusNode();
    Set<String> missing = {};
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('إضافة منبه جرعة جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: medFocus,
                controller: medCtrl,
                onChanged: (_) => setDlg(() => missing.remove('med')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'اسم الدواء *'),
                  hasError: missing.contains('med'),
                  errorText: 'يرجى كتابة اسم الدواء',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                focusNode: doseFocus,
                controller: doseCtrl,
                onChanged: (_) => setDlg(() => missing.remove('dose')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'الجرعة *'),
                  hasError: missing.contains('dose'),
                  errorText: 'يرجى تحديد الجرعة',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                focusNode: timeFocus,
                controller: timeCtrl,
                onChanged: (_) => setDlg(() => missing.remove('time')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'الوقت (مثال: 08:00) *'),
                  hasError: missing.contains('time'),
                  errorText: 'يرجى تحديد وقت الجرعة',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(id: 'med', label: 'اسم الدواء', isMissing: medCtrl.text.trim().isEmpty, focusNode: medFocus),
                    TiryakFieldCheck(id: 'dose', label: 'الجرعة', isMissing: doseCtrl.text.trim().isEmpty, focusNode: doseFocus),
                    TiryakFieldCheck(id: 'time', label: 'الوقت', isMissing: timeCtrl.text.trim().isEmpty, focusNode: timeFocus),
                  ],
                );
                if (!ok) return;
                final messenger = ScaffoldMessenger.of(context);
                final sent = await state.addReminderOrQueue({
                  'medicineName': medCtrl.text.trim(),
                  'dosage': doseCtrl.text.trim(),
                  'timeOfDay': timeCtrl.text.trim(),
                });
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  messenger.showSnackBar(SnackBar(
                    content: Text(sent ? 'تمت إضافة منبه الجرعة بنجاح!' : 'تم حفظ المنبه محلياً وسيتم مزامنته عند عودة الإنترنت'),
                    backgroundColor: sent ? TiryakColors.success : TiryakColors.warning,
                  ));
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    medCtrl.dispose();
    doseCtrl.dispose();
    timeCtrl.dispose();
    medFocus.dispose();
    doseFocus.dispose();
    timeFocus.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final state = context.watch<PatientState>();
    final profile = state.medicalProfile;

    if (!api.isAuthenticated && profile == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.medical_information_outlined, size: 64, color: TiryakColors.emerald),
              const SizedBox(height: 12),
              const Text('ملفك الصحي وبطاقة الطوارئ بدون إنترنت',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text(
                'سجّل دخولك مرة واحدة ليتم حفظ ملفك الصحي (الأمراض، الحساسية، الأدوية السابقة) وبطاقة الطوارئ QR لتعمل دائماً حتى عند انقطاع الإنترنت.',
                textAlign: TextAlign.center,
                style: TextStyle(color: TiryakColors.lightMuted),
              ),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: widget.onOpenAuthSheet, child: const Text('تسجيل الدخول / حساب جديد')),
            ],
          ),
        ),
      );
    }

    final rare = (profile?['rareDiseases'] as List?) ?? [];
    final chronic = (profile?['chronicConditions'] as List?) ?? [];
    final allergies = (profile?['drugAllergies'] as List?) ?? [];
    final prevMeds = (profile?['previousMedications'] as List?) ?? [];
    final docs = (profile?['medicalDocuments'] as List?) ?? [];
    final qrData = jsonEncode(profile?['emergencyQrPayload'] ?? {});

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 90),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'رجوع للرئيسية',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: widget.onBackHome,
            ),
            const Expanded(
              child: Text('رعايتي، الملف الصحي ومنبه الجرعات',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Offline Emergency Card Banner (Works without internet!)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF991B1B), Color(0xFFDC2626)]),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              const Icon(Icons.qr_code_2_rounded, color: Colors.white, size: 46),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('بطاقة الطوارئ الطبية (تعمل بدون نت)',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 3),
                    Text(
                      'فصيلة الدم: ${profile?['bloodType'] ?? 'O+'} • الوزن: ${profile?['weightKg'] ?? '--'} كجم',
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              ElevatedButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => TiryakQrPreviewDialog(
                    title: 'بطاقة الطوارئ الصحية',
                    badgeText: 'متاحة بدون إنترنت 100%',
                    qrData: qrData,
                    subtitle:
                        'يمسح المسعف أو الطبيب هذا الرمز في الطوارئ لقراءة مرضك النادر، حساسيتك الدوائية، وفصيلة دمك فوراً حتى بدون إنترنت.',
                  ),
                ),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: TiryakColors.danger),
                child: const Text('إظهار QR'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (api.isAuthenticated) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_balance_wallet_rounded, color: TiryakColors.emerald),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'محفظة ترياق: ${state.wallet?['available_balance'] ?? 0} ر.ي متاح • ${state.wallet?['held_balance'] ?? 0} ر.ي بالضمان',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _openWalletTopupDialog,
                        icon: const Icon(Icons.add_card_rounded, size: 16),
                        label: const Text('شحن بسند', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  if (state.topupRequests.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...state.topupRequests.take(3).map((t) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '• شحن ${t['amount_yer']} ر.ي: ${t['status'] == 'APPROVED' ? 'تمت الإضافة ✓' : (t['status'] == 'REJECTED' ? 'مرفوض (${t['rejection_reason']})' : 'بانتظار مراجعة السند')}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: t['status'] == 'APPROVED'
                                  ? TiryakColors.success
                                  : (t['status'] == 'REJECTED' ? TiryakColors.danger : TiryakColors.warning),
                            ),
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Medical History Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('التاريخ المرضي والحساسية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    if (api.isAuthenticated && profile != null)
                      TextButton.icon(
                        onPressed: () => _editProfileSheet(profile),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('تعديل'),
                      ),
                  ],
                ),
                const Divider(),
                _SectionRow('الأمراض النادرة:', rare.isEmpty ? 'لا يوجد' : rare.join(' • ')),
                _SectionRow('الأمراض المزمنة:', chronic.isEmpty ? 'لا يوجد' : chronic.join(' • ')),
                _SectionRow('الحساسية الدوائية:', allergies.isEmpty ? 'لا يوجد' : allergies.join(' • '),
                    highlightColor: allergies.isNotEmpty ? TiryakColors.danger : null),
                _SectionRow('جهة اتصال الطوارئ:',
                    '${profile?['emergencyContactName'] ?? ''} (${profile?['emergencyContactPhone'] ?? '--'})'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Previous Medications History
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('الأدوية السابقة والحالية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (prevMeds.isEmpty)
                  const Text('لا توجد أدوية مسجلة في السجل السابق')
                else
                  ...prevMeds.map((m) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.history_rounded, color: TiryakColors.emerald),
                        title: Text('${m['name'] ?? m}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text('${m['period'] ?? ''} ${m['note'] ?? ''}'),
                      )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Lab Reports & Documents
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('التقارير والفحوصات المرفوعة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    if (api.isAuthenticated)
                      TextButton.icon(
                        onPressed: _addDocumentDialog,
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('إضافة فحص'),
                      ),
                  ],
                ),
                if (docs.isEmpty)
                  const Text('لا توجد تقارير مرفوعة بعد', style: TextStyle(color: TiryakColors.lightMuted))
                else
                  ...docs.map((d) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.description_outlined, color: TiryakColors.cyan),
                        title: Text('${d['title']}'),
                        subtitle: Text('${d['lab']} • ${d['date']}\n${d['summary']}'),
                        isThreeLine: true,
                      )),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),
        // Reminders
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('منبه الجرعات اليومي', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            if (api.isAuthenticated)
              TextButton.icon(
                onPressed: _addReminderDialog,
                icon: const Icon(Icons.add_alarm_rounded),
                label: const Text('إضافة'),
              ),
          ],
        ),
        ...state.reminders.map((r) {
          final today = DateTime.now().toIso8601String().substring(0, 10);
          final takenList = (r['taken_dates'] as List?) ?? [];
          final takenToday = takenList.contains(today);
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                takenToday ? Icons.check_circle_rounded : Icons.alarm_on_rounded,
                color: takenToday ? TiryakColors.success : TiryakColors.gold,
              ),
              title: Text('${r['medicine_name']} (${r['time_of_day']})'),
              subtitle: Text('${r['dosage']} • ${r['food_relation']} • أُخذت ${takenList.length} مرة'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!takenToday && api.isAuthenticated)
                    IconButton(
                      tooltip: 'تأكيد أخذ الجرعة اليوم',
                      icon: const Icon(Icons.check_circle_outline, color: TiryakColors.success),
                      onPressed: () async {
                        await api.patch('/patients/reminders/${r['id']}/take', {});
                        await state.loadPrivateData();
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: TiryakColors.danger),
                    onPressed: () async {
                      await api.delete('/patients/reminders/${r['id']}');
                      await state.loadPrivateData();
                    },
                  ),
                ],
              ),
            ),
          );
        }),

        if (api.isAuthenticated) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () async {
              await api.logout();
              await state.loadPrivateData();
            },
            icon: const Icon(Icons.logout_rounded, color: TiryakColors.danger),
            label: const Text('تسجيل الخروج', style: TextStyle(color: TiryakColors.danger)),
          ),
        ],
      ],
    );
  }
}

class _SectionRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? highlightColor;

  const _SectionRow(this.label, this.value, {this.highlightColor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(value,
                style: TextStyle(fontSize: 13, color: highlightColor, fontWeight: highlightColor != null ? FontWeight.bold : null)),
          ),
        ],
      ),
    );
  }
}
