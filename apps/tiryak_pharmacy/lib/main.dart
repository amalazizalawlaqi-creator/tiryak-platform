import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'screens/pharmacy_login_screen.dart';
import 'screens/pharmacist_workspace.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = TiryakApiClient();
  await api.init();

  runApp(
    ChangeNotifierProvider.value(
      value: api,
      child: const TiryakPharmacyApp(),
    ),
  );
}

class TiryakPharmacyApp extends StatefulWidget {
  const TiryakPharmacyApp({super.key});

  @override
  State<TiryakPharmacyApp> createState() => _TiryakPharmacyAppState();
}

class _TiryakPharmacyAppState extends State<TiryakPharmacyApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final isDark = _themeMode == ThemeMode.dark;

    return MaterialApp(
      title: 'ترياق للصيدليات | Tiryak Pharmacy',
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
      home: !api.isAuthenticated
          ? const PharmacyLoginScreen()
          : (api.currentUser?['isVerified'] == false
              ? const _PendingApprovalScreen()
              : _PharmacyShell(
                  isDark: isDark,
                  onToggleTheme: () => setState(() {
                    _themeMode = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
                  }),
                )),
    );
  }
}

class _PharmacyShell extends StatelessWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const _PharmacyShell({required this.isDark, required this.onToggleTheme});

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final user = api.currentUser ?? {};

    final isNarrow = MediaQuery.sizeOf(context).width < 520;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: isNarrow ? 8 : 16,
        title: Row(
          children: [
            TiryakLogo(height: isNarrow ? 26 : 30, iconOnly: isNarrow),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${user['pharmacyName'] ?? 'نظام الصيدلية'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: isNarrow ? 13.5 : 15, fontWeight: FontWeight.bold, color: TiryakColors.emerald),
              ),
            ),
          ],
        ),
        actions: [
          if (api.liveAlerts.isNotEmpty)
            IconButton(
              tooltip: 'التنبيهات الفورية',
              icon: Badge(
                label: Text('${api.liveAlerts.length}'),
                child: const Icon(Icons.notifications_active_rounded, color: TiryakColors.danger),
              ),
              onPressed: () => showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('التنبيهات الفورية'),
                  content: SizedBox(
                    width: 340,
                    child: ListView(
                      shrinkWrap: true,
                      children: api.liveAlerts
                          .map((a) => ListTile(
                                dense: true,
                                title: Text('${a['title']}'),
                                subtitle: Text('${a['data']}'),
                              ))
                          .toList(),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {
                        api.clearAlerts();
                        Navigator.pop(context);
                      },
                      child: const Text('مسح الكل'),
                    ),
                  ],
                ),
              ),
            ),
          IconButton(
            tooltip: 'دليل نظام الصيدلية',
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: () => showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('دليل نظام الصيدلية (ترياق)'),
                content: const Text(
                  '• الكاشير (POS): إصدار فواتير البيع وخصم المخزون تلقائياً، وصرف وصفات QR.\n'
                  '• المخزون والأدوية: إضافة وتعديل وحذف الأدوية وتحديد سعر التكلفة والبيع وتاريخ الصلاحية.\n'
                  '• الحسابات والطلبات: متابعة المبيعات والأرباح والمصاريف، وتأكيد طلبات المرضى والروشتات المصورة.\n'
                  '• الثلاجة والتبريد: مراقبة درجة حرارة الثلاجة وسلامة الأدوية المبردة.',
                ),
                actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('فهمت'))],
              ),
            ),
          ),
          IconButton(
            tooltip: 'المظهر',
            icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: onToggleTheme,
          ),
          if (MediaQuery.sizeOf(context).width > 520)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                child: Text('${user['name'] ?? ''}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ),
          IconButton(
            tooltip: 'تسجيل الخروج',
            icon: const Icon(Icons.logout_rounded, color: TiryakColors.danger),
            onPressed: api.logout,
          ),
        ],
      ),
      body: const PharmacistWorkspace(),
    );
  }
}

class _PendingApprovalScreen extends StatefulWidget {
  const _PendingApprovalScreen();

  @override
  State<_PendingApprovalScreen> createState() => _PendingApprovalScreenState();
}

class _PendingApprovalScreenState extends State<_PendingApprovalScreen> {
  bool _checking = false;

  Future<void> _recheckStatus() async {
    final api = context.read<TiryakApiClient>();
    setState(() => _checking = true);
    try {
      final res = await api.get('/auth/me');
      if (res is Map && res['user'] is Map && api.token != null) {
        await api.saveSession(api.token!, Map<String, dynamic>.from(res['user']));
      }
      if (mounted && api.currentUser?['isVerified'] == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الطلب ما زال قيد مراجعة الإدارة للتحقق من الرخصة ومزاولة المهنة.')),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final user = api.currentUser ?? {};
    return Scaffold(
      appBar: AppBar(
        title: const TiryakLogo(height: 30),
        actions: [
          IconButton(
            tooltip: 'تسجيل الخروج',
            icon: const Icon(Icons.logout_rounded, color: TiryakColors.danger),
            onPressed: api.logout,
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircleAvatar(
                    radius: 34,
                    backgroundColor: Color(0x22F59E0B),
                    child: Icon(Icons.verified_user_outlined, size: 36, color: TiryakColors.warning),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'حساب "${user['pharmacyName'] ?? user['name'] ?? 'الصيدلية'}" بانتظار اعتماد الإدارة',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'تم استلام صورة رخصة الصيدلية وصورة شهادة مزاولة المهنة بنجاح.\nسيقوم مسؤول المنصة بالتحقق من الوثائق والموافقة على تفعيل حسابك للعمل على النظام.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: TiryakColors.lightMuted, height: 1.5),
                  ),
                  const SizedBox(height: 18),
                  ElevatedButton.icon(
                    onPressed: _checking ? null : _recheckStatus,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(_checking ? 'جاري التحقق...' : 'تحديث حالة الموافقة الآن'),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: api.logout,
                    icon: const Icon(Icons.logout_rounded, color: TiryakColors.danger),
                    label: const Text('تسجيل الخروج', style: TextStyle(color: TiryakColors.danger)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
