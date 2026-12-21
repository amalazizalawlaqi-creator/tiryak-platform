import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';

class AdminWorkspace extends StatefulWidget {
  const AdminWorkspace({super.key});

  @override
  State<AdminWorkspace> createState() => _AdminWorkspaceState();
}

class _AdminWorkspaceState extends State<AdminWorkspace> {
  int _tab = 0;
  bool _loading = true;

  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _pharmacies = [];
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _auditLogs = [];
  Map<String, dynamic>? _chainVerification;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final api = context.read<TiryakApiClient>();
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        api.get('/admin/overview'),
        api.get('/pharmacies'),
        api.get('/orders'),
        api.get('/admin/audit-logs'),
      ]);
      setState(() {
        _overview = Map<String, dynamic>.from(results[0]);
        _pharmacies = List<Map<String, dynamic>>.from(results[1]);
        _orders = List<Map<String, dynamic>>.from(results[2]);
        _auditLogs = List<Map<String, dynamic>>.from(results[3]);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verifyChain() async {
    final res = await context.read<TiryakApiClient>().get('/admin/audit-verify');
    setState(() => _chainVerification = Map<String, dynamic>.from(res));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    final stats = _overview?['stats'] as Map<String, dynamic>? ?? {};
    final pendingDocs = (_overview?['pendingDoctors'] as List?) ?? [];
    final pendingPharms = (_overview?['pendingPharmacies'] as List?) ?? [];
    final pendingTopups = (_overview?['pendingTopups'] as List?) ?? [];
    final pendingConsPay = (_overview?['pendingConsultationPayments'] as List?) ?? [];
    final commSummary = _overview?['commissionSummary'] as Map<String, dynamic>? ?? {};
    final stockPredictions = (_overview?['stockoutPredictions'] as List?) ?? [];
    final govDemand = (_overview?['anonymizedGovernorateDemand'] as List?) ?? [];

    final views = [
      // Tab 1: Governance, Privacy Isolation & Stockout Early-Warning
      RefreshIndicator(
        onRefresh: _loadAll,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: TiryakColors.emerald.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: TiryakColors.emerald),
              ),
              child: const Row(
                children: [
                  Icon(Icons.privacy_tip_outlined, color: TiryakColors.emerald),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'حماية خصوصية الصيدليات: تتابع الإدارة توفر الأدوية وسلامة الثلاجات فقط، ولا يمكن لأي مسؤول الاطلاع على مبيعات أو أرباح الصيدليات.',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              childAspectRatio: MediaQuery.sizeOf(context).width > 600 ? 2.0 : 1.45,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              children: [
                _StatTile('الصيدليات المعتمدة', '${stats['verified_pharmacies'] ?? 0}', TiryakColors.emerald),
                _StatTile('الأطباء المعتمدون', '${stats['verified_doctors'] ?? 0}', TiryakColors.cyan),
                _StatTile('عمولات المنصة (15%)', '${(commSummary['total_commission_yer'] as num?)?.round() ?? 0} ر.ي', TiryakColors.emerald),
                _StatTile('نداءات طوارئ SOS', '${stats['active_sos_count'] ?? 0}', TiryakColors.danger),
              ],
            ),
            const SizedBox(height: 16),
            const Text('التنبؤ المبكر بنفاد المخزون على مستوى الجمهورية',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            ...stockPredictions.map((m) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.trending_down_rounded, color: TiryakColors.warning),
                    title: Text('${m['name_ar']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    trailing: TiryakStatusBadge(
                      label: 'المتبقي: ${m['total_republic_stock']}',
                      color: (m['total_republic_stock'] ?? 0) <= 3 ? TiryakColors.danger : TiryakColors.warning,
                    ),
                  ),
                )),
            if (govDemand.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('حجم الطلب المجمّع حسب المحافظة (مجهول المصدر)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ...govDemand.map((g) => ListTile(
                    dense: true,
                    leading: const Icon(Icons.bar_chart_rounded, color: TiryakColors.cyan),
                    title: Text('${g['governorate']}'),
                    trailing: Text('${g['request_volume']} طلبات', style: const TextStyle(fontWeight: FontWeight.bold)),
                  )),
            ],
          ],
        ),
      ),

      // Tab 2: Pending Onboarding Verifications + Financial Receipts Verification
      ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (pendingTopups.isNotEmpty) ...[
            const Text('طلبات شحن المحافظ (مراجعة سندات الإيداع)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...pendingTopups.map((t) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${t['user_name']} • مبلغ الشحن: ${t['amount_yer']} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                          'الطريقة: ${TiryakConstants.paymentMethodLabel((t['payment_method'] ?? '').toString())} • مرجع: ${t['payment_reference'] ?? '--'}',
                          style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _docPreviewButton(context, 'سند الشحن', (t['receipt_image_url'] ?? '').toString()),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.success),
                              onPressed: () async {
                                await context.read<TiryakApiClient>().patch('/admin/wallet-topups/${t['id']}/verify', {'approved': true});
                                await _loadAll();
                              },
                              icon: const Icon(Icons.check_circle_outline, size: 17),
                              label: const Text('اعتماد وإضافة الرصيد'),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                              onPressed: () async {
                                await context.read<TiryakApiClient>().patch('/admin/wallet-topups/${t['id']}/verify', {
                                  'approved': false,
                                  'rejectionReason': 'لم يطابق الكشف البنكي',
                                });
                                await _loadAll();
                              },
                              child: const Text('رفض'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )),
            const Divider(height: 22),
          ],
          if (pendingConsPay.isNotEmpty) ...[
            const Text('سندات دفع الاستشارات (قبل تحويلها للطبيب)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...pendingConsPay.map((cp) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${cp['patient_name']} -> ${cp['doctor_name'] ?? ''} (${cp['fee_yer']} ر.ي)',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text('الاستشارة: ${cp['subject']} • مرجع: ${cp['payment_reference'] ?? '--'}',
                            style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _docPreviewButton(context, 'سند الاستشارة', (cp['payment_receipt_image_url'] ?? '').toString()),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.success),
                              onPressed: () async {
                                await context.read<TiryakApiClient>().patch('/admin/consultations/${cp['id']}/verify-payment', {'approved': true});
                                await _loadAll();
                              },
                              icon: const Icon(Icons.verified_outlined, size: 17),
                              label: const Text('تأكيد السند وتحويل للطبيب'),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                              onPressed: () async {
                                await context.read<TiryakApiClient>().patch('/admin/consultations/${cp['id']}/verify-payment', {
                                  'approved': false,
                                  'rejectionReason': 'سند الدفع غير مطابق',
                                });
                                await _loadAll();
                              },
                              child: const Text('رفض'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )),
            const Divider(height: 22),
          ],
          const Text('طلبات اعتماد الصيدليات والأطباء الجدد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          if (pendingPharms.isEmpty && pendingDocs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: Text('لا توجد طلبات اعتماد معلقة حالياً؛ كل المسجلين معتمدون.')),
              ),
            ),
          ...pendingPharms.map((ph) {
                final licImg = (ph['license_image_url'] ?? '').toString();
                final pracImg = (ph['practice_license_image_url'] ?? '').toString();
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.local_pharmacy_outlined, color: TiryakColors.emerald),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${ph['name']} (${ph['governorate']})',
                                      style: const TextStyle(fontWeight: FontWeight.bold)),
                                  Text(
                                    'الصيدلي: ${ph['pharmacist_name'] ?? '--'} • ترخيص: ${ph['license_no']}',
                                    style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _docPreviewButton(context, 'رخصة الصيدلية', licImg),
                            _docPreviewButton(context, 'مزاولة المهنة', pracImg),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            ElevatedButton.icon(
                              onPressed: () async {
                                await context.read<TiryakApiClient>().patch('/admin/pharmacies/${ph['id']}/verify', {'verified': true});
                                await _loadAll();
                              },
                              icon: const Icon(Icons.verified_rounded, size: 17),
                              label: const Text('اعتماد وتفعيل الصيدلية'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ...pendingDocs.map((d) {
                final licImg = (d['license_image_url'] ?? '').toString();
                final pracImg = (d['practice_license_image_url'] ?? '').toString();
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.medical_services_outlined, color: TiryakColors.cyan),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${d['name']} (${d['specialization']})',
                                      style: const TextStyle(fontWeight: FontWeight.bold)),
                                  Text('ترخيص: ${d['license_number']} • ${d['governorate']}',
                                      style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _docPreviewButton(context, 'مزاولة المهنة', pracImg),
                            if (licImg.startsWith('data:image')) _docPreviewButton(context, 'الشهادة / الترخيص', licImg),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ElevatedButton.icon(
                            onPressed: () async {
                              await context.read<TiryakApiClient>().patch('/admin/doctors/${d['id']}/verify', {'verified': true});
                              await _loadAll();
                            },
                            icon: const Icon(Icons.verified_rounded, size: 17),
                            label: const Text('اعتماد وتفعيل الطبيب'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          const Divider(height: 28),
          const Text('رقابة الطلبات (مع إخفاء المبالغ المالية الخاصة بالصيدليات)',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ..._orders.take(10).map((o) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  title: Text('${o['order_number']} • ${o['pharmacy_name']}'),
                  subtitle: Text('${o['governorate']} • حالة التوصيل: ${o['status']}'),
                  trailing: const TiryakStatusBadge(label: 'مبلغ محجوب للخصوصية', color: TiryakColors.cyan),
                ),
              )),
        ],
      ),

      // Tab 3: Live Republic Map of Cold-Chain Status
      FlutterMap(
        options: const MapOptions(
          initialCenter: LatLng(14.6, 44.8),
          initialZoom: 6.4,
          interactionOptions: InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
        ),
        children: [
          TileLayer(
            urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
            userAgentPackageName: 'com.tiryak.portal',
          ),
          MarkerLayer(
            markers: _pharmacies.map((p) {
              final comp = (p['compromised_batches'] ?? 0) > 0;
              return Marker(
                point: LatLng((p['latitude'] as num).toDouble(), (p['longitude'] as num).toDouble()),
                width: 44,
                height: 44,
                child: Tooltip(
                  message: '${p['name']} (${p['latest_temp_c'] ?? 4.5}°م)',
                  child: Icon(Icons.location_pin, size: 40, color: comp ? TiryakColors.danger : TiryakColors.emerald),
                ),
              );
            }).toList(),
          ),
        ],
      ),

      // Tab 4: Tamper-Evident Hash-Chained Audit Logs
      ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ElevatedButton.icon(
            onPressed: _verifyChain,
            icon: const Icon(Icons.verified_user_rounded),
            label: const Text('التحقق من سلامة سجل العمليات ومنع التلاعب'),
          ),
          if (_chainVerification != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (_chainVerification!['chainValid'] == true ? TiryakColors.success : TiryakColors.danger)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _chainVerification!['chainValid'] == true
                    ? 'السلسلة سليمة 100% — تم فحص ${_chainVerification!['totalEntries']} سجلاً دون أي تلاعب.'
                    : 'تم اكتشاف تلاعب في السجل رقم ${_chainVerification!['brokenAtSeq']}!',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
          const SizedBox(height: 14),
          ..._auditLogs.map((a) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.fingerprint_rounded, color: TiryakColors.emerald),
                  title: Text('${a['action']} • ${a['resource']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  subtitle: Text(
                    'المنفذ: ${a['actor_name'] ?? 'النظام'}\nHash: ${a['entry_hash'].toString().substring(0, 22)}...',
                  ),
                  isThreeLine: true,
                ),
              )),
        ],
      ),
    ];

    return Scaffold(
      body: views[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.analytics_outlined), label: 'الرقابة والتنبؤ'),
          NavigationDestination(icon: Icon(Icons.verified_outlined), label: 'الاعتمادات'),
          NavigationDestination(icon: Icon(Icons.map_outlined), label: 'خريطة التبريد'),
          NavigationDestination(icon: Icon(Icons.security_rounded), label: 'التدقيق المشفر'),
        ],
      ),
    );
  }

  Widget _docPreviewButton(BuildContext context, String title, String dataUrl) {
    final hasImg = dataUrl.startsWith('data:image');
    if (!hasImg) {
      return TiryakStatusBadge(label: '$title: غير مرفقة', color: TiryakColors.warning);
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.image_outlined, size: 16),
      label: Text('معاينة $title'),
      onPressed: () => showDialog(
        context: context,
        builder: (_) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              InteractiveViewer(
                child: Image.memory(
                  base64Decode(dataUrl.split(',').last),
                  height: 360,
                  fit: BoxFit.contain,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String title;
  final String value;
  final Color color;
  const _StatTile(this.title, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }
}
