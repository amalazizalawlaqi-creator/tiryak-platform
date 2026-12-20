import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

/// Interactive Guide explaining every section of the app in simple Arabic
class AppGuideDialog extends StatelessWidget {
  const AppGuideDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        Icons.search_rounded,
        TiryakColors.emerald,
        'البحث عن دواء أو بدائل',
        'اختر مدينتك (أو ابحث في كل المدن) واكتب اسم الدواء. يعرض لك النظام الدواء المطلوب، والأدوية البديلة المشابهة له بنفس المادة العلمية، وأسعار الصيدليات المتوفرة.',
      ),
      (
        Icons.store_mall_directory_outlined,
        TiryakColors.cyan,
        'الحجز والاستلام أو التوصيل',
        'اضغط "اطلب الآن" على أي دواء واختر: استلام مباشر من الصيدلية مع تذكرة QR خاصة بطلبك، أو توصيل مبرد وآمن إلى باب منزلك.',
      ),
      (
        Icons.receipt_long_rounded,
        Colors.teal,
        'إرسال روشتة لصيدلية محددة',
        'من القائمة الجانبية أو الرئيسية، اختر الصيدلية التي تريدها (تظهر أمامك مدينتها وعنوانها)، وأرسل لها صورة الروشتة لتجهيز الأدوية لك.',
      ),
      (
        Icons.medical_services_outlined,
        Colors.indigo,
        'حجز استشارة طبيب + تذكرة QR',
        'احجز استشارة لمراجعة فحوصاتك أو متابعة حالتك، وستحصل على تذكرة موعد ووصفة رقمية برمز QR تصرفها من الصيدلية لمرة واحدة فقط.',
      ),
      (
        Icons.campaign_rounded,
        TiryakColors.danger,
        'طلب توفير دواء مفقود عاجل',
        'إذا لم تجد دواءً نادراً في الصيدليات، أرسل طلباً عاجلاً ليصل تنبيه فوري لكل الصيدليات المعتمدة لتوفيره لك.',
      ),
      (
        Icons.alarm_on_rounded,
        TiryakColors.gold,
        'رعايتي، منبه الجرعات، والعمل بدون نت',
        'سجّل أدويتك ومواعيد جرعاتك، واحفظ ملفك وبطاقة الطوارئ QR وتذاكرك لتعمل دائماً حتى لو انقطع الإنترنت، وتتم المزامنة تلقائياً فور عودة الشبكة.',
      ),
    ];

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.help_outline_rounded, color: TiryakColors.emerald),
          SizedBox(width: 8),
          Expanded(child: Text('دليل استخدام ترياق (كيف يعمل التطبيق؟)', style: TextStyle(fontSize: 16))),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: items
                .map((it) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: it.$2.withValues(alpha: 0.14),
                            child: Icon(it.$1, color: it.$2, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(it.$3, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                                const SizedBox(height: 2),
                                Text(it.$4, style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted, height: 1.4)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ))
                .toList(),
          ),
        ),
      ),
      actions: [
        ElevatedButton(onPressed: () => Navigator.pop(context), child: const Text('فهمت، العودة للتطبيق')),
      ],
    );
  }
}

/// Chefaa-style Partner Pharmacy Registration Sheet right from Patient App too!
class PartnerPharmacyRegisterSheet extends StatefulWidget {
  const PartnerPharmacyRegisterSheet({super.key});

  @override
  State<PartnerPharmacyRegisterSheet> createState() => _PartnerPharmacyRegisterSheetState();
}

class _PartnerPharmacyRegisterSheetState extends State<PartnerPharmacyRegisterSheet> {
  final _ownerCtrl = TextEditingController();
  final _pharmCtrl = TextEditingController();
  final _licCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController(text: 'Tiryak@2026');
  final _pharmFocus = FocusNode();
  final _emailFocus = FocusNode();
  final _passFocus = FocusNode();
  final _pharmKey = GlobalKey();
  final _emailKey = GlobalKey();
  final _passKey = GlobalKey();
  final _docsKey = GlobalKey();
  Set<String> _missingFields = {};
  final _picker = ImagePicker();
  String _gov = 'صنعاء';
  String? _licenseImgB64;
  String? _licenseImgName;
  String? _practiceImgB64;
  String? _practiceImgName;
  bool _busy = false;

