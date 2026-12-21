import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'state/patient_state.dart';
import 'screens/home_tab.dart';
import 'screens/discover_map_tab.dart';
import 'screens/orders_rx_tab.dart';
import 'screens/health_profile_tab.dart';
import 'screens/consult_ai_sheets.dart';
import 'screens/patient_dialogs.dart';
import 'screens/cart_sheet.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = TiryakApiClient();
  await api.init();
  final state = PatientState(api);
  state.loadAll();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: api),
        ChangeNotifierProvider.value(value: state),
      ],
      child: const TiryakPatientApp(),
    ),
  );
}

class TiryakPatientApp extends StatefulWidget {
  const TiryakPatientApp({super.key});

  @override
  State<TiryakPatientApp> createState() => _TiryakPatientAppState();
}

class _TiryakPatientAppState extends State<TiryakPatientApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ترياق | Tiryak',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar', 'YE'),
      supportedLocales: const [Locale('ar', 'YE'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: TiryakTheme.light(),
      darkTheme: TiryakTheme.dark(),
      themeMode: _themeMode,
      home: PatientShell(
        isDark: _themeMode == ThemeMode.dark,
        onToggleTheme: () => setState(() {
          _themeMode = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
        }),
      ),
    );
  }
}

class PatientShell extends StatefulWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const PatientShell({super.key, required this.isDark, required this.onToggleTheme});

  @override
  State<PatientShell> createState() => _PatientShellState();
}

class _PatientShellState extends State<PatientShell> {
  int _tabIndex = 0;
  final ValueNotifier<int> _ordersSubTabNotifier = ValueNotifier<int>(0);
  Timer? _notifPollTimer;

