import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';

class PosTab extends StatefulWidget {
  const PosTab({super.key});

  @override
  State<PosTab> createState() => _PosTabState();
}

class _PosTabState extends State<PosTab> {
  final _searchCtrl = TextEditingController();
  final _customerCtrl = TextEditingController(text: 'عميل نقدي');
  final _discountCtrl = TextEditingController(text: '0');
  final _cashPaidCtrl = TextEditingController();
  String _selectedCat = 'الكل';
  String _paymentMethod = 'CASH';
  bool _submitting = false;

  static const _categories = [
    'الكل',
    'أدوية نادرة',
    'أمراض مزمنة',
    'مضادات حيوية',
    'مسكنات وخافض حرارة',
    'الجهاز الهضمي',
    'فيتامينات ومكملات',
  ];

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customerCtrl.dispose();
    _discountCtrl.dispose();
    _cashPaidCtrl.dispose();
    super.dispose();
  }

  void _handleAddItem(PharmacyState state, Map<String, dynamic> item) {
    final res = state.addToPosCart(item);
    final messenger = ScaffoldMessenger.of(context);
    if (res == 'OUT_OF_STOCK') {
      messenger.showSnackBar(const SnackBar(content: Text('الكمية منتهية في المخزون'), backgroundColor: TiryakColors.danger));
    } else if (res == 'COMPROMISED') {
      messenger.showSnackBar(const SnackBar(
        content: Text('تحذير سلامة: هذه التشغيلة المبردة معزولة حرارياً ويُمنع صرفها!'),
        backgroundColor: TiryakColors.danger,
      ));
    } else if (res == 'MAX_STOCK') {
      messenger.showSnackBar(const SnackBar(content: Text('بلغت الحد الأقصى المتوفر في المخزون'), backgroundColor: TiryakColors.warning));
    } else if (item['requires_prescription'] == true) {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text('تنبيه: "${item['name_ar']}" يتطلب وصفة طبية — تأكد من وجود الروشتة'),
        backgroundColor: TiryakColors.cyan,
      ));
    }
  }

  void _onSearchChanged(PharmacyState state, String q) {
    final term = q.trim().toLowerCase();
    // Instant Barcode Auto-Add (zero click when scanning with USB laser scanner)
    if (term.length >= 6 && RegExp(r'^[0-9]+$').hasMatch(term)) {
      final barcodeHit = state.inventory.where((m) => (m['barcode'] ?? '').toString().toLowerCase() == term);
      if (barcodeHit.length == 1) {
        _handleAddItem(state, barcodeHit.first);
        _searchCtrl.clear();
        setState(() {});
        return;
      }
    }
    setState(() {});
  }

  Future<void> _openFastScannerModal(PharmacyState state) async {
    final codeCtrl = TextEditingController();
    final picker = ImagePicker();
    bool scanning = false;
    String? statusMsg;
    bool? statusOk;
    List<Map<String, dynamic>> photoMatches = [];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          Future<void> handleCode(String raw) async {
            final clean = raw.trim();
            if (clean.isEmpty) return;

            // 1. Direct barcode match -> add immediately to POS!
            final barMatch = state.inventory.where((m) => (m['barcode'] ?? '').toString() == clean);
            if (barMatch.isNotEmpty) {
              _handleAddItem(state, barMatch.first);
              codeCtrl.clear();
              setDlg(() {
                statusOk = true;
                statusMsg = 'تمت إضافة (${barMatch.first['name_ar']}) إلى الفاتورة فوراً!';
              });
              return;
            }

            // 2. Signed Rx JSON or RX-Code -> auto-verify
            if (clean.startsWith('{') || clean.toUpperCase().startsWith('RX-')) {
              setDlg(() => scanning = true);
              try {
                Map<String, dynamic>? qrPayload;
                if (clean.startsWith('{')) {
                  final local = TiryakOfflineService.inspectQrOffline(clean);
                  if (local['valid'] != true) {
                    setDlg(() {
                      statusOk = false;
                      statusMsg = '${local['error']}';
                    });
                    return;
                  }
                  qrPayload = local['payload'] as Map<String, dynamic>?;
                }
                final res = await state.api.post(
                  '/prescriptions/verify',
                  qrPayload != null ? {'qrPayload': qrPayload} : {'rxCode': clean},
                );
                setDlg(() {
                  statusOk = res['valid'] == true;
                  statusMsg = res['valid'] == true
                      ? 'وصفة معتمدة (${res['prescription']?['rx_code']}) — المريض: ${res['prescription']?['patient_name']}'
                      : '${res['error']}';
                });
              } catch (e) {
                setDlg(() {
                  statusOk = false;
                  statusMsg = e.toString();
                });
              } finally {
                setDlg(() => scanning = false);
              }
              return;
            }

            // 3. Batch QR verification
            if (clean.toUpperCase().startsWith('QR-')) {
              setDlg(() => scanning = true);
              try {
                final res = await state.api.get('/batches/verify/${Uri.encodeComponent(clean)}');
                setDlg(() {
                  statusOk = res['valid'] == true;
                  statusMsg = '${res['messageAr'] ?? res['error']}';
                });
              } catch (e) {
                setDlg(() {
                  statusOk = false;
                  statusMsg = e.toString();
                });
              } finally {
                setDlg(() => scanning = false);
              }
            }
          }

          Future<void> scanPhoto(ImageSource src) async {
            setDlg(() => scanning = true);
            try {
              final f = await picker.pickImage(source: src, maxWidth: 1100, imageQuality: 85);
              if (f == null) {
                setDlg(() => scanning = false);
                return;
              }
              final b64 = base64Encode(await f.readAsBytes());
              final res = await state.api.post('/ai/scan-image', {'imageBase64': b64});
              setDlg(() {
                photoMatches = List<Map<String, dynamic>>.from(res['matchedMedicines'] ?? []);
                statusOk = photoMatches.isNotEmpty;
                statusMsg = photoMatches.isNotEmpty
                    ? 'تم التعرف على ${photoMatches.length} دواء من الصورة'
                    : 'لم يتم العثور على مطابقة في الكتالوج';
              });
            } catch (e) {
              setDlg(() {
                statusOk = false;
                statusMsg = e.toString();
              });
            } finally {
              setDlg(() => scanning = false);
            }
          }

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.qr_code_scanner_rounded, color: TiryakColors.emerald),
                SizedBox(width: 8),
                Expanded(child: Text('ماسح الكود السريع (باركود / QR / كاميرا)', style: TextStyle(fontSize: 15.5))),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: codeCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'وجّه قارئ الباركود هنا أو الصق كود QR',
                        hintText: 'مثال: 6281000112 أو RX-2026-1042 أو QR-BAT-SPZ-A1',
                        prefixIcon: Icon(Icons.barcode_reader),
                      ),
                      onChanged: (v) {
                        if (v.trim().startsWith('{') && v.trim().endsWith('}')) {
                          handleCode(v);
                        } else if (RegExp(r'^RX-\d{4}-\d{4}$', caseSensitive: false).hasMatch(v.trim())) {
                          handleCode(v);
                        } else if (RegExp(r'^\d{10,}$').hasMatch(v.trim())) {
                          handleCode(v);
                        }
                      },
                      onSubmitted: handleCode,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: scanning ? null : () => scanPhoto(ImageSource.camera),
                            icon: const Icon(Icons.camera_alt_rounded, size: 17),
                            label: const Text('تصوير بالكاميرا'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: scanning ? null : () => scanPhoto(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library_outlined, size: 17),
                            label: const Text('من المعرض'),
                          ),
                        ),
                      ],
                    ),
                    if (scanning) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
                    if (statusMsg != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (statusOk == true ? TiryakColors.success : TiryakColors.danger).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(statusMsg!, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                      ),
                    ],
                    if (photoMatches.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ...photoMatches.map((pm) {
                        final invHit = state.inventory.where((m) => m['medicine_id'] == pm['id']).toList();
                        return ListTile(
                          dense: true,
                          title: Text('${pm['name_ar']}'),
                          subtitle: Text('${pm['scientific_name']}'),
                          trailing: invHit.isNotEmpty
                              ? ElevatedButton(
                                  onPressed: () {
                                    _handleAddItem(state, invHit.first);
                                    Navigator.pop(ctx);
                                  },
                                  child: const Text('أضف للفاتورة'),
                                )
                              : const Text('غير متوفر بالمخزون', style: TextStyle(fontSize: 11, color: TiryakColors.danger)),
                        );
                      }),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
              ElevatedButton(onPressed: () => handleCode(codeCtrl.text), child: const Text('فحص الآن')),
            ],
          );
        },
      ),
    );
    codeCtrl.dispose();
  }

  Future<void> _submitSale(PharmacyState state) async {
    if (state.posCart.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0;
    try {
      final result = await state.completePosSale(
        customerName: _customerCtrl.text,
        paymentMethod: _paymentMethod,
        discountAmount: disc,
      );
      if (!mounted) return;
      _discountCtrl.text = '0';
      _cashPaidCtrl.clear();
      if (result['online'] == true) {
        final sale = Map<String, dynamic>.from(result['sale']);
        await _showReceiptPreview(sale, state.pharmacyInfo?['name']?.toString() ?? 'صيدلية ترياق');
      } else {
        messenger.showSnackBar(const SnackBar(
          content: Text('تم حفظ الفاتورة محلياً (وضع عدم الاتصال) وستُرحّل تلقائياً فور عودة الإنترنت!'),
          backgroundColor: TiryakColors.warning,
        ));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('$e'), backgroundColor: TiryakColors.danger));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showReceiptPreview(Map<String, dynamic> sale, String pharmacyName) async {
    final items = (sale['items'] as List?) ?? [];
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.receipt_long_rounded, color: TiryakColors.success),
            SizedBox(width: 8),
            Expanded(child: Text('فاتورة مبيعات إلكترونية', style: TextStyle(fontSize: 16))),
          ],
        ),
        content: SizedBox(
          width: 390,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(pharmacyName, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                Text('رقم الفاتورة: ${sale['invoice_number']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted)),
                Text('العميل: ${sale['customer_name']} • الدفع: ${sale['payment_method']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                const Divider(height: 18),
                ...items.map((it) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(child: Text('${it['nameAr']} × ${it['quantity']}', style: const TextStyle(fontSize: 12.5))),
                          Text('${it['lineTotal']} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                        ],
                      ),
                    )),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('المجموع الفرعي:'),
                    Text('${sale['subtotal']} ر.ي'),
                  ],
                ),
                if ((sale['discount_amount'] as num? ?? 0) > 0)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('الخصم:'),
                      Text('-${sale['discount_amount']} ر.ي', style: const TextStyle(color: TiryakColors.danger)),
                    ],
                  ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('الإجمالي الصافي:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    Text('${sale['total_amount']} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: TiryakColors.emerald)),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: TiryakColors.cyan.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('صافي ربح الصيدلية من الفاتورة: ${sale['net_profit']} ر.ي',
                      textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: TiryakColors.cyan)),
                ),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx),
            icon: const Icon(Icons.check_rounded),
            label: const Text('تم / فاتورة جديدة'),
          ),
        ],
      ),
    );
  }

  Future<void> _showShiftSummaryDialog(PharmacyState state) async {
    final s = state.accountingSummary ?? {};
    final split = state.paymentBreakdown;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.summarize_outlined, color: TiryakColors.emerald),
            SizedBox(width: 8),
            Text('ملخص الوردية والمبيعات اليومية', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ShiftRow('فواتير الكاشير اليوم:', '${s['todayInvoicesCount'] ?? 0} فاتورة'),
              _ShiftRow('إجمالي مبيعات اليوم:', '${s['todayPosRevenue'] ?? 0} ر.ي'),
              _ShiftRow('صافي ربح اليوم:', '${s['todayPosProfit'] ?? 0} ر.ي', highlight: TiryakColors.emerald),
              const Divider(height: 18),
              const Text('توزيع طرق الدفع (الكاشير):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 6),
              if (split.isEmpty)
                const Text('لا توجد مبيعات مسجلة بعد', style: TextStyle(color: TiryakColors.lightMuted, fontSize: 12))
              else
                ...split.map((p) => _ShiftRow('${p['payment_method']} (${p['cnt']} فاتورة):', '${(p['total'] as num).round()} ر.ي')),
            ],
          ),
        ),
        actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ),
    );
  }

  Future<void> _openRxVerifyModal(PharmacyState state) async {
    final rxCtrl = TextEditingController(text: 'RX-2026-1042');
    final pinCtrl = TextEditingController(text: '4829');
    Map<String, dynamic>? result;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('التحقق وصرف وصفة طبية (RSA-2048 QR)'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: rxCtrl, decoration: const InputDecoration(labelText: 'كود الوصفة (مثل RX-2026-1042) أو نص QR')),
                const SizedBox(height: 8),
                TextField(controller: pinCtrl, decoration: const InputDecoration(labelText: 'رمز التأكيد (PIN) من المريض')),
                if (result != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (result!['valid'] == true ? TiryakColors.success : TiryakColors.danger).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      result!['valid'] == true
                          ? 'وصفة معتمدة وسليمة (${result!['prescription']?['rx_code'] ?? result!['prescription']?['rxCode'] ?? 'RSA-2048'})'
                          : '${result!['error'] ?? 'بيانات غير صحيحة'}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
            OutlinedButton(
              onPressed: () async {
                final raw = rxCtrl.text.trim();
                Map<String, dynamic>? parsedQr;
                if (raw.startsWith('{')) {
                  final local = TiryakOfflineService.inspectQrOffline(raw);
                  if (local['valid'] != true) {
                    setDlg(() => result = {'valid': false, 'error': local['error']});
                    return;
                  }
                  parsedQr = local['payload'] as Map<String, dynamic>?;
                  final rxCode = (parsedQr?['rxCode'] ?? '').toString();
                  if (await state.offline.isRxDispensedOffline(rxCode)) {
                    setDlg(() => result = {'valid': false, 'error': 'تم صرف هذه الوصفة محلياً مسبقاً!'});
                    return;
                  }
                }
                try {
                  final r = await state.api.post(
                    '/prescriptions/verify',
                    parsedQr != null ? {'qrPayload': parsedQr} : {'rxCode': raw},
                  );
                  setDlg(() => result = Map<String, dynamic>.from(r));
                } catch (e) {
                  if (e is! TiryakApiException && parsedQr != null) {
                    setDlg(() => result = {'valid': true, 'prescription': parsedQr, 'offlineVerified': true});
                  } else {
                    setDlg(() => result = {'valid': false, 'error': e.toString()});
                  }
                }
              },
              child: const Text('فحص التوقيع'),
            ),
            ElevatedButton(
              onPressed: () async {
                final raw = rxCtrl.text.trim();
                String code = raw;
                if (raw.startsWith('{')) {
                  try {
                    final decoded = jsonDecode(raw);
                    code = (decoded['rxCode'] ?? '').toString();
                    final local = TiryakOfflineService.inspectQrOffline(raw);
                    if (local['valid'] != true) {
                      setDlg(() => result = {'valid': false, 'error': local['error']});
                      return;
                    }
                  } catch (_) {
                    setDlg(() => result = {'valid': false, 'error': 'صيغة QR غير صالحة'});
                    return;
                  }
                }
                if (code.isEmpty) {
                  setDlg(() => result = {'valid': false, 'error': 'رمز الوصفة مطلوب'});
                  return;
                }
                if (await state.offline.isRxDispensedOffline(code)) {
                  setDlg(() => result = {'valid': false, 'error': 'هذه الوصفة مصروفة مسبقاً محلياً'});
                  return;
                }
                final pin = pinCtrl.text.trim();
                try {
                  final r = await state.api.post('/prescriptions/$code/dispense', {'dispensePin': pin});
                  await state.offline.markRxDispensedOffline(code);
                  setDlg(() => result = {'valid': true, ...Map<String, dynamic>.from(r)});
                  await state.loadAll();
                } catch (e) {
                  if (e is! TiryakApiException && raw.startsWith('{')) {
                    await state.offline.markRxDispensedOffline(code);
                    await state.offline.enqueueOfflineAction({
                      'method': 'POST',
                      'path': '/prescriptions/$code/dispense',
                      'body': {'dispensePin': pin},
                    });
                    setDlg(() => result = {'valid': true, 'prescription': {'rx_code': code}, 'offlineQueued': true});
                  } else {
                    setDlg(() => result = {'valid': false, 'error': e.toString()});
                  }
                }
              },
              child: const Text('صرف وخصم FEFO'),
            ),
          ],
        ),
      ),
    );
    rxCtrl.dispose();
    pinCtrl.dispose();
  }

  Widget _buildReceiptPanel(PharmacyState state, {bool isSheet = false}) {
    final subtotal = state.posSubtotal;
    final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0;
    final netPayable = (subtotal - disc).clamp(0, 99999999).toDouble();
    final cashPaid = double.tryParse(_cashPaidCtrl.text.trim()) ?? 0;
    final changeDue = cashPaid > netPayable ? cashPaid - netPayable : 0.0;

    return Card(
      margin: isSheet ? EdgeInsets.zero : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.point_of_sale_rounded, color: TiryakColors.emerald),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'فاتورة الكاشير (${state.posCart.length} أصناف / ${state.posTotalUnits} عبوة)',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                  ),
                ),
                if (state.posCart.isNotEmpty)
                  TextButton(onPressed: state.clearPosCart, child: const Text('تفريغ', style: TextStyle(color: TiryakColors.danger))),
              ],
            ),
            const Divider(),
            if (state.posCart.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: [
                    Icon(Icons.add_shopping_cart_rounded, size: 42, color: TiryakColors.lightMuted),
                    SizedBox(height: 8),
                    Text('اضغط على أي دواء أو امسح الباركود لإضافته للفاتورة',
                        textAlign: TextAlign.center, style: TextStyle(color: TiryakColors.lightMuted, fontSize: 12.5)),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: state.posCart.entries.map((entry) {
                    final it = entry.value['item'] as Map<String, dynamic>;
                    final qty = entry.value['qty'] as int;
                    final unit = (it['unit_price'] as num?)?.toDouble() ?? 0;
                    final itemDisc = (it['discount_percent'] as num?)?.toDouble() ?? 0;
                    final finalPrice = (unit * (1 - itemDisc / 100)).round();
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${it['name_ar']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      subtitle: Text('$finalPrice ر.ي × $qty = ${finalPrice * qty} ر.ي', style: const TextStyle(fontSize: 11.5)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.remove_circle_outline, size: 20),
                            onPressed: () => state.setPosItemQty(entry.key, qty - 1),
                          ),
                          Text('$qty', style: const TextStyle(fontWeight: FontWeight.bold)),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.add_circle_outline, size: 20, color: TiryakColors.emerald),
                            onPressed: () => _handleAddItem(state, it),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            const Divider(),
            Row(
              children: [
                Expanded(child: TextField(controller: _customerCtrl, decoration: const InputDecoration(labelText: 'العميل', isDense: true))),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _discountCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'خصم (ر.ي)', isDense: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ('CASH', 'نقداً'),
                ('CARD', 'بطاقة'),
                ('WALLET', 'محفظة'),
                ('CREDIT', 'آجل'),
              ].map((pm) {
                return ChoiceChip(
                  label: Text(pm.$2, style: const TextStyle(fontSize: 11.5)),
                  selected: _paymentMethod == pm.$1,
                  onSelected: (_) => setState(() => _paymentMethod = pm.$1),
                );
              }).toList(),
            ),
            if (_paymentMethod == 'CASH' && state.posCart.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cashPaidCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: 'المبلغ المستلم من العميل', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: TiryakColors.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('الباقي: ${changeDue.toStringAsFixed(0)} ر.ي',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.cyan, fontSize: 12.5)),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: (state.posCart.isEmpty || _submitting) ? null : () => _submitSale(state),
              icon: const Icon(Icons.print_rounded),
              label: Text(_submitting ? 'جاري الترحيل...' : 'إصدار الفاتورة (${netPayable.toStringAsFixed(0)} ر.ي)'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();
    final isWide = MediaQuery.sizeOf(context).width >= 880;
    final acc = state.accountingSummary ?? {};

    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = state.inventory.where((m) {
      if (_selectedCat != 'الكل' && (m['category'] ?? '') != _selectedCat) return false;
      if (q.isEmpty) return true;
      return '${m['name_ar']} ${m['name_en']} ${m['scientific_name']} ${m['barcode'] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    final catalogSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Action Bar (Shift Report + QR Rx Verify + Offline warning)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('نقطة البيع والكاشير الذكي (POS)', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                Text(
                  'مبيعات اليوم: ${acc['todayPosRevenue'] ?? 0} ر.ي (${acc['todayInvoicesCount'] ?? 0} فاتورة)',
                  style: const TextStyle(fontSize: 12, color: TiryakColors.emerald, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openFastScannerModal(state),
                  icon: const Icon(Icons.barcode_reader, size: 17),
                  label: const Text('مسح كود سريع'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showShiftSummaryDialog(state),
                  icon: const Icon(Icons.summarize_outlined, size: 17),
                  label: const Text('تقرير الوردية'),
                ),
                ElevatedButton.icon(
                  onPressed: () => _openRxVerifyModal(state),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                  label: const Text('صرف وصفة QR'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => _onSearchChanged(state, v),
          onSubmitted: (v) {
            final term = v.trim().toLowerCase();
            if (term.isEmpty) return;
            final exact = state.inventory.where((m) =>
                (m['barcode'] ?? '').toString().toLowerCase() == term ||
                (m['name_ar'] ?? '').toString().toLowerCase() == term ||
                (m['name_en'] ?? '').toString().toLowerCase() == term);
            if (exact.length == 1) {
              _handleAddItem(state, exact.first);
              _searchCtrl.clear();
              setState(() {});
            }
          },
          decoration: InputDecoration(
            hintText: 'ابحث بالاسم العربي/الإنجليزي، المادة العلمية، أو امسح الباركود + Enter...',
            prefixIcon: const Icon(Icons.qr_code_2_rounded, color: TiryakColors.emerald),
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _searchCtrl.clear()))
                : null,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final cat = _categories[i];
              return ChoiceChip(
                label: Text(cat, style: const TextStyle(fontSize: 11.5)),
                selected: _selectedCat == cat,
                onSelected: (_) => setState(() => _selectedCat = cat),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('لا توجد أصناف مطابقة للبحث في المخزون'))
              : GridView.builder(
                  padding: EdgeInsets.only(bottom: isWide ? 16 : 90),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: isWide ? 255 : 200,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: isWide ? 1.15 : 0.92,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final m = filtered[i];
                    final stock = (m['stock_quantity'] as num?)?.toInt() ?? 0;
                    final unit = (m['unit_price'] as num?)?.toDouble() ?? 0;
                    final disc = (m['discount_percent'] as num?)?.toDouble() ?? 0;
                    final finalPrice = (unit * (1 - disc / 100)).round();
                    final inCartQty = state.posCart[m['medicine_id'].toString()]?['qty'] as int? ?? 0;
                    final isCold = m['requires_cold_chain'] == true;
                    final isCompromised = isCold && m['batch_thermal_status'] == 'COMPROMISED';

                    return Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: inCartQty > 0
                              ? TiryakColors.emerald
                              : (isCompromised ? TiryakColors.danger : TiryakColors.lightBorder),
                          width: inCartQty > 0 ? 2 : 1,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _handleAddItem(state, m),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (isCold)
                                    Icon(Icons.ac_unit_rounded,
                                        size: 16, color: isCompromised ? TiryakColors.danger : TiryakColors.cyan),
                                  if (m['requires_prescription'] == true)
                                    const Padding(
                                      padding: EdgeInsets.only(right: 4),
                                      child: Icon(Icons.assignment_outlined, size: 15, color: TiryakColors.gold),
                                    ),
                                  const Spacer(),
                                  if (inCartQty > 0)
                                    CircleAvatar(
                                      radius: 11,
                                      backgroundColor: TiryakColors.emerald,
                                      child: Text('$inCartQty',
                                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text('${m['name_ar']}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              Text('${m['scientific_name'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, color: TiryakColors.lightMuted)),
                              const Spacer(),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                      '$finalPrice ر.ي',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald, fontSize: 13.5),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      isCompromised ? 'معزول!' : 'متبقي: $stock',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: (isCompromised || stock <= 5) ? TiryakColors.danger : TiryakColors.lightMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );

    if (isWide) {
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 7, child: catalogSection),
            const SizedBox(width: 14),
            SizedBox(width: 370, child: _buildReceiptPanel(state)),
          ],
        ),
      );
    }

    return Stack(
      children: [
        Padding(padding: const EdgeInsets.all(14), child: catalogSection),
        if (state.posCart.isNotEmpty)
          Positioned(
            left: 14,
            right: 14,
            bottom: 12,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => Padding(
                  padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
                  child: SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.78,
                    child: _buildReceiptPanel(state, isSheet: true),
                  ),
                ),
              ),
              icon: const Icon(Icons.receipt_long_rounded),
              label: Text(
                'عرض الفاتورة والدفع (${state.posTotalUnits} عبوة • ${state.posSubtotal.toStringAsFixed(0)} ر.ي)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }
}

class _ShiftRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? highlight;
  const _ShiftRow(this.label, this.value, {this.highlight});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(value, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: highlight)),
        ],
      ),
    );
  }
}
