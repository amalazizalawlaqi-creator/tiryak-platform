import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

class OrdersRxTab extends StatefulWidget {
  final VoidCallback onRequireAuth;
  final VoidCallback onBackHome;
  final void Function(String medicineName) onFindPharmacyForMedicine;
  final VoidCallback onOpenAvailabilityInquiry;
  final ValueNotifier<int>? subTabNotifier;

  const OrdersRxTab({
    super.key,
    required this.onRequireAuth,
    required this.onBackHome,
    required this.onFindPharmacyForMedicine,
    required this.onOpenAvailabilityInquiry,
    this.subTabNotifier,
  });

  @override
  State<OrdersRxTab> createState() => _OrdersRxTabState();
}

class _OrdersRxTabState extends State<OrdersRxTab> with SingleTickerProviderStateMixin {
  final _batchCtrl = TextEditingController(text: 'QR-BAT-SPZ-A1');
  late final TabController _tabCtrl;
  Map<String, dynamic>? _batchResult;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    final initIdx = (widget.subTabNotifier?.value ?? 0).clamp(0, 2);
    _tabCtrl = TabController(length: 3, vsync: this, initialIndex: initIdx);
    widget.subTabNotifier?.addListener(_onExternalSubTab);
  }

  void _onExternalSubTab() {
    final target = (widget.subTabNotifier?.value ?? 0).clamp(0, 2);
    if (_tabCtrl.index != target) {
      _tabCtrl.animateTo(target);
    }
  }

  @override
  void dispose() {
    widget.subTabNotifier?.removeListener(_onExternalSubTab);
    _tabCtrl.dispose();
    _batchCtrl.dispose();
    super.dispose();
  }

  Future<void> _verifyBatch() async {
    final code = _batchCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => _verifying = true);
    try {
      final res = await context.read<TiryakApiClient>().get('/batches/verify/${Uri.encodeComponent(code)}');
      setState(() => _batchResult = Map<String, dynamic>.from(res));
    } catch (e) {
      setState(() => _batchResult = {'valid': false, 'messageAr': e.toString()});
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  String _statusLabelAr(String s) {
    switch (s) {
      case 'PENDING':
        return 'بانتظار التأكيد';
      case 'CONFIRMED':
        return 'مؤكد';
      case 'PROCESSING':
        return 'قيد التجهيز';
      case 'SHIPPED':
        return 'في الطريق';
      case 'DELIVERED':
        return 'تم التسليم';
      case 'CANCELLED':
        return 'ملغى';
      default:
        return s;
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<TiryakApiClient>();
    final state = context.watch<PatientState>();

    final repliedInquiriesCount = state.inquiries.where((i) => i['status'] != 'PENDING').length +
        state.sosRequests.where((s) => s['status'] == 'CLAIMED').length;

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'رجوع للرئيسية',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: widget.onBackHome,
            ),
            Expanded(
              child: TabBar(
                controller: _tabCtrl,
                isScrollable: false,
                tabs: [
                  const Tab(text: 'طلباتي (QR)'),
                  const Tab(text: 'وصفات الطبيب'),
                  Tab(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Flexible(child: Text('الاستفسارات والطوارئ', overflow: TextOverflow.ellipsis)),
                        if (repliedInquiriesCount > 0) ...[
                          const SizedBox(width: 4),
                          Badge(label: Text('$repliedInquiriesCount')),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
                // 1. Patient Orders with Pickup QR Ticket
                !api.isAuthenticated
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: ElevatedButton(
                            onPressed: widget.onRequireAuth,
                            child: const Text('سجّل الدخول لمتابعة طلباتك وتذاكر الاستلام'),
                          ),
                        ),
                      )
                    : ListView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                            children: [
                              if (state.orders.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 20),
                                  child: Center(child: Text('لا توجد طلبات شراء مسجلة حتى الآن')),
                                )
                              else
                                ...state.orders.map((o) {
                                  final items = (o['items'] as List?) ?? [];
                                  final status = (o['status'] ?? 'PENDING').toString();
                                  final payRef = (o['payment_reference'] ?? '').toString();
                                  final fulfillMsg = (o['fulfillment_message'] ?? '').toString();
                                  final pickupQr = jsonEncode({
                                    'type': 'TIRYAK_ORDER_PICKUP',
                                    'orderNumber': o['order_number'],
                                    'pharmacy': o['pharmacy_name'],
                                    'token': o['pickup_qr_token'] ?? o['order_number'],
                                  });
                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              const Icon(Icons.local_pharmacy_outlined, color: TiryakColors.emerald),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text('${o['order_number']} • ${o['pharmacy_name']}',
                                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                              ),
                                              TiryakStatusBadge(
                                                label: _statusLabelAr(status),
                                                color: status == 'DELIVERED' ? TiryakColors.success : TiryakColors.cyan,
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(items.map((x) => '${x['nameAr']} (${x['quantity']})').join('، '),
                                              style: const TextStyle(fontWeight: FontWeight.w600)),
                                          Text(
                                            'الإجمالي: ${o['total_amount']} ر.ي • ${o['governorate']} • ${o['service_type'] == 'PICKUP' ? 'بدون توصيل (استلام من الصيدلية)' : 'مع التوصيل للمنزل'}',
                                            style: const TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              TiryakStatusBadge(
                                                label: TiryakConstants.paymentMethodLabel((o['payment_method'] ?? '').toString()),
                                                color: TiryakColors.emerald,
                                              ),
                                              TiryakStatusBadge(
                                                label: o['payment_status'] == 'PAID'
                                                    ? 'تم التحقق وتأكيد الدفع'
                                                    : (o['payment_status'] == 'PENDING_VERIFICATION' ? 'بانتظار تحقق الصيدلي' : 'كاش عند الاستلام'),
                                                color: o['payment_status'] == 'PAID' ? TiryakColors.success : TiryakColors.warning,
                                              ),
                                            ],
                                          ),
                                          if (payRef.isNotEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 6),
                                              child: Text('مرجع الدفع / الحوالة: $payRef',
                                                  style: const TextStyle(fontSize: 12, color: TiryakColors.cyan, fontWeight: FontWeight.w600)),
                                            ),
                                          if ((o['payment_receipt_image_url'] ?? '').toString().startsWith('data:image'))
                                            const Padding(
                                              padding: EdgeInsets.only(top: 4),
                                              child: TiryakStatusBadge(
                                                label: 'تم إرفاق صورة سند الإيداع / الحوالة',
                                                color: TiryakColors.success,
                                                icon: Icons.receipt_long_rounded,
                                              ),
                                            ),
                                          if (fulfillMsg.isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Container(
                                              width: double.infinity,
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: TiryakColors.success.withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: TiryakColors.success.withValues(alpha: 0.45)),
                                              ),
                                              child: Text(
                                                fulfillMsg,
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: TiryakColors.success),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 10),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: OutlinedButton.icon(
                                              onPressed: () => showDialog(
                                                context: context,
                                                builder: (_) => TiryakQrPreviewDialog(
                                                  title: 'تذكرة استلام الطلب (${o['order_number']})',
                                                  badgeText: 'تُعرض للصيدلي عند الاستلام',
                                                  qrData: pickupQr,
                                                  subtitle: 'الصيدلية: ${o['pharmacy_name']}\nتعمل هذه التذكرة حتى بدون اتصال بالإنترنت.',
                                                ),
                                              ),
                                              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                                              label: const Text('تذكرة الطلب QR'),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                              Builder(builder: (context) {
                                final rxQuotes = state.consultations
                                    .where((c) => c['consultation_type'] == 'PHARMACIST_RX_REVIEW')
                                    .toList();
                                if (rxQuotes.isEmpty) return const SizedBox.shrink();
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Divider(height: 24),
                                    const Text('الروشتات المصورة المرسلة للصيدليات',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                    const SizedBox(height: 8),
                                    ...rxQuotes.map((c) => Card(
                                          margin: const EdgeInsets.only(bottom: 10),
                                          child: Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('${c['subject']} • ${c['pharmacy_name'] ?? 'صيدلية معتمدة'}',
                                                    style: const TextStyle(fontWeight: FontWeight.bold)),
                                                const SizedBox(height: 4),
                                                Text('الحالة: ${c['status']}', style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
                                                if (c['quote_status'] == 'QUOTED' && (c['quote_items'] as List?)?.isNotEmpty == true) ...[
                                                  const SizedBox(height: 8),
                                                  Text('تسعيرة الصيدلية: ${c['quote_total_yer']} ر.ي',
                                                      style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                                                  const SizedBox(height: 6),
                                                  ElevatedButton.icon(
                                                    onPressed: () async {
                                                      final items = (c['quote_items'] as List)
                                                          .map((q) => {'medicineId': q['medicineId'], 'quantity': q['quantity']})
                                                          .toList();
                                                      await state.submitOrderOrQueue({
                                                        'pharmacyId': c['pharmacy_id'],
                                                        'items': items,
                                                        'deliveryAddress': 'طلب من تسعيرة الروشتة',
                                                        'governorate': state.selectedGov == 'الكل' ? 'صنعاء' : state.selectedGov,
                                                        'serviceType': 'PICKUP',
                                                      });
                                                      await api.patch('/consultations/${c['id']}/complete', {'action': 'COMPLETE'});
                                                      await state.loadPrivateData();
                                                      if (!context.mounted) return;
                                                      ScaffoldMessenger.of(context).showSnackBar(
                                                        const SnackBar(
                                                          content: Text('تم تحويل تسعيرة الروشتة إلى طلب رسمي بنجاح!'),
                                                          backgroundColor: TiryakColors.success,
                                                        ),
                                                      );
                                                    },
                                                    icon: const Icon(Icons.shopping_bag_outlined, size: 18),
                                                    label: const Text('اعتماد التسعيرة وتأكيد الشراء'),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        )),
                                  ],
                                );
                              }),
                            ],
                          ),

                // 2. Doctor Signed Prescriptions (Offline Ready!)
                state.prescriptions.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.qr_code_2_rounded, size: 56, color: TiryakColors.emerald),
                              const SizedBox(height: 10),
                              Text(
                                api.isAuthenticated
                                    ? 'لا توجد وصفات طبية مسجلة من الأطباء بعد'
                                    : 'سجّل الدخول لعرض وصفات الطبيب وحفظها بدون إنترنت',
                                textAlign: TextAlign.center,
                              ),
                              if (!api.isAuthenticated) ...[
                                const SizedBox(height: 12),
                                ElevatedButton(onPressed: widget.onRequireAuth, child: const Text('تسجيل الدخول')),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                        itemCount: state.prescriptions.length,
                        itemBuilder: (_, i) {
                          final rx = state.prescriptions[i];
                          final items = (rx['items'] as List?) ?? [];
                          final isIssued = rx['status'] == 'ISSUED';
                          final qrStr = jsonEncode(rx['qr_payload'] ?? {});
                          return Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text('${rx['rx_code']}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                      ),
                                      TiryakStatusBadge(
                                        label: isIssued ? 'جاهزة للصرف' : 'تم صرفها',
                                        color: isIssued ? TiryakColors.success : TiryakColors.lightMuted,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text('الطبيب: ${rx['doctor_name'] ?? 'طبيب معتمد'}'),
                                  Text('التشخيص: ${rx['diagnosis']}', style: const TextStyle(color: TiryakColors.lightMuted)),
                                  const SizedBox(height: 8),
                                  ...items.map((it) => Text(
                                        '• ${it['medicineName']} — ${it['dosage']} (الكمية: ${it['quantity']})',
                                        style: const TextStyle(fontWeight: FontWeight.w600),
                                      )),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      TiryakStatusBadge(
                                        label: 'رمز التأكيد: ${rx['dispense_pin']}',
                                        color: TiryakColors.cyan,
                                        icon: Icons.pin_outlined,
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () => showDialog(
                                          context: context,
                                          builder: (_) => TiryakQrPreviewDialog(
                                            title: 'وصفة الطبيب المعتمدة (${rx['rx_code']})',
                                            badgeText: 'تذكرة وصفة رسمية • تعمل بدون نت',
                                            qrData: qrStr,
                                            subtitle:
                                                'أظهر هذا الرمز للصيدلي مع رقم التأكيد (${rx['dispense_pin']}) لصرف الوصفة مرة واحدة بأمان.',
                                          ),
                                        ),
                                        icon: const Icon(Icons.qr_code_rounded, size: 18),
                                        label: const Text('تذكرة الوصفة QR'),
                                      ),
                                    ],
                                  ),
                                  if (isIssued && items.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: () => widget.onFindPharmacyForMedicine(
                                          (items.first['medicineName'] ?? '').toString().split(' ').first,
                                        ),
                                        icon: const Icon(Icons.local_pharmacy_outlined, size: 18),
                                        label: const Text('ابحث عن أفضل صيدلية لصرف هذه الوصفة'),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),

                // 3. Urgent Missing Medicine Requests & Batch Quality Verification
                ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 90),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('فحص جودة وتبريد عبوة الدواء',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            const SizedBox(height: 6),
                            const Text('أدخل رمز التشغيلة المطبوع على العبوة للتأكد من صلاحيتها وسلامة حفظها:',
                                style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted)),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _batchCtrl,
                                    decoration: const InputDecoration(labelText: 'رمز التشغيلة على العبوة'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton(
                                  onPressed: _verifying ? null : _verifyBatch,
                                  child: Text(_verifying ? '...' : 'فحص'),
                                ),
                              ],
                            ),
                            if (_batchResult != null) ...[
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: (_batchResult!['valid'] == true ? TiryakColors.success : TiryakColors.danger)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${_batchResult!['messageAr'] ?? _batchResult!['error'] ?? ''}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: _batchResult!['valid'] == true ? TiryakColors.success : TiryakColors.danger,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('استفسارات توفر الأدوية (قبل الشراء)',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        ),
                        OutlinedButton.icon(
                          onPressed: widget.onOpenAvailabilityInquiry,
                          icon: const Icon(Icons.fact_check_outlined, size: 17),
                          label: const Text('استفسار جديد', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (state.inquiries.isEmpty)
                      const Text('لم ترسل أي استفسار توفر دواء لصيدلية بعد.', style: TextStyle(color: TiryakColors.lightMuted))
                    else
                      ...state.inquiries.map((inq) {
                        final st = (inq['status'] ?? 'PENDING').toString();
                        final isAvail = st == 'AVAILABLE';
                        final isUnavail = st == 'UNAVAILABLE';
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.fact_check_outlined, color: TiryakColors.cyan),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text('${inq['medicine_name']} • ${inq['pharmacy_name'] ?? inq['governorate']}',
                                          style: const TextStyle(fontWeight: FontWeight.bold)),
                                    ),
                                    TiryakStatusBadge(
                                      label: isAvail ? 'متوفر لديهم' : (isUnavail ? 'غير متوفر' : 'بانتظار الرد'),
                                      color: isAvail ? TiryakColors.success : (isUnavail ? TiryakColors.danger : TiryakColors.warning),
                                    ),
                                  ],
                                ),
                                if ((inq['pharmacy_reply'] ?? '').toString().isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text('${inq['pharmacy_reply']}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12.5,
                                        color: isAvail ? TiryakColors.success : TiryakColors.danger,
                                      )),
                                ],
                                if (isAvail) ...[
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: ElevatedButton.icon(
                                      onPressed: () => widget.onFindPharmacyForMedicine('${inq['medicine_name']}'),
                                      icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 17),
                                      label: const Text('إتمام الشراء الآن'),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }),
                    const SizedBox(height: 14),
                    const Text('طلبات توفير الأدوية المفقودة العاجلة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 8),
                    if (state.sosRequests.isEmpty)
                      const Text('لم ترسل أي طلب توفير عاجل حالياً', style: TextStyle(color: TiryakColors.lightMuted))
                    else
                      ...state.sosRequests.map((s) => Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: const Icon(Icons.campaign_rounded, color: TiryakColors.danger),
                              title: Text('${s['medicine_name']} (${s['governorate']})'),
                              subtitle: Text(s['claimed_pharmacy_name'] != null
                                  ? 'توفّر لدى: ${s['claimed_pharmacy_name']}'
                                  : 'تم الإرسال لجميع الصيدليات المعتمدة وبانتظار الرد...'),
                              trailing: TiryakStatusBadge(
                                label: s['status'] == 'CLAIMED' ? 'تم التوفير' : 'قيد البحث',
                                color: s['status'] == 'CLAIMED' ? TiryakColors.success : TiryakColors.danger,
                              ),
                            ),
                          )),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
  }
}
