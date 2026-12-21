import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

class DiscoverMapTab extends StatefulWidget {
  final VoidCallback onRequireAuth;
  final VoidCallback onOrderCompleted;
  final VoidCallback onBackHome;
  final VoidCallback onOpenUrgentRequest;
  final void Function(String medicineName, String? pharmacyId) onOpenAvailabilityInquiry;

  const DiscoverMapTab({
    super.key,
    required this.onRequireAuth,
    required this.onOrderCompleted,
    required this.onBackHome,
    required this.onOpenUrgentRequest,
    required this.onOpenAvailabilityInquiry,
  });

  @override
  State<DiscoverMapTab> createState() => _DiscoverMapTabState();
}

class _DiscoverMapTabState extends State<DiscoverMapTab> {
  final _searchCtrl = TextEditingController();
  bool _showMap = false;
  bool _showFilters = false;
  String _sortBy = 'smart';

  @override
  void initState() {
    super.initState();
    final q = context.read<PatientState>().searchQuery;
    if (q.isNotEmpty) _searchCtrl.text = q;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openOrderSheet(Map<String, dynamic> offer) async {
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();
    if (!api.isAuthenticated) {
      widget.onRequireAuth();
      return;
    }

    Map<String, dynamic>? safety;
    try {
      safety = Map<String, dynamic>.from(
        await api.post('/safety/check', {'medicineIds': [offer['medicineId']]}),
      );
    } catch (_) {}

    if (!mounted) return;
    final selectedCity = state.selectedGov == 'الكل' ? (offer['governorate'] ?? 'صنعاء') : state.selectedGov;
    final addrCtrl = TextEditingController(text: '$selectedCity - عنوان التسليم');
    final payRefCtrl = TextEditingController();
    final addrFocus = FocusNode();
    final payRefFocus = FocusNode();
    final criticalKey = GlobalKey();
    final payRefKey = GlobalKey();
    final receiptKey = GlobalKey();
    final addrKey = GlobalKey();
    Set<String> missingFields = {};
    final picker = ImagePicker();
    int qty = 1;
    String serviceType = 'HOME_DELIVERY';
    String paymentMethod = 'CASH_ON_DELIVERY';
    String? receiptName;
    String? receiptB64;
    bool confirmCriticalOverride = false;
    bool busy = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final warnings = (safety?['warnings'] as List?) ?? [];
          final maxQty = ((offer['stockQuantity'] ?? 1) as num).toInt().clamp(1, 99);
          return Container(
            decoration: BoxDecoration(
              color: isDark ? TiryakColors.darkSurface : Colors.white,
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
                      Expanded(
                        child: Text('طلب: ${offer['nameAr']}',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  Text('${offer['pharmacyName']} • ${offer['governorate']}',
                      style: const TextStyle(color: TiryakColors.lightMuted, fontSize: 13)),
                  const SizedBox(height: 12),

                  if (warnings.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: TiryakColors.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: TiryakColors.danger),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, color: TiryakColors.danger),
                              SizedBox(width: 6),
                              Text('تنبيه تداخل دوائي / حساسية!',
                                  style: TextStyle(color: TiryakColors.danger, fontWeight: FontWeight.bold)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ...warnings.map((w) => Text('• ${w['message']}', style: const TextStyle(fontSize: 12.5))),
                          if (safety?['hasCritical'] == true) ...[
                            const SizedBox(height: 6),
                            TiryakRequiredSection(
                              key: criticalKey,
                              hasError: missingFields.contains('critical'),
                              errorText: 'يرجى تأكيد الإقرار بمراجعة الطبيب بسبب التحذير الحرج',
                              child: CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                value: confirmCriticalOverride,
                                onChanged: (v) => setModalState(() {
                                  confirmCriticalOverride = v == true;
                                  if (confirmCriticalOverride) missingFields.remove('critical');
                                }),
                                title: const Text(
                                  'أقر بمراجعة الطبيب وأتحمل مسؤولية الطلب رغم التحذير الحرج',
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                  Row(
                    children: [
                      const Text('الكمية المطلوبة:', style: TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      IconButton(
                        onPressed: qty > 1 ? () => setModalState(() => qty--) : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text('$qty', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      IconButton(
                        onPressed: qty < maxQty ? () => setModalState(() => qty++) : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('طريقة التسليم (إلزامي)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'HOME_DELIVERY', label: Text('مع التوصيل (+500 ر.ي)')),
                      ButtonSegment(value: 'PICKUP', label: Text('بدون توصيل (استلام)')),
                    ],
                    selected: {serviceType},
                    onSelectionChanged: (s) => setModalState(() => serviceType = s.first),
                  ),
                  const SizedBox(height: 10),
                  const Text('طريقة الدفع الرسمية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('كاش وقت الاستلام', style: TextStyle(fontSize: 11.5)),
                        selected: paymentMethod == 'CASH_ON_DELIVERY',
                        onSelected: (_) => setModalState(() => paymentMethod = 'CASH_ON_DELIVERY'),
                      ),
                      ChoiceChip(
                        label: const Text('إيداع إلى حساب', style: TextStyle(fontSize: 11.5)),
                        selected: paymentMethod == 'BANK_DEPOSIT',
                        onSelected: (_) => setModalState(() => paymentMethod = 'BANK_DEPOSIT'),
                      ),
                      ChoiceChip(
                        label: const Text('حوالة مالية', style: TextStyle(fontSize: 11.5)),
                        selected: paymentMethod == 'MONEY_TRANSFER',
                        onSelected: (_) => setModalState(() => paymentMethod = 'MONEY_TRANSFER'),
                      ),
                      ChoiceChip(
                        label: const Text('محفظة ترياق', style: TextStyle(fontSize: 11.5)),
                        selected: paymentMethod == 'WALLET',
                        onSelected: (_) => setModalState(() => paymentMethod = 'WALLET'),
                      ),
                    ],
                  ),
                  if (paymentMethod == 'BANK_DEPOSIT' || paymentMethod == 'MONEY_TRANSFER') ...[
                    const SizedBox(height: 10),
                    Builder(builder: (_) {
                      final pharm = state.pharmacies.firstWhere(
                        (p) => p['id'].toString() == offer['pharmacyId']?.toString(),
                        orElse: () => <String, dynamic>{},
                      );
                      final bankName = (pharm['bank_name'] ?? offer['bankName'] ?? 'بنك الكريمي / الصرافة').toString();
                      final accName = (pharm['bank_account_name'] ?? offer['bankAccountName'] ?? offer['pharmacyName'] ?? '').toString();
                      final accNo = (pharm['bank_account_number'] ?? offer['bankAccountNumber'] ?? '').toString();
                      final recName = (pharm['transfer_receiver_name'] ?? offer['transferReceiverName'] ?? accName).toString();
                      final recPhone = (pharm['transfer_receiver_phone'] ?? offer['transferReceiverPhone'] ?? offer['pharmacyPhone'] ?? '').toString();
                      final copyVal = paymentMethod == 'BANK_DEPOSIT' ? accNo : recPhone;
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: TiryakColors.cyan.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: TiryakColors.cyan.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              paymentMethod == 'BANK_DEPOSIT'
                                  ? 'بيانات حساب الصيدلية للإيداع:'
                                  : 'بيانات مستلم الحوالة المالية:',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: TiryakColors.cyan),
                            ),
                            const SizedBox(height: 4),
                            if (paymentMethod == 'BANK_DEPOSIT') ...[
                              Text('اسم الحساب: $accName', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              Text('البنك: $bankName • رقم الحساب: $accNo',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                            ] else ...[
                              Text('المستلم: $recName ($bankName)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              Text('هاتف الاستلام: $recPhone',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                            ],
                            if (copyVal.isNotEmpty)
                              TextButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: copyVal));
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(content: Text('تم نسخ: $copyVal'), duration: const Duration(seconds: 2)),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded, size: 15),
                                label: Text(paymentMethod == 'BANK_DEPOSIT' ? 'نسخ رقم الحساب' : 'نسخ رقم المستلم'),
                              ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    TextField(
                      key: payRefKey,
                      focusNode: payRefFocus,
                      controller: payRefCtrl,
                      onChanged: (_) => setModalState(() => missingFields.remove('payRef')),
                      decoration: TiryakFormValidator.withError(
                        InputDecoration(
                          labelText: paymentMethod == 'BANK_DEPOSIT'
                              ? 'رقم سند الإيداع / المرجع *'
                              : 'رقم الحوالة / المرسل *',
                          isDense: true,
                        ),
                        hasError: missingFields.contains('payRef'),
                        errorText: 'يرجى إدخال رقم السند أو الحوالة',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TiryakRequiredSection(
                      key: receiptKey,
                      hasError: missingFields.contains('receipt'),
                      errorText: 'مطلوب تصوير أو إرفاق صورة سند الإيداع / الحوالة',
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final f = await picker.pickImage(source: ImageSource.camera, maxWidth: 1000, imageQuality: 80);
                                if (f == null) return;
                                final bytes = await f.readAsBytes();
                                setModalState(() {
                                  receiptName = f.name;
                                  receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                                  missingFields.remove('receipt');
                                });
                              },
                              icon: const Icon(Icons.camera_alt_outlined, size: 16),
                              label: const Text('تصوير السند', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                                if (f == null) return;
                                final bytes = await f.readAsBytes();
                                setModalState(() {
                                  receiptName = f.name;
                                  receiptB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                                  missingFields.remove('receipt');
                                });
                              },
                              icon: const Icon(Icons.upload_file_rounded, size: 16),
                              label: const Text('إرفاق السند', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (receiptName != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: TiryakStatusBadge(
                          label: 'سند مرفق: $receiptName',
                          color: TiryakColors.success,
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                  ],
                  if (paymentMethod == 'WALLET' && state.wallet != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'رصيد المحفظة المتاح: ${state.wallet!['available_balance'] ?? 0} ر.ي',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: TiryakColors.emerald),
                      ),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    key: addrKey,
                    focusNode: addrFocus,
                    controller: addrCtrl,
                    onChanged: (_) => setModalState(() => missingFields.remove('address')),
                    decoration: TiryakFormValidator.withError(
                      InputDecoration(
                        labelText: serviceType == 'PICKUP' ? 'ملاحظات الحجز / وقت الاستلام' : 'عنوان التسليم التفصيلي *',
                      ),
                      hasError: missingFields.contains('address'),
                      errorText: 'يرجى إدخال عنوان التسليم التفصيلي',
                    ),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            final isTransfer = paymentMethod == 'BANK_DEPOSIT' || paymentMethod == 'MONEY_TRANSFER';
                            final totalOrder = (((offer['finalPrice'] ?? 0) * qty) + (serviceType == 'HOME_DELIVERY' ? 500 : 0)).toDouble();
                            final walletBal = ((state.wallet?['available_balance']) as num?)?.toDouble() ?? 0;

                            final ok = TiryakFormValidator.validateAndFocus(
                              ctx,
                              onMissingIds: (ids) => setModalState(() => missingFields = ids),
                              checks: [
                                if (safety?['hasCritical'] == true)
                                  TiryakFieldCheck(
                                    id: 'critical',
                                    label: 'تأكيد إقرار مراجعة الطبيب',
                                    isMissing: !confirmCriticalOverride,
                                    key: criticalKey,
                                  ),
                                if (isTransfer) ...[
                                  TiryakFieldCheck(
                                    id: 'payRef',
                                    label: paymentMethod == 'BANK_DEPOSIT' ? 'رقم سند الإيداع / المرجع' : 'رقم الحوالة / المرسل',
                                    isMissing: payRefCtrl.text.trim().isEmpty,
                                    focusNode: payRefFocus,
                                    key: payRefKey,
                                  ),
                                  TiryakFieldCheck(
                                    id: 'receipt',
                                    label: 'صورة سند الإيداع / الحوالة',
                                    isMissing: receiptB64 == null || receiptB64!.isEmpty,
                                    key: receiptKey,
                                  ),
                                ],
                                if (serviceType == 'HOME_DELIVERY')
                                  TiryakFieldCheck(
                                    id: 'address',
                                    label: 'عنوان التسليم التفصيلي',
                                    isMissing: addrCtrl.text.trim().isEmpty,
                                    focusNode: addrFocus,
                                    key: addrKey,
                                  ),
                              ],
                            );
                            if (!ok) return;

                            if (paymentMethod == 'WALLET' && walletBal < totalOrder) {
                              TiryakFormValidator.showBanner(
                                ctx,
                                'رصيد المحفظة الحالي (${walletBal.round()} ر.ي) غير كافٍ للطلب (${totalOrder.round()} ر.ي).',
                              );
                              return;
                            }

                            final messenger = ScaffoldMessenger.of(context);
                            setModalState(() => busy = true);
                            try {
                              final sentOnline = await state.submitOrderOrQueue({
                                'pharmacyId': offer['pharmacyId'],
                                'items': [
                                  {'medicineId': offer['medicineId'], 'quantity': qty}
                                ],
                                'deliveryAddress': addrCtrl.text.trim(),
                                'governorate': selectedCity,
                                'serviceType': serviceType,
                                'paymentMethod': paymentMethod,
                                'paymentReference': payRefCtrl.text.trim(),
                                'paymentReceiptImageUrl': receiptB64 ?? '',
                                'confirmCriticalOverride': confirmCriticalOverride,
                              });
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              widget.onOrderCompleted();
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(sentOnline
                                      ? 'تم إرسال الطلب إلى ${offer['pharmacyName']} وتوليد تذكرة QR!'
                                      : 'تم حفظ الطلب محلياً وسيتم إرساله تلقائياً فور عودة الإنترنت!'),
                                  backgroundColor: sentOnline ? TiryakColors.success : TiryakColors.warning,
                                ),
                              );
                            } catch (e) {
                              setModalState(() => busy = false);
                              if (!ctx.mounted) return;
                              TiryakFormValidator.showBanner(ctx, e.toString());
                            }
                          },
                    child: Text(busy
                        ? 'جاري تأكيد الطلب...'
                        : 'إرسال الطلب للصيدلية (${(((offer['finalPrice'] ?? 0) * qty) + (serviceType == 'HOME_DELIVERY' ? 500 : 0))} ر.ي)'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    addrCtrl.dispose();
    payRefCtrl.dispose();
    addrFocus.dispose();
    payRefFocus.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final offers = state.inventoryOffers;
    final alts = state.similarAlternatives;

    if (state.searchQuery.isNotEmpty &&
        _searchCtrl.text != state.searchQuery &&
        !FocusScope.of(context).hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchCtrl.text != state.searchQuery) {
          _searchCtrl.text = state.searchQuery;
        }
      });
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'رجوع للرئيسية',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: widget.onBackHome,
              ),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'ابحث عن دواء، مادة علمية، أو صيدلية...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              state.refreshOffers(search: '');
                            },
                          )
                        : null,
                  ),
                  onSubmitted: (v) => state.refreshOffers(search: v),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: _showMap ? 'عرض القائمة' : 'عرض خريطة الصيدليات',
                icon: Icon(_showMap ? Icons.list_alt_rounded : Icons.map_rounded),
                onPressed: () => setState(() => _showMap = !_showMap),
              ),
            ],
          ),
        ),

        // Compact Filter Toggle Bar (Hidden by default; auto-hides immediately after user selects!)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => setState(() => _showFilters = !_showFilters),
                  icon: Icon(_showFilters ? Icons.filter_list_off_rounded : Icons.tune_rounded, size: 18),
                  label: Text(
                    state.selectedCategory == 'الكل' && state.selectedGov == 'الكل'
                        ? 'تصنيفات الدواء والمحافظات'
                        : '${state.selectedCategory} • ${state.selectedGov}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => widget.onOpenAvailabilityInquiry(_searchCtrl.text.trim(), null),
                icon: const Icon(Icons.fact_check_outlined, size: 17, color: TiryakColors.cyan),
                label: const Text('استفسار توفر', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        if (_showFilters)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 6, 14, 4),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark ? TiryakColors.darkSurface : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: PatientState.allCities.contains(state.selectedGov) ? state.selectedGov : 'الكل',
                  isDense: true,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'المحافظة (لتحديد الأقرب)',
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  items: PatientState.allCities
                      .map((g) => DropdownMenuItem(value: g, child: Text(g, style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _showFilters = false);
                      state.refreshOffers(gov: v, sortBy: _sortBy);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      label: Text(state.onlySelectedGov ? 'داخل محافظتي فقط' : 'كل المحافظات (الأقرب أولاً)',
                          style: const TextStyle(fontSize: 11.5)),
                      selected: state.onlySelectedGov,
                      onSelected: (v) {
                        setState(() => _showFilters = false);
                        state.refreshOffers(onlyCity: v, sortBy: _sortBy);
                      },
                    ),
                    PopupMenuButton<String>(
                      initialValue: _sortBy,
                      onSelected: (v) {
                        setState(() {
                          _sortBy = v;
                          _showFilters = false;
                        });
                        state.refreshOffers(sortBy: v);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'smart', child: Text('الأقرب والأنسب سعراً')),
                        PopupMenuItem(value: 'distance', child: Text('الأقرب لمدينتك')),
                        PopupMenuItem(value: 'price', child: Text('الأقل سعراً')),
                      ],
                      child: Chip(
                        avatar: const Icon(Icons.sort_rounded, size: 16),
                        label: Text(
                          _sortBy == 'smart' ? 'ترتيب: الذكي' : (_sortBy == 'distance' ? 'ترتيب: الأقرب' : 'ترتيب: الأقل سعراً'),
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('اختر تصنيف الدواء:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: PatientState.categories.map((c) {
                    return ChoiceChip(
                      label: Text(c, style: const TextStyle(fontSize: 11.5)),
                      selected: state.selectedCategory == c,
                      onSelected: (_) {
                        setState(() => _showFilters = false);
                        state.refreshOffers(category: c, sortBy: _sortBy);
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),

        Expanded(
          child: _showMap
              ? _RealYemenPharmacyMap(pharmacies: state.pharmacies)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 96),
                  children: [
                    if (alts.isNotEmpty) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: TiryakColors.cyan.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: TiryakColors.cyan.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.swap_horiz_rounded, color: TiryakColors.cyan, size: 20),
                                SizedBox(width: 6),
                                Text('أدوية مشابهة وبدائل مقترحة بنفس الفعالية:',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: alts
                                  .map((alt) => ActionChip(
                                        avatar: const Icon(Icons.medication_outlined, size: 16),
                                        label: Text('${alt['name_ar']} (${alt['scientific_name']})',
                                            style: const TextStyle(fontSize: 11.5)),
                                        onPressed: () {
                                          _searchCtrl.text = '${alt['name_ar']}';
                                          state.refreshOffers(search: '${alt['name_ar']}');
                                        },
                                      ))
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (offers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                        child: Column(
                          children: [
                            const Icon(Icons.search_off_rounded, size: 52, color: TiryakColors.lightMuted),
                            const SizedBox(height: 10),
                            const Text(
                              'لم نعثر على هذا الدواء متوفراً حالياً بهذا البحث.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'يمكنك إزالة فلتر المدينة أو إرسال طلب بحث عاجل ليصل لجميع الصيدليات المعتمدة.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted),
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                OutlinedButton(
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    state.refreshOffers(gov: 'الكل', search: '', category: 'الكل', onlyCity: false);
                                  },
                                  child: const Text('عرض كل الأدوية'),
                                ),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
                                  onPressed: widget.onOpenUrgentRequest,
                                  icon: const Icon(Icons.campaign_rounded, size: 18),
                                  label: const Text('طلب توفير عاجل'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Builder(builder: (context) {
                        final availOffers = offers.where((o) => o['isAvailable'] == true).toList();
                        Map<String, dynamic>? nearestOffer;
                        Map<String, dynamic>? cheapestOffer;
                        if (availOffers.isNotEmpty) {
                          nearestOffer = availOffers.reduce((a, b) =>
                              ((a['distanceKm'] as num?) ?? 99999) <= ((b['distanceKm'] as num?) ?? 99999) ? a : b);
                          cheapestOffer = availOffers.reduce((a, b) =>
                              ((a['finalPrice'] as num?) ?? 99999999) <= ((b['finalPrice'] as num?) ?? 99999999) ? a : b);
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (nearestOffer != null && cheapestOffer != null)
                              Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: TiryakColors.emerald.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.3)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.auto_awesome_rounded, color: TiryakColors.emerald, size: 18),
                                        SizedBox(width: 6),
                                        Text('اقتراحات ترياق لك (اختر الأنسب واضغط للطلب مباشرة):',
                                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        ActionChip(
                                          avatar: const Icon(Icons.near_me_rounded, size: 16, color: TiryakColors.cyan),
                                          label: Text(
                                            'الأقرب: ${nearestOffer['pharmacyName']} (${nearestOffer['distanceKm'] ?? '--'} كم • ${nearestOffer['finalPrice']} ر.ي)',
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                          ),
                                          onPressed: () => _openOrderSheet(nearestOffer!),
                                        ),
                                        ActionChip(
                                          avatar: const Icon(Icons.savings_outlined, size: 16, color: TiryakColors.success),
                                          label: Text(
                                            'الأقل سعراً: ${cheapestOffer['pharmacyName']} (${cheapestOffer['finalPrice']} ر.ي)',
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                          ),
                                          onPressed: () => _openOrderSheet(cheapestOffer!),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ...offers.map((o) {
                              final avail = o['isAvailable'] == true;
                              final safeCold = o['thermalStatus'] != 'COMPROMISED';
                              final isNearest = nearestOffer != null && o['id'] == nearestOffer['id'];
                              final isCheapest = cheapestOffer != null && o['id'] == cheapestOffer['id'];
                              return Card(
                                margin: const EdgeInsets.only(bottom: 12),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          TiryakMedicineImage(
                                            requiresColdChain: o['requiresColdChain'] == true,
                                            size: 58,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text('${o['nameAr']}',
                                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                                    ),
                                                    if (o['category'] != null)
                                                      TiryakStatusBadge(
                                                        label: '${o['category']}',
                                                        color: TiryakColors.emerald,
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  'المادة العلمية: ${o['scientificName'] ?? ''} • ${o['pharmacyName']} (${o['governorate']})',
                                                  style: const TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          if (isNearest)
                                            const TiryakStatusBadge(
                                              label: 'الأقرب لك',
                                              color: TiryakColors.cyan,
                                              icon: Icons.near_me_rounded,
                                            ),
                                          if (isCheapest)
                                            const TiryakStatusBadge(
                                              label: 'الأقل سعراً',
                                              color: TiryakColors.success,
                                              icon: Icons.savings_outlined,
                                            ),
                                          if (o['distanceKm'] != null)
                                            TiryakStatusBadge(
                                              label: 'يبعد ${o['distanceKm']} كم عن مدينتك',
                                              color: TiryakColors.cyan,
                                              icon: Icons.location_on_outlined,
                                            ),
                                          if (o['requiresColdChain'] == true)
                                            TiryakStatusBadge(
                                              label: safeCold ? 'حفظ بارد سليم' : 'قيد المراجعة الحرارية',
                                              color: safeCold ? TiryakColors.success : TiryakColors.danger,
                                              icon: Icons.ac_unit_rounded,
                                            ),
                                          if (o['requiresPrescription'] == true)
                                            const TiryakStatusBadge(label: 'يتطلب وصفة طبية', color: TiryakColors.gold),
                                        ],
                                      ),
                                      const Divider(height: 16),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('${o['finalPrice']} ر.ي',
                                                    style: const TextStyle(
                                                        fontSize: 16, fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                                                Text('المتوفر بالصيدلية: ${o['stockQuantity']} عبوة',
                                                    style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
                                              ],
                                            ),
                                          ),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              TextButton(
                                                onPressed: () => widget.onOpenAvailabilityInquiry(
                                                  '${o['nameAr']}',
                                                  o['pharmacyId']?.toString(),
                                                ),
                                                child: const Text('تأكد من التوفر', style: TextStyle(fontSize: 11.5)),
                                              ),
                                              OutlinedButton.icon(
                                                onPressed: avail
                                                    ? () {
                                                        state.addToCart(o);
                                                        ScaffoldMessenger.of(context).showSnackBar(
                                                          SnackBar(
                                                            duration: const Duration(seconds: 2),
                                                            content: Text('أُضيف ${o['nameAr']} إلى سلة المشتريات'),
                                                          ),
                                                        );
                                                      }
                                                    : null,
                                                icon: const Icon(Icons.add_shopping_cart_rounded, size: 17),
                                                label: Text(state.qtyInCart(o['pharmacyId'], o['medicineId']) > 0
                                                    ? 'بالسلة (${state.qtyInCart(o['pharmacyId'], o['medicineId'])})'
                                                    : 'للسلة'),
                                              ),
                                              ElevatedButton(
                                                onPressed: avail ? () => _openOrderSheet(o) : null,
                                                child: Text(avail ? 'اطلب' : 'نفذ'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        );
                      }),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _RealYemenPharmacyMap extends StatelessWidget {
  final List<Map<String, dynamic>> pharmacies;
  const _RealYemenPharmacyMap({required this.pharmacies});

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      options: const MapOptions(
        initialCenter: LatLng(14.6, 44.8),
        initialZoom: 6.3,
        interactionOptions: InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
          userAgentPackageName: 'com.tiryak.patient',
        ),
        MarkerLayer(
          markers: pharmacies
              .where((p) => p['latitude'] != null && p['longitude'] != null)
              .map((p) => Marker(
                    point: LatLng((p['latitude'] as num).toDouble(), (p['longitude'] as num).toDouble()),
                    width: 150,
                    height: 60,
                    child: GestureDetector(
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Row(
                              children: [
                                const Icon(Icons.local_pharmacy_rounded, color: TiryakColors.emerald),
                                const SizedBox(width: 8),
                                Expanded(child: Text('${p['name']}', style: const TextStyle(fontSize: 16))),
                              ],
                            ),
                            content: Text(
                              'المحافظة: ${p['governorate'] ?? 'غير محدد'}\nالعنوان: ${p['address'] ?? 'فرع معتمد'}',
                              style: const TextStyle(height: 1.5),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
                            ],
                          ),
                        );
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: TiryakColors.emerald,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${p['name']}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const Icon(Icons.location_on, color: TiryakColors.danger, size: 26),
                        ],
                      ),
                    ),
                  ))
              .toList(),
        ),
      ],
    );
  }
}

/// Cross-platform Vision Scanner Sheet (Camera + File Picker + Text Fallback)
class VisionScannerSheet extends StatefulWidget {
  final void Function(String queryName) onSelectMedicineName;
  const VisionScannerSheet({super.key, required this.onSelectMedicineName});

  @override
  State<VisionScannerSheet> createState() => _VisionScannerSheetState();
}

class _VisionScannerSheetState extends State<VisionScannerSheet> {
  final _hintCtrl = TextEditingController();
  final _picker = ImagePicker();
  bool _scanning = false;
  String _extracted = '';
  List<Map<String, dynamic>> _matches = [];

  @override
  void dispose() {
    _hintCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanImage(ImageSource src) async {
    setState(() => _scanning = true);
    try {
      final file = await _picker.pickImage(source: src, maxWidth: 1200, imageQuality: 85);
      if (file == null) {
        setState(() => _scanning = false);
        return;
      }
      final bytes = await file.readAsBytes();
      final b64 = base64Encode(bytes);
      await _sendToVision(b64, _hintCtrl.text.trim());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح الصورة: $e')));
      }
      setState(() => _scanning = false);
    }
  }

  Future<void> _sendToVision(String b64, String hint) async {
    final api = context.read<TiryakApiClient>();
    setState(() => _scanning = true);
    try {
      final res = await api.post('/ai/scan-image', {
        'imageBase64': b64,
        'hintText': hint,
      });
      setState(() {
        _extracted = (res['extractedText'] ?? '').toString();
        _matches = List<Map<String, dynamic>>.from(res['matchedMedicines'] ?? []);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
                const Expanded(
                  child: Text('التعرف على الدواء بالصورة أو الاسم',
                      style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const Text('صوّر علبة الدواء أو اكتب جزءاً من الاسم الظاهر عليها لعرض المتوفر والبدائل فوراً.',
                style: TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _scanning ? null : () => _scanImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: const Text('تصوير بالكاميرا'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _scanning ? null : () => _scanImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_rounded),
                    label: const Text('اختيار صورة'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _hintCtrl,
                    decoration: const InputDecoration(hintText: 'أو اكتب أي كلمة من العلبة (مثال: Panadol)...'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _scanning ? null : () => _sendToVision('', _hintCtrl.text.trim()),
                  icon: const Icon(Icons.search_rounded),
                ),
              ],
            ),
            if (_scanning) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
            if (_extracted.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('النص المقروء: $_extracted', style: const TextStyle(fontSize: 12)),
            ],
            if (_matches.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('الأدوية المطابقة في ترياق:', style: TextStyle(fontWeight: FontWeight.bold)),
              ..._matches.map((m) => ListTile(
                    leading: const Icon(Icons.medication_rounded, color: TiryakColors.emerald),
                    title: Text('${m['name_ar']}'),
                    subtitle: Text('${m['name_en']} • ${m['scientific_name']}'),
                    trailing: const Icon(Icons.arrow_forward_rounded),
                    onTap: () {
                      Navigator.pop(context);
                      widget.onSelectMedicineName(m['name_ar'].toString());
                    },
                  )),
            ],
          ],
        ),
      ),
    );
  }
}
