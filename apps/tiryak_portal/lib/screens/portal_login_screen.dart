import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';

class PortalLoginScreen extends StatefulWidget {
  const PortalLoginScreen({super.key});

  @override
  State<PortalLoginScreen> createState() => _PortalLoginScreenState();
}

class _PortalLoginScreenState extends State<PortalLoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController(text: 'Tiryak@2026');
  final _emailFocus = FocusNode();
  final _passFocus = FocusNode();
  final _emailKey = GlobalKey();
  final _passKey = GlobalKey();
  Set<String> _missingFields = {};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _emailFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _login([String? presetEmail]) async {
    final email = presetEmail ?? _emailCtrl.text.trim();
    if (presetEmail == null) {
      final ok = TiryakFormValidator.validateAndFocus(
        context,
        onMissingIds: (ids) => setState(() => _missingFields = ids),
        checks: [
          TiryakFieldCheck(
            id: 'loginEmail',
            label: 'البريد الإلكتروني',
            isMissing: email.isEmpty,
            focusNode: _emailFocus,
            key: _emailKey,
          ),
          TiryakFieldCheck(
            id: 'loginPass',
            label: 'كلمة المرور',
            isMissing: _passCtrl.text.isEmpty,
            focusNode: _passFocus,
            key: _passKey,
          ),
        ],
      );
      if (!ok) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = context.read<TiryakApiClient>();
    try {
      final res = await api.post('/auth/login', {'email': email, 'password': _passCtrl.text});
      final user = Map<String, dynamic>.from(res['user']);
      if (user['role'] != 'DOCTOR' && user['role'] != 'ADMIN') {
        setState(() => _error = 'هذه البوابة للطبيب والإدارة فقط؛ استخدم تطبيق "ترياق للصيدليات" للصيدلي وتطبيق "ترياق" للمريض.');
        return;
      }
      await api.saveSession(res['token'], user);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openSelfOnboardingSheet() {
    String role = 'DOCTOR';
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final passCtrl = TextEditingController(text: 'Tiryak@2026');
    final licCtrl = TextEditingController();
    final placeCtrl = TextEditingController();
    final nameFocus = FocusNode();
    final placeFocus = FocusNode();
    final emailFocus = FocusNode();
    final nameKey = GlobalKey();
    final placeKey = GlobalKey();
    final emailKey = GlobalKey();
    final docsKey = GlobalKey();
    Set<String> missingFields = {};
    final picker = ImagePicker();
    String selectedDocSpec = TiryakConstants.diseaseSpecialties.first['specialty'].toString();
    String gov = 'صنعاء';
    String? licenseImgB64;
    String? licenseImgName;
    String? practiceImgB64;
    String? practiceImgName;
    bool busy = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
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
                const Text('تسجيل صيدلية أو عيادة كشريك في ترياق',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: TiryakColors.emerald.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    '• انضم لشبكة ترياق (بنموذج شركاء شفاء): نظام كاشير ومحاسبة متكامل، استقبال طلبات المرضى والروشتات المصورة في نطاقك الجغرافي، وسرية تامة لمبيعاتك وأرباحك.',
                    style: TextStyle(fontSize: 12, height: 1.45),
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'PHARMACIST', label: Text('صيدلية معتمدة')),
                    ButtonSegment(value: 'DOCTOR', label: Text('طبيب أخصائي')),
                  ],
                  selected: {role},
                  onSelectionChanged: (s) => setModal(() {
                    role = s.first;
                    missingFields.clear();
                  }),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: nameKey,
                  focusNode: nameFocus,
                  controller: nameCtrl,
                  onChanged: (_) => setModal(() => missingFields.remove('name')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'الاسم الكامل *'),
                    hasError: missingFields.contains('name'),
                    errorText: 'يرجى إدخال الاسم الكامل',
                  ),
                ),
                const SizedBox(height: 8),
                if (role == 'DOCTOR') ...[
                  DropdownButtonFormField<String>(
                    initialValue: selectedDocSpec,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'التخصص الطبي (مرتبط بنوع المرض عند المريض) *'),
                    items: TiryakConstants.diseaseSpecialties
                        .map((e) => DropdownMenuItem<String>(
                              value: e['specialty'].toString(),
                              child: Text('${e['specialty']} (${e['disease']})', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setModal(() => selectedDocSpec = v ?? selectedDocSpec),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  key: placeKey,
                  focusNode: placeFocus,
                  controller: placeCtrl,
                  onChanged: (_) => setModal(() => missingFields.remove('place')),
                  decoration: TiryakFormValidator.withError(
                    InputDecoration(labelText: role == 'PHARMACIST' ? 'اسم الصيدلية *' : 'اسم المستشفى أو العيادة *'),
                    hasError: missingFields.contains('place'),
                    errorText: role == 'PHARMACIST' ? 'يرجى إدخال اسم الصيدلية' : 'يرجى إدخال اسم المستشفى أو العيادة',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: licCtrl, decoration: const InputDecoration(labelText: 'رقم ترخيص مزاولة المهنة')),
                const SizedBox(height: 8),
                TextField(
                  key: emailKey,
                  focusNode: emailFocus,
                  controller: emailCtrl,
                  onChanged: (_) => setModal(() => missingFields.remove('email')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'البريد الإلكتروني *'),
                    hasError: missingFields.contains('email'),
                    errorText: 'يرجى إدخال البريد الإلكتروني',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: gov,
                  decoration: const InputDecoration(labelText: 'المحافظة'),
                  items: TiryakConstants.yemenGovernorates
                      .where((g) => g != 'الكل')
                      .map((g) => DropdownMenuItem(value: g, child: Text(g)))
                      .toList(),
                  onChanged: (v) => setModal(() => gov = v ?? 'صنعاء'),
                ),
                const SizedBox(height: 10),
                TiryakRequiredSection(
                  key: docsKey,
                  hasError: missingFields.contains('licenseImg') || missingFields.contains('practiceImg'),
                  errorText: role == 'PHARMACIST'
                      ? 'مطلوب إرفاق صورة ترخيص الصيدلية وصورة مزاولة المهنة'
                      : 'مطلوب إرفاق صورة شهادة مزاولة المهنة للطبيب',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                          if (f == null) return;
                          final bytes = await f.readAsBytes();
                          setModal(() {
                            licenseImgName = f.name;
                            licenseImgB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                            missingFields.remove('licenseImg');
                          });
                        },
                        icon: Icon(licenseImgB64 != null ? Icons.check_circle : Icons.upload_file_rounded,
                            color: licenseImgB64 != null ? TiryakColors.success : TiryakColors.emerald, size: 17),
                        label: Text(licenseImgName ?? (role == 'PHARMACIST' ? 'صورة ترخيص الصيدلية *' : 'صورة الشهادة / الترخيص')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                          if (f == null) return;
                          final bytes = await f.readAsBytes();
                          setModal(() {
                            practiceImgName = f.name;
                            practiceImgB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                            missingFields.remove('practiceImg');
                          });
                        },
                        icon: Icon(practiceImgB64 != null ? Icons.check_circle : Icons.badge_outlined,
                            color: practiceImgB64 != null ? TiryakColors.success : TiryakColors.cyan, size: 17),
                        label: Text(practiceImgName ?? 'صورة مزاولة المهنة *'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final ok = TiryakFormValidator.validateAndFocus(
                            ctx,
                            onMissingIds: (ids) => setModal(() => missingFields = ids),
                            checks: [
                              TiryakFieldCheck(
                                id: 'name',
                                label: 'الاسم الكامل',
                                isMissing: nameCtrl.text.trim().isEmpty,
                                focusNode: nameFocus,
                                key: nameKey,
                              ),
                              TiryakFieldCheck(
                                id: 'place',
                                label: role == 'PHARMACIST' ? 'اسم الصيدلية' : 'اسم المستشفى أو العيادة',
                                isMissing: placeCtrl.text.trim().isEmpty,
                                focusNode: placeFocus,
                                key: placeKey,
                              ),
                              TiryakFieldCheck(
                                id: 'email',
                                label: 'البريد الإلكتروني',
                                isMissing: emailCtrl.text.trim().isEmpty,
                                focusNode: emailFocus,
                                key: emailKey,
                              ),
                              if (role == 'PHARMACIST')
                                TiryakFieldCheck(
                                  id: 'licenseImg',
                                  label: 'صورة ترخيص الصيدلية',
                                  isMissing: licenseImgB64 == null,
                                  key: docsKey,
                                ),
                              TiryakFieldCheck(
                                id: 'practiceImg',
                                label: 'صورة مزاولة المهنة',
                                isMissing: practiceImgB64 == null,
                                key: docsKey,
                              ),
                            ],
                          );
                          if (!ok) return;
                          setModal(() => busy = true);
                          try {
                            final api = context.read<TiryakApiClient>();
                            final res = await api.post('/auth/onboarding/staff', {
                              'role': role,
                              'name': nameCtrl.text.trim(),
                              'email': emailCtrl.text.trim(),
                              'phone': phoneCtrl.text.trim(),
                              'password': passCtrl.text,
                              'licenseNumber': licCtrl.text.trim(),
                              'licenseImageUrl': licenseImgB64 ?? '',
                              'practiceLicenseImageUrl': practiceImgB64 ?? '',
                              'governorate': gov,
                              'pharmacyName': placeCtrl.text.trim(),
                              'specialization': role == 'DOCTOR' ? selectedDocSpec : placeCtrl.text.trim(),
                              'hospitalOrClinic': placeCtrl.text.trim(),
                            });
                            await api.saveSession(res['token'], Map<String, dynamic>.from(res['user']));
                            if (ctx.mounted) Navigator.pop(ctx);
                          } catch (e) {
                            setModal(() => busy = false);
                            if (ctx.mounted) {
                              TiryakFormValidator.showBanner(ctx, e.toString());
                            }
                          }
                        },
                  child: Text(busy ? 'جاري التسجيل...' : 'إرسال طلب الاعتماد والدخول'),
                ),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      nameCtrl.dispose();
      emailCtrl.dispose();
      phoneCtrl.dispose();
      passCtrl.dispose();
      licCtrl.dispose();
      placeCtrl.dispose();
      nameFocus.dispose();
      placeFocus.dispose();
      emailFocus.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: 'إعداد عنوان الخادم',
                        icon: const Icon(Icons.dns_outlined),
                        onPressed: () {
                          final api = context.read<TiryakApiClient>();
                          final ctrl = TextEditingController(text: api.baseUrl);
                          showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('عنوان الخادم (للربط من الهاتف)'),
                              content: TextField(
                                controller: ctrl,
                                decoration: const InputDecoration(labelText: 'مثال: http://10.0.3.221:5050/api'),
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                                ElevatedButton(
                                  onPressed: () async {
                                    await api.setCustomServerUrl(ctrl.text);
                                    if (ctx.mounted) Navigator.pop(ctx);
                                  },
                                  child: const Text('حفظ'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const Center(child: TiryakLogo(height: 76)),
                    const SizedBox(height: 10),
                    const Text(
                      'بوابة الطبيب والإدارة',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const Text(
                      'واجهة الأطباء (الاستشارات والوصفات QR) والرقابة الإدارية',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted),
                    ),
                    const SizedBox(height: 18),
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: TiryakColors.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(_error!, style: const TextStyle(color: TiryakColors.danger, fontSize: 13)),
                      ),
                    TextField(
                      key: _emailKey,
                      focusNode: _emailFocus,
                      controller: _emailCtrl,
                      onChanged: (_) => setState(() => _missingFields.remove('loginEmail')),
                      decoration: TiryakFormValidator.withError(
                        const InputDecoration(labelText: 'البريد الإلكتروني *'),
                        hasError: _missingFields.contains('loginEmail'),
                        errorText: 'يرجى إدخال البريد الإلكتروني',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: _passKey,
                      focusNode: _passFocus,
                      controller: _passCtrl,
                      obscureText: true,
                      onChanged: (_) => setState(() => _missingFields.remove('loginPass')),
                      decoration: TiryakFormValidator.withError(
                        const InputDecoration(labelText: 'كلمة المرور *'),
                        hasError: _missingFields.contains('loginPass'),
                        errorText: 'يرجى إدخال كلمة المرور',
                      ),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      onPressed: _busy ? null : () => _login(),
                      child: Text(_busy ? 'جاري التحقق...' : 'دخول إلى البوابة'),
                    ),
                    const Divider(height: 28),
                    const Text('دخول سريع حسب الدور (للعرض والمناقشة):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _QuickRoleBtn('الطبيب (د. سارة)', Icons.medical_services_outlined, TiryakColors.cyan,
                            () => _login('doctor@tiryak.ye')),
                        _QuickRoleBtn('الأدمن (الرقابة)', Icons.admin_panel_settings_outlined, TiryakColors.gold,
                            () => _login('admin@tiryak.ye')),
                      ],
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _openSelfOnboardingSheet,
                      icon: const Icon(Icons.app_registration_rounded),
                      label: const Text('تسجيل صيدلية أو طبيب جديد'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickRoleBtn extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _QuickRoleBtn(this.label, this.icon, this.color, this.onTap);

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(side: BorderSide(color: color)),
      icon: Icon(icon, size: 17, color: color),
      label: Text(label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.bold)),
    );
  }
}