  @override
  void dispose() {
    _ownerCtrl.dispose();
    _pharmCtrl.dispose();
    _licCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _pharmFocus.dispose();
    _emailFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ok = TiryakFormValidator.validateAndFocus(
      context,
      onMissingIds: (ids) => setState(() => _missingFields = ids),
      checks: [
        TiryakFieldCheck(
          id: 'pharmName',
          label: 'اسم الصيدلية',
          isMissing: _pharmCtrl.text.trim().isEmpty,
          focusNode: _pharmFocus,
          key: _pharmKey,
        ),
        TiryakFieldCheck(
          id: 'email',
          label: 'البريد الإلكتروني',
          isMissing: _emailCtrl.text.trim().isEmpty,
          focusNode: _emailFocus,
          key: _emailKey,
        ),
        TiryakFieldCheck(
          id: 'pass',
          label: 'كلمة المرور',
          isMissing: _passCtrl.text.isEmpty,
          focusNode: _passFocus,
          key: _passKey,
        ),
        TiryakFieldCheck(
          id: 'licenseImg',
          label: 'صورة رخصة الصيدلية',
          isMissing: _licenseImgB64 == null,
          key: _docsKey,
        ),
        TiryakFieldCheck(
          id: 'practiceImg',
          label: 'صورة مزاولة المهنة',
          isMissing: _practiceImgB64 == null,
          key: _docsKey,
        ),
      ],
    );
    if (!ok) return;

    setState(() => _busy = true);
    try {
      await context.read<TiryakApiClient>().post('/auth/onboarding/staff', {
        'role': 'PHARMACIST',
        'name': _ownerCtrl.text.trim().isEmpty ? _pharmCtrl.text.trim() : _ownerCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'password': _passCtrl.text,
        'licenseNumber': _licCtrl.text.trim().isEmpty ? 'LIC-NEW-2026' : _licCtrl.text.trim(),
        'licenseImageUrl': _licenseImgB64,
        'practiceLicenseImageUrl': _practiceImgB64,
        'governorate': _gov,
        'pharmacyName': _pharmCtrl.text.trim(),
      });
      if (!mounted) return;
      Navigator.pop(context);
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تم إرسال الطلب والوثائق للمراجعة!'),
          content: const Text(
            'تم رفع صورة الرخصة وصورة مزاولة المهنة بنجاح.\nحسابك الآن بانتظار موافقة الإدارة بعد التحقق من الوثائق.',
          ),
          actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        TiryakFormValidator.showBanner(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: ListView(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              const Expanded(
                child: Text('انضم كصيدلية شريكة في ترياق', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
              ),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: TiryakColors.emerald.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'مزايا تسجيل صيدليتك:\n• نظام كاشير ومحاسبة متكامل لإدارة المبيعات والمخزون.\n• استقبال طلبات العملاء والروشتات المصورة في نطاقك.\n• سرية وخصوصية تامة لأرقام مبيعاتك وأرباحك.',
              style: TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: _pharmKey,
            focusNode: _pharmFocus,
            controller: _pharmCtrl,
            onChanged: (_) => setState(() => _missingFields.remove('pharmName')),
            decoration: TiryakFormValidator.withError(
              const InputDecoration(labelText: 'اسم الصيدلية *'),
              hasError: _missingFields.contains('pharmName'),
              errorText: 'يرجى إدخال اسم الصيدلية',
            ),
          ),
          const SizedBox(height: 10),
          TextField(controller: _ownerCtrl, decoration: const InputDecoration(labelText: 'اسم الصيدلي المسؤول')),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _gov,
            decoration: const InputDecoration(labelText: 'المدينة / المحافظة'),
            items: PatientState.allCities.where((c) => c != 'الكل').map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
            onChanged: (v) => setState(() => _gov = v ?? 'صنعاء'),
          ),
          const SizedBox(height: 10),
          TextField(controller: _licCtrl, decoration: const InputDecoration(labelText: 'رقم الترخيص الصيدلاني / السجل')),
          const SizedBox(height: 10),
          TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف للتواصل')),
          const SizedBox(height: 10),
          TextField(
            key: _emailKey,
            focusNode: _emailFocus,
            controller: _emailCtrl,
            onChanged: (_) => setState(() => _missingFields.remove('email')),
            decoration: TiryakFormValidator.withError(
              const InputDecoration(labelText: 'البريد الإلكتروني لدخول البوابة *'),
              hasError: _missingFields.contains('email'),
              errorText: 'يرجى إدخال البريد الإلكتروني',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: _passKey,
            focusNode: _passFocus,
            controller: _passCtrl,
            obscureText: true,
            onChanged: (_) => setState(() => _missingFields.remove('pass')),
            decoration: TiryakFormValidator.withError(
              const InputDecoration(labelText: 'كلمة المرور *'),
              hasError: _missingFields.contains('pass'),
              errorText: 'يرجى إدخال كلمة المرور',
            ),
          ),
          const SizedBox(height: 12),
          const Text('رفع الوثائق الرسمية (إلزامي للاعتماد):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          const SizedBox(height: 6),
          TiryakRequiredSection(
            key: _docsKey,
            hasError: _missingFields.contains('licenseImg') || _missingFields.contains('practiceImg'),
            errorText: 'مطلوب إرفاق صورة رخصة الصيدلية وصورة مزاولة المهنة',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final f = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                      if (f == null) return;
                      final bytes = await f.readAsBytes();
                      setState(() {
                        _licenseImgName = f.name;
                        _licenseImgB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                        _missingFields.remove('licenseImg');
                      });
                    },
                    icon: Icon(_licenseImgB64 != null ? Icons.check_circle : Icons.upload_file_rounded,
                        color: _licenseImgB64 != null ? TiryakColors.success : TiryakColors.emerald, size: 17),
                    label: Text(_licenseImgName ?? 'صورة رخصة الصيدلية *', overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final f = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                      if (f == null) return;
                      final bytes = await f.readAsBytes();
                      setState(() {
                        _practiceImgName = f.name;
                        _practiceImgB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                        _missingFields.remove('practiceImg');
                      });
                    },
                    icon: Icon(_practiceImgB64 != null ? Icons.check_circle : Icons.badge_outlined,
                        color: _practiceImgB64 != null ? TiryakColors.success : TiryakColors.cyan, size: 17),
                    label: Text(_practiceImgName ?? 'صورة مزاولة المهنة *', overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: _busy ? null : _submit,
            icon: const Icon(Icons.store_mall_directory_rounded),
            label: Text(_busy ? 'جاري التسجيل...' : 'تسجيل الصيدلية والانضمام الآن'),
          ),
        ],
      ),
    );
  }
}

/// Send Prescription Photo or Details to a Specific Pharmacy (showing its City)
class SendRxToPharmacySheet extends StatefulWidget {
  final VoidCallback onRequireAuth;
  final VoidCallback onSent;
  const SendRxToPharmacySheet({super.key, required this.onRequireAuth, required this.onSent});

