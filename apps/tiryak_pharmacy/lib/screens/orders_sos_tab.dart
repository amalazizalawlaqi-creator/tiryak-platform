import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';

class OrdersSosTab extends StatefulWidget {
  const OrdersSosTab({super.key});

  @override
  State<OrdersSosTab> createState() => _OrdersSosTabState();
}

class _OrdersSosTabState extends State<OrdersSosTab> {
  final Set<String> _openedOrderIds = {};
  final Set<String> _openedInquiryIds = {};
  final Set<String> _openedRxIds = {};
  final Set<String> _openedSosIds = {};

  bool _showProcessedOrders = false;
  bool _showProcessedInquiries = false;
  bool _showProcessedRx = false;
  bool _showProcessedSos = false;

  String _orderStatusAr(String s) {
    switch (s) {
      case 'PENDING':
        return 'جديد - بانتظار التأكيد';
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

  Future<void> _openQuoteRxDialog(PharmacyState state, Map<String, dynamic> cons) async {
    if (state.inventory.isEmpty) {
      TiryakFormValidator.showBanner(context, 'المخزون فارغ حالياً؛ أضف أدوية أولاً لتتمكن من التسعير.');
      return;
    }
    final selectedItems = <String, int>{state.inventory.first['medicine_id'].toString(): 1};
    String currentMedId = state.inventory.first['medicine_id'].toString();
    final notesCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('تسعير وتجهيز روشتة: ${cons['subject']}', style: const TextStyle(fontSize: 15.5)),
          content: SizedBox(
            width: 410,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: currentMedId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'أضف دواء من المخزون', isDense: true),
                          items: state.inventory
                              .map((m) => DropdownMenuItem<String>(
                                    value: m['medicine_id'].toString(),
                                    child: Text('${m['name_ar']} (${m['unit_price']} ر.ي)', overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) => setDlg(() => currentMedId = v ?? currentMedId),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        onPressed: () => setDlg(() {
                          selectedItems[currentMedId] = (selectedItems[currentMedId] ?? 0) + 1;
                        }),
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...selectedItems.entries.map((e) {
                    final med = state.inventory.firstWhere((m) => m['medicine_id'].toString() == e.key, orElse: () => {});
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${med['name_ar'] ?? e.key}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text('السعر: ${med['unit_price'] ?? 0} ر.ي × ${e.value}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline, size: 19),
                            onPressed: () => setDlg(() {
                              if (e.value > 1) {
                                selectedItems[e.key] = e.value - 1;
                              } else {
                                selectedItems.remove(e.key);
                              }
                            }),
                          ),
                          Text('${e.value}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline, size: 19),
                            onPressed: () => setDlg(() => selectedItems[e.key] = e.value + 1),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'ملاحظات للمريض (اختياري)')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                if (selectedItems.isEmpty) {
                  TiryakFormValidator.showBanner(ctx, 'يرجى اختيار صنف دوائي واحد على الأقل لإرسال التسعيرة');
                  return;
                }
                await state.api.post('/consultations/${cons['id']}/quote', {
                  'items': selectedItems.entries.map((e) => {'medicineId': e.key, 'quantity': e.value}).toList(),
                  'notes': notesCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('إرسال التسعيرة للمريض'),
            ),
          ],
        ),
      ),
    );
    notesCtrl.dispose();
  }

  void _openOrderDetailsSheet(PharmacyState state, Map<String, dynamic> o) {
    final id = o['id'].toString();
    setState(() => _openedOrderIds.add(id));

    final items = (o['items'] as List?) ?? [];
    final status = (o['status'] ?? 'PENDING').toString();
    final payStatus = (o['payment_status'] ?? 'UNPAID').toString();
    final payMethod = (o['payment_method'] ?? 'CASH_ON_DELIVERY').toString();
    final payRef = (o['payment_reference'] ?? '').toString();
    final receiptImg = (o['payment_receipt_image_url'] ?? '').toString();
    final isDelivery = o['service_type'] == 'HOME_DELIVERY';
    final payMethodLabel = TiryakConstants.paymentMethodLabel(payMethod);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
        decoration: BoxDecoration(
          color: isDark ? TiryakColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(ctx).bottom + 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(ctx)),
                  Expanded(
                    child: Text(
                      'طلب: ${o['patient_name']} (${o['order_number']})',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                  TiryakStatusBadge(
                    label: _orderStatusAr(status),
                    color: status == 'DELIVERED'
                        ? TiryakColors.success
                        : (status == 'CANCELLED' ? TiryakColors.danger : TiryakColors.cyan),
                  ),
                ],
              ),
              const Divider(),
              Text(
                'هاتف العميل: ${o['patient_phone'] ?? '--'}\n${isDelivery ? 'عنوان التوصيل: ${o['delivery_address']} (+500 ر.ي)' : 'طريقة الاستلام: استلام مباشر من الصيدلية'}',
                style: const TextStyle(fontSize: 13, height: 1.45),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  TiryakStatusBadge(
                    label: 'الدفع: $payMethodLabel',
                    color: TiryakColors.emerald,
                    icon: Icons.payments_outlined,
                  ),
                  TiryakStatusBadge(
                    label: payStatus == 'PAID'
                        ? 'مدفوع ومؤكد'
                        : (payStatus == 'PENDING_VERIFICATION' ? 'بانتظار مراجعة الحوالة' : 'غير مدفوع'),
                    color: payStatus == 'PAID' ? TiryakColors.success : TiryakColors.warning,
                    icon: payStatus == 'PAID' ? Icons.verified_rounded : Icons.hourglass_bottom_rounded,
                  ),
                  TiryakStatusBadge(
                    label: isDelivery ? 'مع توصيل' : 'بدون توصيل (استلام)',
                    color: TiryakColors.cyan,
                    icon: isDelivery ? Icons.local_shipping_outlined : Icons.store_outlined,
                  ),
                ],
              ),
              if (payRef.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('مرجع الحوالة / سند الإيداع: $payRef',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: TiryakColors.cyan)),
              ],
              if (receiptImg.startsWith('data:image'))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long_rounded, size: 17, color: TiryakColors.emerald),
                    label: const Text('معاينة صورة سند الإيداع / الحوالة'),
                    onPressed: () => showDialog(
                      context: ctx,
                      builder: (_) => Dialog(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text('سند الدفع — ${o['order_number']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                            InteractiveViewer(
                              child: Image.memory(
                                base64Decode(receiptImg.split(',').last),
                                height: 360,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              const Text('الأصناف المطلوبة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
              const SizedBox(height: 4),
              ...items.map((it) => Text('• ${it['nameAr']} × ${it['quantity']} (${it['unitPrice']} ر.ي)',
                  style: const TextStyle(fontSize: 13))),
              const Divider(height: 18),
              Text('الإجمالي النهائي: ${o['total_amount']} ر.ي',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald, fontSize: 15.5)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (status != 'DELIVERED' && status != 'CANCELLED')
                    OutlinedButton.icon(
                      icon: Icon(isDelivery ? Icons.store_outlined : Icons.local_shipping_outlined, size: 16),
                      label: Text(isDelivery ? 'تحويل لاستلام' : 'تحويل لتوصيل'),
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/payment', {
                          'paymentStatus': payStatus,
                          'serviceType': isDelivery ? 'PICKUP' : 'HOME_DELIVERY',
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                    ),
                  if (payStatus != 'PAID' && status != 'CANCELLED')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.success),
                      icon: Icon(isDelivery ? Icons.local_shipping_outlined : Icons.storefront_outlined, size: 16),
                      label: Text(isDelivery ? 'تأكيد الدفع: جاهز وجاري التوصيل' : 'تأكيد الدفع: جاهز للاستلام'),
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/payment', {
                          'paymentStatus': 'PAID',
                          'status': isDelivery ? 'SHIPPED' : 'CONFIRMED',
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                    ),
                  if (status == 'PENDING' || status == 'CONFIRMED')
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/status', {'status': 'CANCELLED'});
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: const Text('إلغاء الطلب'),
                    ),
                  if (status == 'PENDING')
                    ElevatedButton(
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/status', {'status': 'CONFIRMED'});
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: Text(isDelivery ? 'تأكيد: جاهز وجاري التوصيل' : 'تأكيد: جاهز للاستلام'),
                    ),
                  if (status == 'CONFIRMED')
                    ElevatedButton(
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/status', {'status': 'PROCESSING'});
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: const Text('بدء التجهيز'),
                    ),
                  if (status == 'PROCESSING' || status == 'SHIPPED')
                    ElevatedButton(
                      onPressed: () async {
                        await state.api.patch('/orders/${o['id']}/status', {
                          'status': 'DELIVERED',
                          'confirmPayment': true,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: const Text('تأكيد التسليم والدفع'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openInquiryDetailsSheet(PharmacyState state, Map<String, dynamic> inq) {
    final id = inq['id'].toString();
    setState(() => _openedInquiryIds.add(id));

    final st = (inq['status'] ?? 'PENDING').toString();
    final isPending = st == 'PENDING';
    final isAvail = st == 'AVAILABLE';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: isDark ? TiryakColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(ctx).bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(ctx)),
                  Expanded(
                    child: Text('استفسار من: ${inq['patient_name'] ?? 'مريض'}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  TiryakStatusBadge(
                    label: isAvail ? 'متاح لديكم' : (st == 'UNAVAILABLE' ? 'غير متاح' : 'بانتظار الرد'),
                    color: isAvail ? TiryakColors.success : (st == 'UNAVAILABLE' ? TiryakColors.danger : TiryakColors.warning),
                  ),
                ],
              ),
              const Divider(),
              Text('الدواء المطلوب: ${inq['medicine_name']} (الكمية: ${inq['quantity']})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: TiryakColors.emerald)),
              const SizedBox(height: 6),
              Text('الهاتف: ${inq['patient_phone'] ?? '--'} • المدينة: ${inq['governorate']}',
                  style: const TextStyle(fontSize: 13, color: TiryakColors.lightMuted)),
              if ((inq['notes'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('ملاحظات المريض: ${inq['notes']}', style: const TextStyle(fontSize: 13)),
              ],
              if ((inq['pharmacy_reply'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('رد الصيدلية: ${inq['pharmacy_reply']}',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
              ],
              if (isPending) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.success),
                      icon: const Icon(Icons.check_circle_outline, size: 17),
                      label: const Text('متوفر لدينا ✓'),
                      onPressed: () async {
                        final priceCtrl = TextEditingController();
                        final msgCtrl = TextEditingController();
                        await showDialog(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            title: Text('تأكيد توفر: ${inq['medicine_name']}'),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextField(
                                  controller: priceCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'السعر بالريال اليمني (اختياري)'),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: msgCtrl,
                                  decoration: const InputDecoration(labelText: 'ملاحظة للعميل (اختياري)'),
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('إلغاء')),
                              ElevatedButton(
                                onPressed: () async {
                                  await state.api.patch('/inquiries/${inq['id']}/reply', {
                                    'isAvailable': true,
                                    'unitPriceYer': priceCtrl.text.trim(),
                                    'replyMessage': msgCtrl.text.trim(),
                                  });
                                  if (dCtx.mounted) Navigator.pop(dCtx);
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  await state.loadAll();
                                },
                                child: const Text('إرسال الرد للعميل'),
                              ),
                            ],
                          ),
                        );
                        priceCtrl.dispose();
                        msgCtrl.dispose();
                      },
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                      onPressed: () async {
                        await state.api.patch('/inquiries/${inq['id']}/reply', {'isAvailable': false});
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: const Text('غير متوفر حالياً'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openRxDetailsSheet(PharmacyState state, Map<String, dynamic> c) {
    final id = c['id'].toString();
    setState(() => _openedRxIds.add(id));

    final attach = (c['attachment_url'] ?? '').toString();
    final hasImg = attach.startsWith('data:image');
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
        decoration: BoxDecoration(
          color: isDark ? TiryakColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(ctx).bottom + 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(ctx)),
                  Expanded(
                    child: Text('روشتة: ${c['patient_name'] ?? 'مريض'}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  TiryakStatusBadge(
                    label: c['quote_status'] == 'QUOTED' ? 'تم التسعير' : '${c['status']}',
                    color: c['quote_status'] == 'QUOTED' ? TiryakColors.success : TiryakColors.cyan,
                  ),
                ],
              ),
              const Divider(),
              Text('العنوان / الدواء: ${c['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              if ((c['symptoms_or_notes'] ?? '').toString().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('ملاحظات المريض: ${c['symptoms_or_notes']}',
                      style: const TextStyle(fontSize: 13, color: TiryakColors.lightMuted)),
                ),
              if (hasImg) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () => showDialog(
                    context: ctx,
                    builder: (_) => Dialog(
                      child: InteractiveViewer(
                        child: Image.memory(base64Decode(attach.split(',').last), fit: BoxFit.contain),
                      ),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      base64Decode(attach.split(',').last),
                      height: 180,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (c['status'] == 'PENDING')
                    OutlinedButton(
                      onPressed: () async {
                        await state.api.post('/consultations/${c['id']}/messages', {
                          'text': 'تم استلام الروشتة، الأدوية متوفرة لدينا وجاهزة للتجهيز.',
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        await state.loadAll();
                      },
                      child: const Text('تأكيد التوفر برسالة'),
                    ),
                  if (state.inventory.isNotEmpty && (c['quote_status'] ?? 'NONE') == 'NONE')
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openQuoteRxDialog(state, c);
                      },
                      icon: const Icon(Icons.request_quote_outlined, size: 17),
                      label: const Text('تسعير وتجهيز من المخزون'),
                    ),
                  if (c['quote_status'] == 'QUOTED')
                    TiryakStatusBadge(label: 'الإجمالي المرسل: ${c['quote_total_yer']} ر.ي', color: TiryakColors.success),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSosDetailsSheet(PharmacyState state, Map<String, dynamic> s) {
    final id = s['id'].toString();
    setState(() => _openedSosIds.add(id));
    final isOpen = s['status'] == 'BROADCASTING';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: isDark ? TiryakColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(ctx)),
                Expanded(
                  child: Text('نداء عاجل من: ${s['patient_name']}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                TiryakStatusBadge(
                  label: isOpen ? 'عاجل ومفتوح' : 'تم التوفير',
                  color: isOpen ? TiryakColors.danger : TiryakColors.success,
                ),
              ],
            ),
            const Divider(),
            Text('الدواء المطلوب: ${s['medicine_name']} (${s['governorate']})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: TiryakColors.danger)),
            const SizedBox(height: 6),
            Text('الكمية المطلوبة: ${s['quantity']}'),
            if ((s['notes'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('ملاحظات: ${s['notes']}')),
            const SizedBox(height: 14),
            if (isOpen)
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
                onPressed: () async {
                  await state.api.post('/sos/${s['id']}/claim', {'notes': 'متوفر لدينا الآن'});
                  if (ctx.mounted) Navigator.pop(ctx);
                  await state.loadAll();
                },
                child: const Text('متوفر لدينا — استجابة للطلب'),
              )
            else
              TiryakStatusBadge(
                label: s['claimed_pharmacy_name'] != null ? 'وفرته: ${s['claimed_pharmacy_name']}' : 'تم التوفير',
                color: TiryakColors.success,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitInbox({
    required Future<void> Function() onRefresh,
    required bool showProcessed,
    required void Function(bool) onToggle,
    required int newCount,
    required int processedCount,
    required List<Map<String, dynamic>> activeItems,
    required String emptyNewMsg,
    required String emptyProcessedMsg,
    required Widget Function(Map<String, dynamic> item) itemBuilder,
  }) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text('جديدة / بانتظار الرد ($newCount)')),
              ButtonSegment(value: true, label: Text('تمت قراءتها والرد عليها ($processedCount)')),
            ],
            selected: {showProcessed},
            onSelectionChanged: (s) => onToggle(s.first),
          ),
          const SizedBox(height: 12),
          if (activeItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  showProcessed ? emptyProcessedMsg : emptyNewMsg,
                  style: const TextStyle(color: TiryakColors.lightMuted),
                ),
              ),
            )
          else
            ...activeItems.map(itemBuilder),
        ],
      ),
    );
  }

  Widget _buildCompactNameCard({
    required String name,
    required String subtitle,
    required bool isUnread,
    required Color accentColor,
    required String badgeLabel,
    required VoidCallback onTap,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: Stack(
          clipBehavior: Clip.none,
          children: [
            CircleAvatar(
              backgroundColor: accentColor.withValues(alpha: 0.14),
              child: Icon(Icons.person_outline_rounded, color: accentColor),
            ),
            if (isUnread)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: const BoxDecoration(
                    color: TiryakColors.danger,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TiryakStatusBadge(label: badgeLabel, color: accentColor),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 20, color: TiryakColors.lightMuted),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();

    final newOrders = state.orders
        .where((o) => o['status'] == 'PENDING' && o['payment_status'] != 'PAID')
        .toList();
    final processedOrders = state.orders
        .where((o) => o['status'] != 'PENDING' || o['payment_status'] == 'PAID')
        .toList();

    final newInquiries = state.inquiries.where((inq) => (inq['status'] ?? 'PENDING') == 'PENDING').toList();
    final processedInquiries = state.inquiries.where((inq) => (inq['status'] ?? 'PENDING') != 'PENDING').toList();

    final newRx = state.rxRequests
        .where((c) => c['status'] == 'PENDING' && (c['quote_status'] ?? 'NONE') == 'NONE')
        .toList();
    final processedRx = state.rxRequests
        .where((c) => c['status'] != 'PENDING' || (c['quote_status'] ?? 'NONE') != 'NONE')
        .toList();

    final newSos = state.sosRequests.where((s) => s['status'] == 'BROADCASTING').toList();
    final processedSos = state.sosRequests.where((s) => s['status'] != 'BROADCASTING').toList();

    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'طلبات الشراء (${newOrders.length})'),
              Tab(text: 'استفسارات التوفر (${newInquiries.length})'),
              Tab(text: 'الروشتات المصورة (${newRx.length})'),
              Tab(text: 'طوارئ SOS (${newSos.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                // 1. Platform Orders (Compact Name List -> Tap for Details -> Split New vs Processed)
                _buildSplitInbox(
                  onRefresh: state.loadAll,
                  showProcessed: _showProcessedOrders,
                  onToggle: (v) => setState(() => _showProcessedOrders = v),
                  newCount: newOrders.length,
                  processedCount: processedOrders.length,
                  activeItems: _showProcessedOrders ? processedOrders : newOrders,
                  emptyNewMsg: 'لا توجد طلبات شراء جديدة بانتظار الرد',
                  emptyProcessedMsg: 'لا توجد طلبات تمت قراءتها والرد عليها بعد',
                  itemBuilder: (o) {
                    final id = o['id'].toString();
                    final status = (o['status'] ?? 'PENDING').toString();
                    final isUnread = status == 'PENDING' && !_openedOrderIds.contains(id);
                    return _buildCompactNameCard(
                      name: '${o['patient_name'] ?? 'عميل'}',
                      subtitle: isUnread ? 'طلب شراء جديد — اضغط لعرض التفاصيل' : 'تمت المعاينة (${o['order_number']})',
                      isUnread: isUnread,
                      accentColor: status == 'DELIVERED'
                          ? TiryakColors.success
                          : (status == 'CANCELLED' ? TiryakColors.danger : TiryakColors.cyan),
                      badgeLabel: isUnread ? 'جديد' : _orderStatusAr(status),
                      onTap: () => _openOrderDetailsSheet(state, o),
                    );
                  },
                ),

                // 2. Availability Inquiries
                _buildSplitInbox(
                  onRefresh: state.loadAll,
                  showProcessed: _showProcessedInquiries,
                  onToggle: (v) => setState(() => _showProcessedInquiries = v),
                  newCount: newInquiries.length,
                  processedCount: processedInquiries.length,
                  activeItems: _showProcessedInquiries ? processedInquiries : newInquiries,
                  emptyNewMsg: 'لا توجد استفسارات توفر جديدة بانتظار الرد',
                  emptyProcessedMsg: 'لا توجد استفسارات تم الرد عليها بعد',
                  itemBuilder: (inq) {
                    final id = inq['id'].toString();
                    final st = (inq['status'] ?? 'PENDING').toString();
                    final isUnread = st == 'PENDING' && !_openedInquiryIds.contains(id);
                    return _buildCompactNameCard(
                      name: '${inq['patient_name'] ?? 'مريض'}',
                      subtitle: 'استفسار عن دواء • اضغط لعرض التفاصيل',
                      isUnread: isUnread,
                      accentColor: st == 'AVAILABLE'
                          ? TiryakColors.success
                          : (st == 'UNAVAILABLE' ? TiryakColors.danger : TiryakColors.warning),
                      badgeLabel: isUnread ? 'جديد' : (st == 'AVAILABLE' ? 'متاح' : (st == 'UNAVAILABLE' ? 'غير متاح' : 'تمت المعاينة')),
                      onTap: () => _openInquiryDetailsSheet(state, inq),
                    );
                  },
                ),

                // 3. Photo Prescriptions
                _buildSplitInbox(
                  onRefresh: state.loadAll,
                  showProcessed: _showProcessedRx,
                  onToggle: (v) => setState(() => _showProcessedRx = v),
                  newCount: newRx.length,
                  processedCount: processedRx.length,
                  activeItems: _showProcessedRx ? processedRx : newRx,
                  emptyNewMsg: 'لا توجد روشتات مصورة جديدة حالياً',
                  emptyProcessedMsg: 'لا توجد روشتات تم الرد عليها بعد',
                  itemBuilder: (c) {
                    final id = c['id'].toString();
                    final isQuoted = c['quote_status'] == 'QUOTED';
                    final isPending = c['status'] == 'PENDING' && !isQuoted;
                    final isUnread = isPending && !_openedRxIds.contains(id);
                    return _buildCompactNameCard(
                      name: '${c['patient_name'] ?? 'مريض'}',
                      subtitle: isUnread ? 'روشتة مصورة جديدة — اضغط لعرض التفاصيل' : '${c['subject']}',
                      isUnread: isUnread,
                      accentColor: isQuoted ? TiryakColors.success : TiryakColors.cyan,
                      badgeLabel: isQuoted ? 'تم التسعير' : (isUnread ? 'جديد' : '${c['status']}'),
                      onTap: () => _openRxDetailsSheet(state, c),
                    );
                  },
                ),

                // 4. Urgent SOS Broadcasts
                _buildSplitInbox(
                  onRefresh: state.loadAll,
                  showProcessed: _showProcessedSos,
                  onToggle: (v) => setState(() => _showProcessedSos = v),
                  newCount: newSos.length,
                  processedCount: processedSos.length,
                  activeItems: _showProcessedSos ? processedSos : newSos,
                  emptyNewMsg: 'لا توجد نداءات طوارئ مفتوحة حالياً',
                  emptyProcessedMsg: 'لا توجد نداءات طوارئ تم التعامل معها بعد',
                  itemBuilder: (s) {
                    final id = s['id'].toString();
                    final isOpen = s['status'] == 'BROADCASTING';
                    final isUnread = isOpen && !_openedSosIds.contains(id);
                    return _buildCompactNameCard(
                      name: '${s['patient_name'] ?? 'مريض'}',
                      subtitle: 'نداء دواء مفقود • اضغط لعرض التفاصيل',
                      isUnread: isUnread,
                      accentColor: isOpen ? TiryakColors.danger : TiryakColors.success,
                      badgeLabel: isOpen ? (isUnread ? 'عاجل جديد' : 'مفتوح') : 'تم التوفير',
                      onTap: () => _openSosDetailsSheet(state, s),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
