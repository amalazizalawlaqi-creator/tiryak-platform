import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';

class PharmacyLoginScreen extends StatefulWidget {
  const PharmacyLoginScreen({super.key});

  @override
  State<PharmacyLoginScreen> createState() => _PharmacyLoginScreenState();
}

class _PharmacyLoginScreenState extends State<PharmacyLoginScreen> {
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
            label: 'بريد الصيدلية',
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
      if (user['role'] != 'PHARMACIST') {
        setState(() => _error = 'هذا التطبيق مخصص للصيدليات المعتمدة فقط.');
        return;
      }
      await api.saveSession(res['token'], user);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openRegisterPharmacySheet() {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final passCtrl = TextEditingController(text: 'Tiryak@2026');
    final licCtrl = TextEditingController();
    final placeCtrl = TextEditingController();
    final placeFocus = FocusNode();
    final nameFocus = FocusNode();
    final emailFocus = FocusNode();
    final passFocus = FocusNode();
    final placeKey = GlobalKey();
    final nameKey = GlobalKey();
    final emailKey = GlobalKey();
    final passKey = GlobalKey();
    final docsKey = GlobalKey();
    Set<String> missingFields = {};
    final picker = ImagePicker();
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
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(ctx)),
                    const Expanded(
                      child: Text('انضم لشبكة ترياق للصيدليات', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: TiryakColors.emerald.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    '• نظام كاشير ومحاسبة وجرد مخزون متكامل للصيدلية.\n• استقبال طلبات العملاء والروشتات المصورة فوراً.\n• حماية وخصوصية تامة لمبيعاتك وأرباحك.',
                    style: TextStyle(fontSize: 12, height: 1.45),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: placeKey,
                  focusNode: placeFocus,
                  controller: placeCtrl,
                  onChanged: (_) => setModal(() => missingFields.remove('place')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'اسم الصيدلية *'),
                    hasError: missingFields.contains('place'),
                    errorText: 'يرجى إدخال اسم الصيدلية',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: nameKey,
                  focusNode: nameFocus,
                  controller: nameCtrl,
                  onChanged: (_) => setModal(() => missingFields.remove('owner')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'اسم الصيدلي المسؤول *'),
                    hasError: missingFields.contains('owner'),
                    errorText: 'يرجى إدخال اسم الصيدلي المسؤول',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: licCtrl, decoration: const InputDecoration(labelText: 'رقم الترخيص الصيدلاني / السجل')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: gov,
                  decoration: const InputDecoration(labelText: 'المدينة / المحافظة'),
                  items: TiryakConstants.yemenGovernorates
                      .where((g) => g != 'الكل')
                      .map((g) => DropdownMenuItem(value: g, child: Text(g)))
                      .toList(),
                  onChanged: (v) => setModal(() => gov = v ?? 'صنعاء'),
                ),
                const SizedBox(height: 8),
                TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف')),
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
                TextField(
                  key: passKey,
                  focusNode: passFocus,
                  controller: passCtrl,
                  obscureText: true,
                  onChanged: (_) => setModal(() => missingFields.remove('pass')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'كلمة المرور *'),
                    hasError: missingFields.contains('pass'),
                    errorText: 'يرجى إدخال كلمة المرور',
                  ),
                ),
                const SizedBox(height: 12),
                const Text('الوثائق الرسمية المطلوبة للاعتماد:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                TiryakRequiredSection(
                  key: docsKey,
                  hasError: missingFields.contains('licenseImg') || missingFields.contains('practiceImg'),
                  errorText: 'مطلوب إرفاق صورة رخصة الصيدلية وصورة مزاولة المهنة',
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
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
                          icon: Icon(
                            licenseImgB64 != null ? Icons.check_circle_rounded : Icons.upload_file_rounded,
                            color: licenseImgB64 != null ? TiryakColors.success : TiryakColors.emerald,
                            size: 18,
                          ),
                          label: Text(licenseImgName ?? 'صورة رخصة الصيدلية *', overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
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
                          icon: Icon(
                            practiceImgB64 != null ? Icons.check_circle_rounded : Icons.badge_outlined,
                            color: practiceImgB64 != null ? TiryakColors.success : TiryakColors.cyan,
                            size: 18,
                          ),
                          label: Text(practiceImgName ?? 'صورة مزاولة المهنة *', overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          final ok = TiryakFormValidator.validateAndFocus(
                            ctx,
                            onMissingIds: (ids) => setModal(() => missingFields = ids),
                            checks: [
                              TiryakFieldCheck(
                                id: 'place',
                                label: 'اسم الصيدلية',
                                isMissing: placeCtrl.text.trim().isEmpty,
                                focusNode: placeFocus,
                                key: placeKey,
                              ),
                              TiryakFieldCheck(
                                id: 'owner',
                                label: 'اسم الصيدلي المسؤول',
                                isMissing: nameCtrl.text.trim().isEmpty,
                                focusNode: nameFocus,
                                key: nameKey,
                              ),
                              TiryakFieldCheck(
                                id: 'email',
                                label: 'البريد الإلكتروني',
                                isMissing: emailCtrl.text.trim().isEmpty,
                                focusNode: emailFocus,
                                key: emailKey,
                              ),
                              TiryakFieldCheck(
                                id: 'pass',
                                label: 'كلمة المرور',
                                isMissing: passCtrl.text.isEmpty,
                                focusNode: passFocus,
                                key: passKey,
                              ),
                              TiryakFieldCheck(
                                id: 'licenseImg',
                                label: 'صورة رخصة الصيدلية',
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
                              'role': 'PHARMACIST',
                              'name': nameCtrl.text.trim(),
                              'email': emailCtrl.text.trim(),
                              'phone': phoneCtrl.text.trim(),
                              'password': passCtrl.text,
                              'licenseNumber': licCtrl.text.trim().isEmpty ? 'LIC-NEW-2026' : licCtrl.text.trim(),
                              'licenseImageUrl': licenseImgB64,
                              'practiceLicenseImageUrl': practiceImgB64,
                              'governorate': gov,
                              'pharmacyName': placeCtrl.text.trim(),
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
                  icon: const Icon(Icons.store_mall_directory_rounded),
                  label: Text(busy ? 'جاري إرسال الوثائق...' : 'إرسال طلب الاعتماد والوثائق للإدارة'),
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
      placeFocus.dispose();
      nameFocus.dispose();
      emailFocus.dispose();
      passFocus.dispose();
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
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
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
                      'ترياق للصيدليات',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                    ),
                    const Text(
                      'نظام الكاشير والمحاسبة وإدارة المخزون والطلبات للصيدليات',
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
                        const InputDecoration(labelText: 'بريد الصيدلية *'),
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
                      child: Text(_busy ? 'جاري الدخول...' : 'دخول إلى نظام الصيدلية'),
                    ),
                    const Divider(height: 28),
                    const Text('دخول سريع للصيدليات المعتمدة:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _login('pharmacist@tiryak.ye'),
                          icon: const Icon(Icons.local_pharmacy_outlined, size: 17, color: TiryakColors.emerald),
                          label: const Text('صيدلي صنعاء', style: TextStyle(color: TiryakColors.emerald, fontWeight: FontWeight.bold)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _login('pharmacist.aden@tiryak.ye'),
                          icon: const Icon(Icons.ac_unit_rounded, size: 17, color: TiryakColors.cyan),
                          label: const Text('صيدلي عدن', style: TextStyle(color: TiryakColors.cyan, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _openRegisterPharmacySheet,
                      icon: const Icon(Icons.store_mall_directory_rounded),
                      label: const Text('تسجيل صيدلية جديدة كشريك في ترياق'),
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