  @override
  State<SendRxToPharmacySheet> createState() => _SendRxToPharmacySheetState();
}

class _SendRxToPharmacySheetState extends State<SendRxToPharmacySheet> {
  String? _selectedPharmacyId;
  String _userCity = 'صنعاء';
  final _subjCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _subjFocus = FocusNode();
  final _subjKey = GlobalKey();
  final _rxPhotoKey = GlobalKey();
  Set<String> _missingFields = {};
  final _picker = ImagePicker();
  String? _photoPreviewName;
  String? _photoBase64;
  bool _busy = false;

  static const Map<String, List<double>> _cityCoords = TiryakConstants.governorateCoords;

  @override
  void initState() {
    super.initState();
    final gov = context.read<PatientState>().selectedGov;
    if (gov != 'الكل' && _cityCoords.containsKey(gov)) {
      _userCity = gov;
    }
  }

  double _calcDistKm(double? lat2, double? lng2) {
    if (lat2 == null || lng2 == null) return 9999;
    final c = _cityCoords[_userCity] ?? [15.3694, 44.1910];
    double toRad(double d) => d * math.pi / 180.0;
    const r = 6371.0;
    final dLat = toRad(lat2 - c[0]);
    final dLng = toRad(lng2 - c[1]);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(toRad(c[0])) * math.cos(toRad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    final dist = r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return (dist * 10).roundToDouble() / 10;
  }

  @override
  void dispose() {
    _subjCtrl.dispose();
    _notesCtrl.dispose();
    _subjFocus.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource src) async {
    try {
      final f = await _picker.pickImage(source: src, maxWidth: 1000, imageQuality: 80);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      setState(() {
        _photoPreviewName = f.name;
        _photoBase64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
        _missingFields.remove('rxSubj');
      });
    } catch (e) {
      if (mounted) {
        TiryakFormValidator.showBanner(context, 'تعذر اختيار الصورة: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final api = context.watch<TiryakApiClient>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final sortedPharms = state.pharmacies.map((p) {
      final lat = (p['latitude'] as num?)?.toDouble();
      final lng = (p['longitude'] as num?)?.toDouble();
      return {
        ...p,
        '_distKm': _calcDistKm(lat, lng),
      };
    }).toList()
      ..sort((a, b) => (a['_distKm'] as double).compareTo(b['_distKm'] as double));

    if ((_selectedPharmacyId == null || !sortedPharms.any((p) => p['id'].toString() == _selectedPharmacyId)) &&
        sortedPharms.isNotEmpty) {
      _selectedPharmacyId = sortedPharms.first['id'].toString();
    }

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: ListView(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              const Expanded(
                child: Text('إرسال روشتة لأقرب صيدلية محددة', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const Text(
            'حدد موقعك الحالي ليتم ترتيب الصيدليات تلقائياً من الأقرب إليك، ثم اختر الصيدلية المطلوبة وأرفق الروشتة.',
            style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted, height: 1.4),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _userCity,
            decoration: const InputDecoration(labelText: 'مدينتك الحالية (لترتيب الصيدليات حسب الأقرب)'),
            items: _cityCoords.keys.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
            onChanged: (v) => setState(() {
              _userCity = v ?? 'صنعاء';
              _selectedPharmacyId = null; // Auto-select the new nearest pharmacy!
            }),
          ),
          const SizedBox(height: 10),
          if (sortedPharms.isNotEmpty) ...[
            const Text('اختر الصيدلية المستلمة (مرتبة حسب الأقرب إليك *):',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 6),
            ...sortedPharms.take(5).toList().asMap().entries.map((entry) {
              final idx = entry.key;
              final p = entry.value;
              final pid = p['id'].toString();
              final isSelected = pid == _selectedPharmacyId;
              final dist = p['_distKm'] as double;
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: isSelected ? TiryakColors.emerald : TiryakColors.lightBorder,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: ListTile(
                  dense: true,
                  onTap: () => setState(() => _selectedPharmacyId = pid),
                  leading: Icon(
                    isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: isSelected ? TiryakColors.emerald : TiryakColors.lightMuted,
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text('${p['name']} (${p['governorate']})',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                      if (idx == 0)
                        const TiryakStatusBadge(label: 'الأقرب لك', color: TiryakColors.success),
                    ],
                  ),
                  subtitle: Text('${p['address'] ?? ''} • تبعد ~$dist كم', style: const TextStyle(fontSize: 11.5)),
                ),
              );
            }),
          ] else
            const Text('لا توجد صيدليات معتمدة متاحة حالياً.', style: TextStyle(color: TiryakColors.danger)),
          const SizedBox(height: 12),
          TiryakRequiredSection(
            key: _rxPhotoKey,
            hasError: _missingFields.contains('rxSubj'),
            errorText: 'يرجى تصوير/إرفاق صورة الروشتة أو كتابة اسم الدواء الرئيسي أدناه',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickPhoto(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('تصوير الروشتة'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickPhoto(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('من المعرض'),
                  ),
                ),
              ],
            ),
          ),
          if (_photoPreviewName != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TiryakStatusBadge(
                label: 'تم إرفاق الصورة: $_photoPreviewName',
                color: TiryakColors.success,
                icon: Icons.check_circle_outline,
              ),
            ),
          const SizedBox(height: 10),
          TextField(
            key: _subjKey,
            focusNode: _subjFocus,
            controller: _subjCtrl,
            onChanged: (_) => setState(() => _missingFields.remove('rxSubj')),
            decoration: TiryakFormValidator.withError(
              const InputDecoration(labelText: 'عنوان الطلب / اسم الدواء الرئيسي في الروشتة'),
              hasError: _missingFields.contains('rxSubj'),
              errorText: 'اكتب اسم الدواء أو أرفق صورة الروشتة',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'ملاحظات إضافية للصيدلي (الكمية المطلوبة أو رقم التواصل)'),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            icon: const Icon(Icons.send_rounded),
            label: Text(api.isAuthenticated ? 'إرسال الروشتة للصيدلية الآن' : 'سجّل الدخول لإرسال الروشتة'),
            onPressed: _busy
                ? null
                : () async {
                    if (!api.isAuthenticated) {
                      Navigator.pop(context);
                      widget.onRequireAuth();
                      return;
                    }
                    final hasRxContent = _subjCtrl.text.trim().isNotEmpty || _photoBase64 != null;
                    final ok = TiryakFormValidator.validateAndFocus(
                      context,
                      onMissingIds: (ids) => setState(() => _missingFields = ids),
                      checks: [
                        TiryakFieldCheck(
                          id: 'rxPharm',
                          label: 'تحديد الصيدلية المستلمة',
                          isMissing: _selectedPharmacyId == null || _selectedPharmacyId!.isEmpty,
                        ),
                        TiryakFieldCheck(
                          id: 'rxSubj',
                          label: 'اسم الدواء أو صورة الروشتة',
                          isMissing: !hasRxContent,
                          focusNode: _subjFocus,
                          key: _subjKey,
                        ),
                      ],
                    );
                    if (!ok) return;

                    final subject = _subjCtrl.text.trim().isNotEmpty
                        ? _subjCtrl.text.trim()
                        : 'صورة روشتة مرفقة';
                    setState(() => _busy = true);
                    try {
                      await api.post('/consultations', {
                        'consultationType': 'PHARMACIST_RX_REVIEW',
                        'pharmacyId': _selectedPharmacyId,
                        'subject': subject,
                        'symptomsOrNotes': _notesCtrl.text.trim(),
                        'attachmentUrl': _photoBase64,
                      });
                      await state.loadPrivateData();
                      if (!context.mounted) return;
                      Navigator.pop(context);
                      widget.onSent();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('تم إرسال الروشتة إلى الصيدلية المحددة بنجاح!'),
                          backgroundColor: TiryakColors.success,
                        ),
                      );
                    } catch (e) {
                      if (mounted) {
                        TiryakFormValidator.showBanner(context, '$e');
                      }
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
          ),
        ],
      ),
    );
  }
}

