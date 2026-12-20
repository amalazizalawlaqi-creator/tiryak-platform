import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import 'screens/portal_login_screen.dart';
import 'screens/doctor_workspace.dart';
import 'screens/admin_workspace.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = TiryakApiClient();
  await api.init();

  runApp(
    ChangeNotifierProvider.value(
      value: api,
      child: const TiryakPortalApp(),
    ),
  );
}

class TiryakPortalApp extends StatefulWidget {
  const TiryakPortalApp({super.key});

  @override
  State<TiryakPortalApp> createState() => _TiryakPortalAppState();
}

class _TiryakPortalAppState extends State<TiryakPortalApp> {
  ThemeMode _themeMode = ThemeMode.light;

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final isDark = _themeMode == ThemeMode.dark;

    return MaterialApp(
      title: 'بوابة ترياق | Tiryak Portal',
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
          ? const PortalLoginScreen()
          : _RolePortalShell(
              isDark: isDark,
              onToggleTheme: () => setState(() {
                _themeMode = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
              }),
            ),
    );
  }
}

class _RolePortalShell extends StatelessWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;

  const _RolePortalShell({required this.isDark, required this.onToggleTheme});

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final role = api.role;
    final user = api.currentUser ?? {};

    final Widget body;
    final String roleLabel;
    if (role == 'DOCTOR') {
      body = const DoctorWorkspace();
      roleLabel = 'بوابة الطبيب';
    } else {
      body = const AdminWorkspace();
      roleLabel = 'بوابة الرقابة والإدارة';
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const TiryakLogo(height: 30),
            const SizedBox(width: 8),
            Flexible(child: TiryakStatusBadge(label: roleLabel, color: TiryakColors.emerald)),
          ],
        ),
        actions: [
          if (api.liveAlerts.isNotEmpty)
            IconButton(
              tooltip: 'تنبيهات لحظية',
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
            tooltip: 'دليل البوابة',
            icon: const Icon(Icons.help_outline_rounded),
            onPressed: () => showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('دليل بوابة الطاقم الطبي والصيدلية'),
                content: const Text(
                  '• الصيدلي: إدارة الكاشير والمبيعات (POS)، إضافة/تعديل/حذف الأدوية، الدفتر المحاسبي والأرباح، استلام الطلبات والروشتات، ومراقبة ثلاجة التبريد.\n\n'
                  '• الطبيب: متابعة الاستشارات المحجوزة وإصدار وصفات طبية برمز QR.\n\n'
                  '• الإدارة: اعتماد الصيدليات والأطباء ومراقبة التوفر وسلامة السجلات مع احترام كامل لخصوصية مبيعات الصيدليات.',
                ),
                actions: [
                  ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('فهمت')),
                ],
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
      body: body,
    );
  }
}
