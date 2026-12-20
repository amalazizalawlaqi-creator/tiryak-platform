import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';
import 'pos_tab.dart';
import 'inventory_tab.dart';
import 'orders_sos_tab.dart';
import 'accounting_tab.dart';
import 'cold_chain_tab.dart';

class PharmacistWorkspace extends StatelessWidget {
  const PharmacistWorkspace({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<TiryakApiClient>();
    return ChangeNotifierProvider(
      create: (_) => PharmacyState(api)..loadAll(),
      child: const _PharmacyDashboardShell(),
    );
  }
}

class _PharmacyDashboardShell extends StatefulWidget {
  const _PharmacyDashboardShell();

  @override
  State<_PharmacyDashboardShell> createState() => _PharmacyDashboardShellState();
}

class _PharmacyDashboardShellState extends State<_PharmacyDashboardShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();
    final api = context.watch<TiryakApiClient>();
    final isWide = MediaQuery.sizeOf(context).width >= 880;
    final isVerified = api.currentUser?['isVerified'] != false;

    if (state.loading && state.inventory.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    const tabs = [
      PosTab(),
      InventoryTab(),
      OrdersSosTab(),
      AccountingTab(),
      ColdChainTab(),
    ];

    final content = Column(
      children: [
        if (!isVerified)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: TiryakColors.warning.withValues(alpha: 0.16),
            child: const Row(
              children: [
                Icon(Icons.hourglass_top_rounded, color: TiryakColors.warning, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'حساب صيدليتك قيد مراجعة الإدارة للاعتماد؛ بعض خدمات الصرف العام ستُفعّل فور الموافقة.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        if (state.offlineMode)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: TiryakColors.danger.withValues(alpha: 0.12),
            child: Row(
              children: [
                const Icon(Icons.cloud_off_rounded, color: TiryakColors.danger, size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'وضع عدم الاتصال: يمكنك متابعة الكاشير وصرف وصفات QR الموقعة وستتم المزامنة فور عودة الشبكة.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(onPressed: state.loadAll, child: const Text('إعادة الاتصال')),
              ],
            ),
          ),
        Expanded(child: IndexedStack(index: _tab, children: tabs)),
      ],
    );

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _tab,
              extended: MediaQuery.sizeOf(context).width >= 1120,
              onDestinationSelected: (i) => setState(() => _tab = i),
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: IconButton.filledTonal(
                  tooltip: 'تحديث البيانات',
                  onPressed: state.loadAll,
                  icon: state.loading
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh_rounded),
                ),
              ),
              destinations: [
                const NavigationRailDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale_rounded),
                  label: Text('الكاشير (POS)'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.inventory_2_outlined),
                  selectedIcon: Icon(Icons.inventory_2_rounded),
                  label: Text('المخزون والـ FEFO'),
                ),
                NavigationRailDestination(
                  icon: Badge(
                    isLabelVisible: state.alertsCount > 0,
                    label: Text('${state.alertsCount}'),
                    child: const Icon(Icons.receipt_long_outlined),
                  ),
                  selectedIcon: const Icon(Icons.receipt_long_rounded),
                  label: const Text('الطلبات والروشتات'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.account_balance_wallet_outlined),
                  selectedIcon: Icon(Icons.account_balance_wallet_rounded),
                  label: Text('المالية والمحاسبة'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.ac_unit_outlined),
                  selectedIcon: Icon(Icons.ac_unit_rounded),
                  label: Text('التبريد والشحنات'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: content),
          ],
        ),
      );
    }

    return Scaffold(
      body: content,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.point_of_sale_rounded), label: 'الكاشير'),
          const NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'المخزون'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: state.alertsCount > 0,
              label: Text('${state.alertsCount}'),
              child: const Icon(Icons.receipt_long_outlined),
            ),
            label: 'الطلبات',
          ),
          const NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'المحاسبة'),
          const NavigationDestination(icon: Icon(Icons.ac_unit_rounded), label: 'التبريد'),
        ],
      ),
    );
  }
}