/// Non-Purchase Stock Check: Ask a specific/nearest pharmacy if a medicine is available
class AvailabilityInquirySheet extends StatefulWidget {
  final VoidCallback onRequireAuth;
  final VoidCallback onSent;
  final String initialMedicineName;
  final String? initialPharmacyId;

  const AvailabilityInquirySheet({
    super.key,
    required this.onRequireAuth,
    required this.onSent,
    this.initialMedicineName = '',
    this.initialPharmacyId,
  });

  @override
  State<AvailabilityInquirySheet> createState() => _AvailabilityInquirySheetState();
}

class _AvailabilityInquirySheetState extends State<AvailabilityInquirySheet> {
  final _medCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _medFocus = FocusNode();
  final _medKey = GlobalKey();
  Set<String> _missingFields = {};
  String _city = 'صنعاء';
  String? _pharmacyId;
  int _qty = 1;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _medCtrl.text = widget.initialMedicineName;
    _pharmacyId = widget.initialPharmacyId;
    final gov = context.read<PatientState>().selectedGov;
    if (gov != 'الكل' && TiryakConstants.governorateCoords.containsKey(gov)) {
      _city = gov;
    }
  }

  @override
  void dispose() {
    _medCtrl.dispose();
    _notesCtrl.dispose();
    _medFocus.dispose();
    super.dispose();
  }

  double _dist(double? lat2, double? lng2) {
    if (lat2 == null || lng2 == null) return 9999;
    final c = TiryakConstants.governorateCoords[_city] ?? [15.3694, 44.1910];
    double toRad(double d) => d * math.pi / 180.0;
    const r = 6371.0;
    final dLat = toRad(lat2 - c[0]);
    final dLng = toRad(lng2 - c[1]);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(toRad(c[0])) * math.cos(toRad(lat2)) * math.pow(math.sin(dLng / 2), 2);
    final dist = r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return (dist * 10).roundToDouble() / 10;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final api = context.watch<TiryakApiClient>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final sortedPharms = state.pharmacies
        .map((p) => {
              ...p,
              '_dist': _dist((p['latitude'] as num?)?.toDouble(), (p['longitude'] as num?)?.toDouble()),
            })
        .toList()
      ..sort((a, b) => (a['_dist'] as double).compareTo(b['_dist'] as double));

    if ((_pharmacyId == null || !sortedPharms.any((p) => p['id'].toString() == _pharmacyId)) &&
        sortedPharms.isNotEmpty) {
      _pharmacyId = sortedPharms.first['id'].toString();
    }

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.82,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: ListView(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              const Expanded(
                child: Text('طلب التأكد من توفر دواء (بدون شراء)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: TiryakColors.cyan.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'هذه الخانة مخصصة للاستفسار والتأكد من توفر الدواء لدى الصيدلية قبل إتمام الشراء، وسيصلك رد الصيدلي فور التأكد.',
              style: TextStyle(fontSize: 12.5, height: 1.4),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: _medKey,
            focusNode: _medFocus,
            controller: _medCtrl,
            onChanged: (_) => setState(() => _missingFields.remove('medName')),
            decoration: TiryakFormValidator.withError(
              const InputDecoration(
                labelText: 'اسم الدواء المطلوب التأكد من توفره *',
                prefixIcon: Icon(Icons.medication_outlined, color: TiryakColors.emerald),
              ),
              hasError: _missingFields.contains('medName'),
              errorText: 'يرجى كتابة اسم الدواء المطلوب',
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _city,
            decoration: const InputDecoration(labelText: 'محافظتك الحالية'),
            items: TiryakConstants.governorateCoords.keys
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) => setState(() {
              _city = v ?? 'صنعاء';
              _pharmacyId = null;
            }),
          ),
          const SizedBox(height: 10),
          if (sortedPharms.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey('inq_pharm_$_city'),
              initialValue: _pharmacyId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'اختر الصيدلية المراد الاستفسار منها *'),
              items: sortedPharms
                  .map((p) => DropdownMenuItem<String>(
                        value: p['id'].toString(),
                        child: Text('${p['name']} (${p['governorate']}) — ~${p['_dist']} كم', overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _pharmacyId = v),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('الكمية المطلوبة:', style: TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              IconButton(
                onPressed: _qty > 1 ? () => setState(() => _qty--) : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('$_qty', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              IconButton(
                onPressed: () => setState(() => _qty++),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          TextField(
            controller: _notesCtrl,
            decoration: const InputDecoration(labelText: 'ملاحظات إضافية للصيدلي (تركيز معين أو شركة)'),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(api.isAuthenticated ? 'إرسال استفسار التوفر للصيدلية' : 'سجّل الدخول لإرسال الاستفسار'),
            onPressed: _busy
                ? null
                : () async {
                    if (!api.isAuthenticated) {
                      Navigator.pop(context);
                      widget.onRequireAuth();
                      return;
                    }
                    final ok = TiryakFormValidator.validateAndFocus(
                      context,
                      onMissingIds: (ids) => setState(() => _missingFields = ids),
                      checks: [
                        TiryakFieldCheck(
                          id: 'medName',
                          label: 'اسم الدواء المطلوب',
                          isMissing: _medCtrl.text.trim().isEmpty,
                          focusNode: _medFocus,
                          key: _medKey,
                        ),
                        TiryakFieldCheck(
                          id: 'pharmId',
                          label: 'اختيار الصيدلية',
                          isMissing: _pharmacyId == null,
                        ),
                      ],
                    );
                    if (!ok) return;
                    setState(() => _busy = true);
                    try {
                      await state.submitAvailabilityInquiry(
                        pharmacyId: _pharmacyId!,
                        medicineName: _medCtrl.text.trim(),
                        governorate: _city,
                        quantity: _qty,
                        notes: _notesCtrl.text.trim(),
                      );
                      if (!context.mounted) return;
                      Navigator.pop(context);
                      widget.onSent();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('تم إرسال استفسار التوفر للصيدلية، سيصلك الرد قريباً!'),
                          backgroundColor: TiryakColors.success,
                        ),
                      );
                    } catch (e) {
                      if (mounted) {
                        TiryakFormValidator.showBanner(context, '$e');
                      }
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
          ),
        ],
      ),
    );
  }
}
