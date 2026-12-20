import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

/// Chefaa-style Shopping Cart Sheet with +/-, Savings Summary, Delivery/Pickup Mode & Multi-Pharmacy Checkout
class CartSheet extends StatefulWidget {
  final VoidCallback onRequireAuth;
  final VoidCallback onOrderCompleted;

  const CartSheet({super.key, required this.onRequireAuth, required this.onOrderCompleted});

  @override
  State<CartSheet> createState() => _CartSheetState();
}

class _CartSheetState extends State<CartSheet> {
  final _addressCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _payRefCtrl = TextEditingController();
  final _addressFocus = FocusNode();
  final _payRefFocus = FocusNode();
  final _addressKey = GlobalKey();
  final _payRefKey = GlobalKey();
  final _receiptKey = GlobalKey();
  Set<String> _missingFields = {};
  final _picker = ImagePicker();
  String _serviceType = 'HOME_DELIVERY';
  String _paymentMethod = 'CASH_ON_DELIVERY';
  String? _receiptName;
  String? _receiptB64;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<PatientState>();
    final city = state.selectedGov == 'الكل' ? 'صنعاء' : state.selectedGov;
    _addressCtrl.text = '$city - العنوان التفصيلي للتوصيل';
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    _payRefCtrl.dispose();
    _addressFocus.dispose();
    _payRefFocus.dispose();
    super.dispose();
  }

  Future<void> _checkout() async {
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();
    if (!api.isAuthenticated) {
      Navigator.pop(context);
      widget.onRequireAuth();
      return;
    }
    if (state.cartItems.isEmpty) return;

    final isTransfer = _paymentMethod == 'BANK_DEPOSIT' || _paymentMethod == 'MONEY_TRANSFER';
    final deliveryFee = _serviceType == 'HOME_DELIVERY' ? 500 : 0;
    final grandTotal = state.cartSubtotal + deliveryFee;
    final walletBal = ((state.wallet?['available_balance']) as num?)?.toDouble() ?? 0;

    final ok = TiryakFormValidator.validateAndFocus(
      context,
      onMissingIds: (ids) => setState(() => _missingFields = ids),
      checks: [
        if (_serviceType == 'HOME_DELIVERY')
          TiryakFieldCheck(
            id: 'address',
            label: 'عنوان التوصيل التفصيلي',
            isMissing: _addressCtrl.text.trim().isEmpty,
            focusNode: _addressFocus,
            key: _addressKey,
          ),
        if (isTransfer) ...[
          TiryakFieldCheck(
            id: 'payRef',
            label: _paymentMethod == 'BANK_DEPOSIT' ? 'رقم سند الإيداع / المرجع' : 'رقم الحوالة / المرسل',
            isMissing: _payRefCtrl.text.trim().isEmpty,
            focusNode: _payRefFocus,
            key: _payRefKey,
          ),
          TiryakFieldCheck(
            id: 'receipt',
            label: 'صورة سند الإيداع / الحوالة',
            isMissing: _receiptB64 == null || _receiptB64!.isEmpty,
            key: _receiptKey,
          ),
        ],
      ],
    );
    if (!ok) return;

    if (_paymentMethod == 'WALLET' && walletBal < grandTotal) {
      TiryakFormValidator.showBanner(
        context,
        'رصيد المحفظة الحالي (${walletBal.round()} ر.ي) غير كافٍ لإتمام الشراء (${grandTotal.round()} ر.ي).',
      );
      return;
    }

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final online = await state.checkoutCart(
        serviceType: _serviceType,
        deliveryAddress: _addressCtrl.text.trim().isEmpty ? 'استلام من الصيدلية' : _addressCtrl.text.trim(),
        paymentMethod: _paymentMethod,
        paymentReference: _payRefCtrl.text.trim(),
        paymentReceiptImageUrl: _receiptB64 ?? '',
        notes: _notesCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.pop(context);
      widget.onOrderCompleted();
      messenger.showSnackBar(
        SnackBar(
          content: Text(online
              ? 'تم تأكيد طلب السلة بنجاح وتوليد تذكرة استلام (QR)!'
              : 'تم حفظ طلب السلة محلياً وسيتم إرساله تلقائياً فور عودة الإنترنت!'),
          backgroundColor: online ? TiryakColors.success : TiryakColors.warning,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        TiryakFormValidator.showBanner(context, '$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = state.cartItems;
    final deliveryFee = (_serviceType == 'HOME_DELIVERY' && items.isNotEmpty) ? 500 : 0;
    final grandTotal = state.cartSubtotal + deliveryFee;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              const Icon(Icons.shopping_cart_outlined, color: TiryakColors.emerald),
              const SizedBox(width: 8),
              Expanded(
                child: Text('سلة المشتريات (${state.cartCount} أصناف)',
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
              ),
              if (items.isNotEmpty)
                TextButton(
                  onPressed: state.clearCart,
                  child: const Text('تفريغ', style: TextStyle(color: TiryakColors.danger)),
                ),
            ],
          ),
          const Divider(),
          if (items.isEmpty)
            const Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.remove_shopping_cart_outlined, size: 60, color: TiryakColors.lightMuted),
                    SizedBox(height: 10),
                    Text('سلة المشتريات فارغة حالياً', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    SizedBox(height: 4),
                    Text('أضف الأدوية التي تحتاجها من المتجر أو البحث وسيتم تجهيزها من أقرب صيدلية.',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted)),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: ListView(
                children: [
                  ...items.map((line) {
                    final o = line.offer;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            TiryakMedicineImage(requiresColdChain: o['requiresColdChain'] == true, size: 62),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${o['nameAr']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                  Text('${o['pharmacyName']} • ${o['governorate']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
                                  const SizedBox(height: 4),
                                  Text('${line.finalPrice.toStringAsFixed(0)} ر.ي للعبوة',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, color: TiryakColors.emerald, fontSize: 13)),
                                ],
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline, size: 22),
                                  onPressed: () => state.decrementCartItem(line.key),
                                ),
                                Text('${line.quantity}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline, size: 22, color: TiryakColors.emerald),
                                  onPressed: () => state.addToCart(o),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  const Text('طريقة الاستلام والتوصيل (إلزامي)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'HOME_DELIVERY', label: Text('مع التوصيل (+500 ر.ي)')),
                      ButtonSegment(value: 'PICKUP', label: Text('بدون توصيل (استلام)')),
                    ],
                    selected: {_serviceType},
                    onSelectionChanged: (s) => setState(() => _serviceType = s.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: _addressKey,
                    focusNode: _addressFocus,
                    controller: _addressCtrl,
                    onChanged: (_) => setState(() => _missingFields.remove('address')),
                    decoration: TiryakFormValidator.withError(
                      InputDecoration(
                        labelText: _serviceType == 'HOME_DELIVERY' ? 'عنوان التوصيل بالتفصيل *' : 'وقت وملاحظات الاستلام من الصيدلية',
                      ),
                      hasError: _missingFields.contains('address'),
                      errorText: 'يرجى إدخال عنوان التوصيل بالتفصيل',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _notesCtrl,
                    decoration: const InputDecoration(labelText: 'ملاحظات إضافية للصيدلي (اختياري)'),
                  ),
                  const SizedBox(height: 12),
                  const Text('طريقة الدفع الرسمية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        avatar: const Icon(Icons.payments_outlined, size: 16),
                        label: const Text('كاش وقت الاستلام'),
                        selected: _paymentMethod == 'CASH_ON_DELIVERY',
                        onSelected: (_) => setState(() => _paymentMethod = 'CASH_ON_DELIVERY'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.account_balance_outlined, size: 16),
                        label: const Text('إيداع إلى حساب'),
                        selected: _paymentMethod == 'BANK_DEPOSIT',
                        onSelected: (_) => setState(() => _paymentMethod = 'BANK_DEPOSIT'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                        label: const Text('حوالة مالية'),
                        selected: _paymentMethod == 'MONEY_TRANSFER',
                        onSelected: (_) => setState(() => _paymentMethod = 'MONEY_TRANSFER'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.account_balance_wallet_outlined, size: 16),
                        label: const Text('محفظة ترياق'),
                        selected: _paymentMethod == 'WALLET',
                        onSelected: (_) => setState(() => _paymentMethod = 'WALLET'),
                      ),
                    ],
                  ),
                  if (_paymentMethod == 'BANK_DEPOSIT' || _paymentMethod == 'MONEY_TRANSFER') ...[
                    const SizedBox(height: 10),
                    Builder(builder: (context) {
                      final firstPharmId = items.first.offer['pharmacyId']?.toString();
                      final pharm = state.pharmacies.firstWhere(
                        (p) => p['id'].toString() == firstPharmId,
                        orElse: () => <String, dynamic>{},
                      );
                      final bankName = (pharm['bank_name'] ?? items.first.offer['bankName'] ?? 'بنك الكريمي / الصرافة').toString();
                      final accName = (pharm['bank_account_name'] ?? items.first.offer['bankAccountName'] ?? items.first.offer['pharmacyName'] ?? '').toString();
                      final accNo = (pharm['bank_account_number'] ?? items.first.offer['bankAccountNumber'] ?? '').toString();
                      final recName = (pharm['transfer_receiver_name'] ?? items.first.offer['transferReceiverName'] ?? accName).toString();
                      final recPhone = (pharm['transfer_receiver_phone'] ?? items.first.offer['transferReceiverPhone'] ?? items.first.offer['pharmacyPhone'] ?? '').toString();
                      final copyVal = _paymentMethod == 'BANK_DEPOSIT' ? accNo : recPhone;
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: TiryakColors.cyan.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: TiryakColors.cyan.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _paymentMethod == 'BANK_DEPOSIT'
                                  ? 'بيانات حساب الصيدلية للإيداع:'
                                  : 'بيانات مستلم الحوالة المالية للصيدلية:',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: TiryakColors.cyan),
                            ),
                            const SizedBox(height: 6),
                            if (_paymentMethod == 'BANK_DEPOSIT') ...[
                              Text('اسم الحساب: $accName', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              Text('البنك / المصرف: $bankName', style: const TextStyle(fontSize: 12.5)),
                              Text('رقم الحساب: ${accNo.isNotEmpty ? accNo : 'تواصل مع الصيدلية'}',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                            ] else ...[
                              Text('اسم المستلم: $recName', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              Text('شركة الصرافة / البنك: $bankName', style: const TextStyle(fontSize: 12.5)),
                              Text('رقم الهاتف للتحويل: $recPhone',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                            ],
                            if (copyVal.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: copyVal));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('تم نسخ: $copyVal'), duration: const Duration(seconds: 2)),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded, size: 15),
                                label: Text(_paymentMethod == 'BANK_DEPOSIT' ? 'نسخ رقم الحساب' : 'نسخ رقم المستلم'),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    TextField(
                      key: _payRefKey,
                      focusNode: _payRefFocus,
                      controller: _payRefCtrl,
                      onChanged: (_) => setState(() => _missingFields.remove('payRef')),
                      decoration: TiryakFormValidator.withError(
                        InputDecoration(
                          labelText: _paymentMethod == 'BANK_DEPOSIT'
                              ? 'رقم سند الإيداع / المرجع *'
                              : 'رقم الحوالة / المرسل *',
                          prefixIcon: const Icon(Icons.receipt_outlined),
                        ),
                        hasError: _missingFields.contains('payRef'),
                        errorText: 'يرجى إدخال رقم السند أو الحوالة',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TiryakRequiredSection(
                      key: _receiptKey,
                      hasError: _missingFields.contains('receipt'),
                      errorText: 'مطلوب تصوير أو إرفاق صورة سند الإيداع / الحوالة',
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final f = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1000, imageQuality: 80);
                                if (f == null) return;
                                final bytes = await f.readAsBytes();
                                setState(() {
                                  _receiptName = f.name;
                                  _receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                                  _missingFields.remove('receipt');
                                });
                              },
                              icon: const Icon(Icons.camera_alt_outlined, size: 17),
                              label: const Text('تصوير السند', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final f = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                                if (f == null) return;
                                final bytes = await f.readAsBytes();
                                setState(() {
                                  _receiptName = f.name;
                                  _receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                                  _missingFields.remove('receipt');
                                });
                              },
                              icon: const Icon(Icons.upload_file_rounded, size: 17),
                              label: const Text('إرفاق صورة السند', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_receiptName != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: TiryakStatusBadge(
                          label: 'تم إرفاق صورة السند: $_receiptName',
                          color: TiryakColors.success,
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                  ],
                  if (_paymentMethod == 'WALLET' && state.wallet != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'رصيدك المتاح في المحفظة: ${state.wallet!['available_balance'] ?? 0} ر.ي',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: TiryakColors.emerald),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: TiryakColors.emerald.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        _SummaryLine('مجموع الأدوية:', '${state.cartSubtotal.toStringAsFixed(0)} ر.ي'),
                        if (state.cartSavings > 0)
                          _SummaryLine('إجمالي التوفير (خصومات):', '-${state.cartSavings.toStringAsFixed(0)} ر.ي',
                              color: TiryakColors.success),
                        _SummaryLine('رسوم التوصيل المبرد:', deliveryFee == 0 ? 'مجاناً' : '$deliveryFee ر.ي'),
                        const Divider(),
                        _SummaryLine('الإجمالي النهائي:', '${grandTotal.toStringAsFixed(0)} ر.ي', bold: true),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _busy ? null : _checkout,
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: Text(_busy
                    ? 'جاري تأكيد الطلب...'
                    : 'تأكيد وإتمام الشراء (${grandTotal.toStringAsFixed(0)} ر.ي)'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  final String label;
  final String val;
  final Color? color;
  final bool bold;

  const _SummaryLine(this.label, this.val, {this.color, this.bold = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: bold ? 14.5 : 12.5, fontWeight: bold ? FontWeight.bold : null)),
          Text(val,
              style: TextStyle(
                fontSize: bold ? 15.5 : 13,
                fontWeight: FontWeight.bold,
                color: color ?? (bold ? TiryakColors.emerald : null),
              )),
        ],
      ),
    );
  }
}