  @override
  void initState() {
    super.initState();
    _notifPollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final api = context.read<TiryakApiClient>();
      if (api.isAuthenticated) {
        context.read<PatientState>().loadPrivateData();
      }
    });
  }

  @override
  void dispose() {
    _notifPollTimer?.cancel();
    _ordersSubTabNotifier.dispose();
    super.dispose();
  }

  void _openAuth() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PatientAuthSheet(
        onSuccess: () => context.read<PatientState>().loadPrivateData(),
      ),
    );
  }

  void _openScanner() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VisionScannerSheet(
        onSelectMedicineName: (name) {
          context.read<PatientState>().refreshOffers(search: name);
          setState(() => _tabIndex = 1);
        },
      ),
    );
  }

  void _openSendRxToPharmacy() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SendRxToPharmacySheet(
        onRequireAuth: _openAuth,
        onSent: () => setState(() => _tabIndex = 2),
      ),
    );
  }

  void _openCart() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CartSheet(
        onRequireAuth: _openAuth,
        onOrderCompleted: () => setState(() => _tabIndex = 2),
      ),
    );
  }

  void _openPartnerRegister() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PartnerPharmacyRegisterSheet(),
    );
  }

  void _openConsultations({bool initialScrollToReplies = false}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ConsultationHubSheet(initialScrollToReplies: initialScrollToReplies),
    );
  }

  Future<void> _handleNotificationTap(Map<String, dynamic> notif) async {
    final state = context.read<PatientState>();
    final id = (notif['id'] ?? '').toString();
    if (id.isNotEmpty) {
      unawaited(state.markNotificationRead(id));
    }
    final type = (notif['type'] ?? '').toString();
    final title = (notif['title'] ?? 'إشعار جديد').toString();
    final body = (notif['body'] ?? '').toString();

    if (type == 'consultation') {
      _openConsultations(initialScrollToReplies: true);
      return;
    }

    if (type == 'inquiry' || type == 'sos') {
      setState(() => _tabIndex = 2);
      _ordersSubTabNotifier.value = 2;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(
                type == 'sos' ? Icons.campaign_rounded : Icons.fact_check_rounded,
                color: type == 'sos' ? TiryakColors.danger : TiryakColors.emerald,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
            ],
          ),
          content: Text(body.isEmpty ? 'تم الرد من الصيدلية، راجع التفاصيل في قائمة الاستفسارات والطوارئ.' : body,
              style: const TextStyle(height: 1.55)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('متابعة الرد هنا'),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                setState(() => _tabIndex = 1);
              },
              icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 17),
              label: const Text('تصفح الصيدليات للشراء'),
            ),
          ],
        ),
      );
      return;
    }

    if (type == 'order') {
      setState(() => _tabIndex = 2);
      _ordersSubTabNotifier.value = 0;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.local_shipping_outlined, color: TiryakColors.emerald),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
            ],
          ),
          content: Text(body, style: const TextStyle(height: 1.55)),
          actions: [
            ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
          ],
        ),
      );
      return;
    }

    if (type == 'rx') {
      setState(() => _tabIndex = 2);
      _ordersSubTabNotifier.value = 1;
      return;
    }

    if (type == 'wallet') {
      setState(() => _tabIndex = 3);
      return;
    }

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: Text(body),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ),
    );
  }

  void _openNotificationsCenter() {
    final api = context.read<TiryakApiClient>();
    if (!api.isAuthenticated) {
      _openAuth();
      return;
    }
    context.read<PatientState>().loadPrivateData();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Consumer<PatientState>(
        builder: (ctx, state, _) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final list = state.notifications;
          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.78,
            decoration: BoxDecoration(
              color: isDark ? TiryakColors.darkSurface : Colors.white,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.notifications_active_rounded, color: TiryakColors.emerald),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'الإشعارات والردود (${state.unreadNotificationCount} غير مقروء)',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5),
                      ),
                    ),
                    if (state.unreadNotificationCount > 0)
                      TextButton.icon(
                        onPressed: () => state.markAllNotificationsRead(),
                        icon: const Icon(Icons.done_all_rounded, size: 17),
                        label: const Text('تحديد الكل كمقروء', style: TextStyle(fontSize: 12)),
                      ),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(sheetCtx)),
                  ],
                ),
                const Divider(),
                Expanded(
                  child: list.isEmpty
                      ? const Center(
                          child: Text(
                            'لا توجد إشعارات أو ردود حتى الآن.\nسيصلك تنبيه هنا فور رد الطبيب أو الصيدلي.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: TiryakColors.lightMuted, height: 1.6),
                          ),
                        )
                      : ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final n = list[i];
                            final isRead = n['is_read'] == true;
                            final t = (n['type'] ?? '').toString();
                            final icon = t == 'consultation'
                                ? Icons.medical_services_rounded
                                : (t == 'inquiry' || t == 'sos'
                                    ? Icons.fact_check_rounded
                                    : (t == 'order' ? Icons.local_shipping_rounded : Icons.notifications_rounded));
                            final color = t == 'sos'
                                ? TiryakColors.danger
                                : (t == 'consultation' ? TiryakColors.cyan : TiryakColors.emerald);
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              color: isRead ? null : color.withValues(alpha: 0.08),
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: color.withValues(alpha: 0.14),
                                  child: Icon(icon, color: color, size: 20),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${n['title']}',
                                        style: TextStyle(
                                          fontWeight: isRead ? FontWeight.w600 : FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                    if (!isRead)
                                      const TiryakStatusBadge(label: 'جديد', color: TiryakColors.danger),
                                  ],
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 3),
                                    Text('${n['body']}', style: const TextStyle(fontSize: 12.5)),
                                    const SizedBox(height: 4),
                                    Text(
                                      'اضغط للانتقال مباشرة إلى الرد ➔',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  Navigator.pop(sheetCtx);
                                  _handleNotificationTap(n);
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openAvailabilityInquiry({String medicineName = '', String? pharmacyId}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AvailabilityInquirySheet(
        onRequireAuth: _openAuth,
        onSent: () => setState(() => _tabIndex = 2),
        initialMedicineName: medicineName,
        initialPharmacyId: pharmacyId,
      ),
    );
  }

  void _openAiAssistant() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AiAssistantSheet(),
    );
  }

  void _openGuide() {
    showDialog(context: context, builder: (_) => const AppGuideDialog());
  }

  Future<void> _openUrgentRequestDialog() async {
    final api = context.read<TiryakApiClient>();
    if (!api.isAuthenticated) {
      _openAuth();
      return;
    }
    final medCtrl = TextEditingController();
    final medFocus = FocusNode();
    Set<String> missing = {};
    String gov = 'صنعاء';
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.campaign_rounded, color: TiryakColors.danger),
              SizedBox(width: 8),
              Expanded(child: Text('طلب توفير دواء مفقود عاجل', style: TextStyle(fontSize: 16))),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('سيصل طلبك فوراً لجميع الصيدليات المعتمدة في المنصة للبحث عنه وتوفيره لك.'),
              const SizedBox(height: 10),
              TextField(
                focusNode: medFocus,
                controller: medCtrl,
                onChanged: (_) => setDlg(() => missing.remove('medName')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'اسم الدواء المطلوب *'),
                  hasError: missing.contains('medName'),
                  errorText: 'يرجى كتابة اسم الدواء المطلوب',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: gov,
                decoration: const InputDecoration(labelText: 'مدينتك الحالية'),
                items: PatientState.allCities
                    .where((c) => c != 'الكل')
                    .map((g) => DropdownMenuItem(value: g, child: Text(g)))
                    .toList(),
                onChanged: (v) => setDlg(() => gov = v ?? 'صنعاء'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(
                      id: 'medName',
                      label: 'اسم الدواء المطلوب',
                      isMissing: medCtrl.text.trim().isEmpty,
                      focusNode: medFocus,
                    ),
                  ],
                );
                if (!ok) return;
                final messenger = ScaffoldMessenger.of(context);
                await api.post('/sos', {'medicineName': medCtrl.text.trim(), 'governorate': gov, 'quantity': 1});
                if (!mounted) return;
                await context.read<PatientState>().loadPrivateData();
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                setState(() => _tabIndex = 2);
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('تم إرسال طلب البحث العاجل لجميع الصيدليات!'),
                    backgroundColor: TiryakColors.danger,
                  ),
                );
              },
              child: const Text('إرسال الطلب الآن'),
            ),
          ],
        ),
      ),
    );
    medCtrl.dispose();
    medFocus.dispose();
  }

  void _openServerConfigDialog() {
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
              if (!mounted) return;
              await context.read<PatientState>().loadAll();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('حفظ الاتصال'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final state = context.watch<PatientState>();
    final pages = [
      HomeTab(
        onNavigateTab: (i) => setState(() => _tabIndex = i),
        onOpenScanner: _openScanner,
        onOpenSosDialog: _openUrgentRequestDialog,
        onOpenAuthSheet: _openAuth,
        onOpenSendRxSheet: _openSendRxToPharmacy,
        onOpenCartSheet: _openCart,
        onOpenPartnerRegister: _openPartnerRegister,
        onOpenInquirySheet: () => _openAvailabilityInquiry(),
      ),
      DiscoverMapTab(
        onRequireAuth: _openAuth,
        onBackHome: () => setState(() => _tabIndex = 0),
        onOpenUrgentRequest: _openUrgentRequestDialog,
        onOpenAvailabilityInquiry: (medName, pharmId) => _openAvailabilityInquiry(medicineName: medName, pharmacyId: pharmId),
        onOrderCompleted: () {
          context.read<PatientState>().loadAll();
          setState(() => _tabIndex = 2);
        },
      ),
      OrdersRxTab(
        onRequireAuth: _openAuth,
        onBackHome: () => setState(() => _tabIndex = 0),
        onOpenAvailabilityInquiry: () => _openAvailabilityInquiry(),
        subTabNotifier: _ordersSubTabNotifier,
        onFindPharmacyForMedicine: (name) {
          context.read<PatientState>().refreshOffers(search: name);
          setState(() => _tabIndex = 1);
        },
      ),
      HealthProfileTab(
        onOpenAuthSheet: _openAuth,
        onBackHome: () => setState(() => _tabIndex = 0),
      ),
    ];

    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 12),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const TiryakLogo(height: 44),
                    const SizedBox(height: 8),
                    Text(
                      api.isAuthenticated ? 'مرحباً، ${api.currentUser?['name']}' : 'زائر — سجّل الدخول لحفظ طلباتك',
                      style: const TextStyle(fontSize: 13, color: TiryakColors.lightMuted),
                    ),
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.home_rounded, color: TiryakColors.emerald),
                title: const Text('الرئيسية — المتجر والعروض'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tabIndex = 0);
                },
              ),
              ListTile(
                leading: const Icon(Icons.search_rounded, color: TiryakColors.emerald),
                title: const Text('بحث عن دواء أو بدائل'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tabIndex = 1);
                },
              ),
              ListTile(
                leading: const Icon(Icons.shopping_cart_outlined, color: Colors.teal),
                title: Text('سلة المشتريات (${state.cartCount})'),
                onTap: () {
                  Navigator.pop(context);
                  _openCart();
                },
              ),
              ListTile(
                leading: const Icon(Icons.receipt_long_rounded, color: Colors.teal),
                title: const Text('إرسال روشتة لصيدلية محددة'),
                onTap: () {
                  Navigator.pop(context);
                  _openSendRxToPharmacy();
                },
              ),
              ListTile(
                leading: const Icon(Icons.medical_services_outlined, color: TiryakColors.cyan),
                title: const Text('الاستشارات الطبية (أطباء فقط)'),
                onTap: () {
                  Navigator.pop(context);
                  _openConsultations();
                },
              ),
              ListTile(
                leading: const Icon(Icons.fact_check_outlined, color: Colors.deepPurple),
                title: const Text('تأكد من توفر دواء (بدون شراء)'),
                onTap: () {
                  Navigator.pop(context);
                  _openAvailabilityInquiry();
                },
              ),
              ListTile(
                leading: const Icon(Icons.campaign_rounded, color: TiryakColors.danger),
                title: const Text('طلب توفير دواء مفقود عاجل'),
                onTap: () {
                  Navigator.pop(context);
                  _openUrgentRequestDialog();
                },
              ),
              ListTile(
                leading: const Icon(Icons.qr_code_2_rounded, color: Colors.indigo),
                title: const Text('طلباتي والوصفات وتذاكر QR'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tabIndex = 2);
                },
              ),
              ListTile(
                leading: const Icon(Icons.alarm_on_rounded, color: TiryakColors.gold),
                title: const Text('رعايتي، ملفي الصحي ومنبه الجرعات'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _tabIndex = 3);
                },
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.store_mall_directory_rounded, color: TiryakColors.emerald),
                title: const Text('سجّل صيدليتك كشريك في ترياق'),
                onTap: () {
                  Navigator.pop(context);
                  _openPartnerRegister();
                },
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_rounded, color: TiryakColors.emerald),
                title: const Text('مساعد ترياق الدوائي'),
                onTap: () {
                  Navigator.pop(context);
                  _openAiAssistant();
                },
              ),
              ListTile(
                leading: const Icon(Icons.help_outline_rounded),
                title: const Text('دليل استخدام التطبيق (شرح كل قسم)'),
                onTap: () {
                  Navigator.pop(context);
                  _openGuide();
                },
              ),
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('إعداد اتصال الخادم'),
                onTap: () {
                  Navigator.pop(context);
                  _openServerConfigDialog();
                },
              ),
              if (!api.isAuthenticated)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _openAuth();
                    },
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('تسجيل الدخول / حساب جديد'),
                  ),
                ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        title: const TiryakLogo(height: 34),
        actions: [
          if (_tabIndex != 0)
            IconButton(
              tooltip: 'الرئيسية',
              icon: const Icon(Icons.home_outlined),
              onPressed: () => setState(() => _tabIndex = 0),
            ),
          IconButton(
            tooltip: 'الإشعارات والردود',
            icon: Badge(
              isLabelVisible: state.unreadNotificationCount > 0,
              label: Text('${state.unreadNotificationCount}'),
              child: Icon(
                state.unreadNotificationCount > 0
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_outlined,
                color: state.unreadNotificationCount > 0 ? TiryakColors.danger : null,
              ),
            ),
            onPressed: _openNotificationsCenter,
          ),
          IconButton(
            tooltip: 'سلة المشتريات',
            icon: Badge(
              isLabelVisible: state.cartCount > 0,
              label: Text('${state.cartCount}'),
              child: const Icon(Icons.shopping_cart_outlined),
            ),
            onPressed: _openCart,
          ),
          IconButton(
            tooltip: 'دليل استخدام التطبيق',
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: _openGuide,
          ),
          IconButton(
            tooltip: 'تبديل المظهر',
            icon: Icon(widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: widget.onToggleTheme,
          ),
        ],
      ),
      body: Column(
        children: [
          if (api.isAuthenticated && state.unreadNotificationCount > 0)
            Material(
              color: TiryakColors.danger.withValues(alpha: 0.12),
              child: InkWell(
                onTap: () => _handleNotificationTap(state.unreadNotifications.first),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: TiryakColors.danger.withValues(alpha: 0.35)),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active_rounded, color: TiryakColors.danger, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'لديك ${state.unreadNotificationCount} إشعار جديد لم تشاهده • ${state.unreadNotifications.first['title']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: TiryakColors.danger,
                              ),
                            ),
                            Text(
                              '${state.unreadNotifications.first['body']} — اضغط هنا للانتقال للرد',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: _openNotificationsCenter,
                        child: Text('الكل (${state.unreadNotificationCount})', style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(child: IndexedStack(index: _tabIndex, children: pages)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAiAssistant,
        backgroundColor: TiryakColors.emerald,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.smart_toy_rounded),
        label: const Text('مساعد ترياق'),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map_rounded), label: 'الأدوية والخريطة'),
          NavigationDestination(icon: Icon(Icons.qr_code_2_outlined), selectedIcon: Icon(Icons.qr_code_2_rounded), label: 'طلباتي والوصفات'),
          NavigationDestination(icon: Icon(Icons.favorite_outline), selectedIcon: Icon(Icons.favorite_rounded), label: 'ملفي الصحي'),
        ],
      ),
    );
  }
}
