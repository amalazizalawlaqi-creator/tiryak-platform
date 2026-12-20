import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';

class PharmacistMedicineFormSheet extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> globalMedicines;
  final VoidCallback onSaved;

  const PharmacistMedicineFormSheet({
    super.key,
    this.existing,
    this.globalMedicines = const [],
    required this.onSaved,
  });

  @override
  State<PharmacistMedicineFormSheet> createState() => _PharmacistMedicineFormSheetState();
}

class _PharmacistMedicineFormSheetState extends State<PharmacistMedicineFormSheet> {
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final _sciCtrl = TextEditingController();
  final _dosageCtrl = TextEditingController(text: 'أقراص');
  final _strengthCtrl = TextEditingController(text: '500 ملغ');
  final _costCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _discountCtrl = TextEditingController(text: '0');
  final _stockCtrl = TextEditingController(text: '10');
  final _expiryCtrl = TextEditingController(text: '2028-01-01');
  final _nameArFocus = FocusNode();
  final _costFocus = FocusNode();
  final _priceFocus = FocusNode();
  final _stockFocus = FocusNode();
  final _nameArKey = GlobalKey();
  final _costKey = GlobalKey();
  final _priceKey = GlobalKey();
  final _stockKey = GlobalKey();
  Set<String> _missingFields = {};

  String _category = 'أدوية نادرة';
  String? _linkedGlobalMedId;
  bool _coldChain = false;
  bool _requiresRx = false;
  bool _isRare = false;
  bool _busy = false;

  static const _categories = [
    'أدوية نادرة',
    'أمراض مزمنة',
    'مضادات حيوية',
    'مسكنات وخافض حرارة',
    'الجهاز الهضمي',
    'فيتامينات ومكملات',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _nameArCtrl.text = (e['name_ar'] ?? '').toString();
      _nameEnCtrl.text = (e['name_en'] ?? '').toString();
      _sciCtrl.text = (e['scientific_name'] ?? '').toString();
      _dosageCtrl.text = (e['dosage_form'] ?? 'أقراص').toString();
      _strengthCtrl.text = (e['strength'] ?? '').toString();
      _costCtrl.text = '${e['cost_price'] ?? 0}';
      _priceCtrl.text = '${e['unit_price'] ?? 0}';
      _discountCtrl.text = '${e['discount_percent'] ?? 0}';
      _stockCtrl.text = '${e['stock_quantity'] ?? 0}';
      final exp = (e['expiry_date'] ?? '2028-01-01').toString();
      _expiryCtrl.text = exp.length >= 10 ? exp.substring(0, 10) : '2028-01-01';
      final cat = (e['category'] ?? '').toString();
      if (_categories.contains(cat)) _category = cat;
      _coldChain = e['requires_cold_chain'] == true;
      _requiresRx = e['requires_prescription'] == true;
      _isRare = e['is_rare_medicine'] == true;
    }
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _nameEnCtrl.dispose();
    _sciCtrl.dispose();
    _dosageCtrl.dispose();
    _strengthCtrl.dispose();
    _costCtrl.dispose();
    _priceCtrl.dispose();
    _discountCtrl.dispose();
    _stockCtrl.dispose();
    _expiryCtrl.dispose();
    _nameArFocus.dispose();
    _costFocus.dispose();
    _priceFocus.dispose();
    _stockFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final api = context.read<TiryakApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    final isEdit = widget.existing != null;
    final costVal = double.tryParse(_costCtrl.text.trim());
    final priceVal = double.tryParse(_priceCtrl.text.trim());
    final stockVal = int.tryParse(_stockCtrl.text.trim());

    final ok = TiryakFormValidator.validateAndFocus(
      context,
      onMissingIds: (ids) => setState(() => _missingFields = ids),
      checks: [
        if (!isEdit && _linkedGlobalMedId == null)
          TiryakFieldCheck(
            id: 'nameAr',
            label: 'اسم الدواء بالعربي',
            isMissing: _nameArCtrl.text.trim().isEmpty,
            focusNode: _nameArFocus,
            key: _nameArKey,
          ),
        TiryakFieldCheck(
          id: 'cost',
          label: 'سعر التكلفة / الشراء',
          isMissing: _costCtrl.text.trim().isEmpty || costVal == null || costVal < 0,
          focusNode: _costFocus,
          key: _costKey,
        ),
        TiryakFieldCheck(
          id: 'price',
          label: 'سعر البيع للجمهور',
          isMissing: _priceCtrl.text.trim().isEmpty || priceVal == null || priceVal <= 0,
          focusNode: _priceFocus,
          key: _priceKey,
        ),
        TiryakFieldCheck(
          id: 'stock',
          label: 'الكمية المتوفرة',
          isMissing: _stockCtrl.text.trim().isEmpty || stockVal == null || stockVal < 0,
          focusNode: _stockFocus,
          key: _stockKey,
        ),
      ],
    );
    if (!ok) return;

    setState(() => _busy = true);
    try {
      final cost = costVal ?? 0;
      final price = priceVal ?? 0;
      final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0;
      final stock = stockVal ?? 0;

      if (isEdit) {
        final medId = widget.existing!['medicine_id'];
        await api.put('/pharmacist/medicines/$medId', {
          'costPrice': cost,
          'unitPrice': price,
          'discountPercent': disc,
          'stockQuantity': stock,
          'expiryDate': _expiryCtrl.text.trim(),
          'isAvailable': stock > 0,
        });
      } else {
        await api.post('/pharmacist/medicines', {
          if (_linkedGlobalMedId != null) 'medicineId': _linkedGlobalMedId,
          'nameAr': _nameArCtrl.text.trim(),
          'nameEn': _nameEnCtrl.text.trim(),
          'scientificName': _sciCtrl.text.trim(),
          'category': _category,
          'dosageForm': _dosageCtrl.text.trim(),
          'strength': _strengthCtrl.text.trim(),
          'requiresColdChain': _coldChain,
          'requiresPrescription': _requiresRx,
          'isRareMedicine': _isRare || _category == 'أدوية نادرة',
          'costPrice': cost,
          'unitPrice': price,
          'discountPercent': disc,
          'stockQuantity': stock,
          'expiryDate': _expiryCtrl.text.trim(),
        });
      }
      widget.onSaved();
      if (mounted) {
        Navigator.pop(context);
        messenger.showSnackBar(
          SnackBar(
            content: Text(isEdit ? 'تم تحديث بيانات الدواء والمخزون!' : 'تمت إضافة الدواء ونشره للمرضى بنجاح!'),
            backgroundColor: TiryakColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('$e'), backgroundColor: TiryakColors.danger));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEdit = widget.existing != null;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: ListView(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              Expanded(
                child: Text(
                  isEdit ? 'تعديل السعر والمخزون: ${widget.existing!['name_ar']}' : 'إضافة دواء جديد للمخزون والمنصة',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const Divider(),
          if (!isEdit) ...[
            if (widget.globalMedicines.isNotEmpty) ...[
              DropdownButtonFormField<String?>(
                initialValue: _linkedGlobalMedId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'ربط سريع من دليل ترياق العام (أو اتركه لإضافة دواء جديد)'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('— إضافة دواء جديد غير مسجل —')),
                  ...widget.globalMedicines.map((gm) => DropdownMenuItem<String?>(
                        value: gm['id'].toString(),
                        child: Text('${gm['name_ar']} (${gm['scientific_name']})', overflow: TextOverflow.ellipsis),
                      )),
                ],
                onChanged: (v) => setState(() {
                  _linkedGlobalMedId = v;
                  if (v != null) {
                    final gm = widget.globalMedicines.firstWhere((m) => m['id'].toString() == v, orElse: () => {});
                    _priceCtrl.text = '${gm['reference_price_yer'] ?? 0}';
                  }
                }),
              ),
              const SizedBox(height: 10),
            ],
            if (_linkedGlobalMedId == null) ...[
              TextField(
                key: _nameArKey,
                focusNode: _nameArFocus,
                controller: _nameArCtrl,
                onChanged: (_) => setState(() => _missingFields.remove('nameAr')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'اسم الدواء بالعربي *'),
                  hasError: _missingFields.contains('nameAr'),
                  errorText: 'يرجى كتابة اسم الدواء بالعربي',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _nameEnCtrl, decoration: const InputDecoration(labelText: 'الاسم الإنجليزي'))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: _sciCtrl, decoration: const InputDecoration(labelText: 'المادة العلمية (للبحث عن البدائل)'))),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'التصنيف الدوائي'),
                items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                onChanged: (v) => setState(() => _category = v ?? _categories.first),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: TextField(controller: _dosageCtrl, decoration: const InputDecoration(labelText: 'الشكل (أقراص/شراب/حقن)'))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: _strengthCtrl, decoration: const InputDecoration(labelText: 'التركيز (مثال: 500 ملغ)'))),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('يتطلب حفظ في الثلاجة (تبريد 2-8 مئوية)'),
                value: _coldChain,
                onChanged: (v) => setState(() => _coldChain = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('يتطلب وصفة طبية'),
                value: _requiresRx,
                onChanged: (v) => setState(() => _requiresRx = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('دواء نادر'),
                value: _isRare,
                onChanged: (v) => setState(() => _isRare = v),
              ),
            ],
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: _costKey,
                  focusNode: _costFocus,
                  controller: _costCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _missingFields.remove('cost')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'سعر التكلفة / الشراء (ر.ي) *'),
                    hasError: _missingFields.contains('cost'),
                    errorText: 'أدخل سعر التكلفة',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: _priceKey,
                  focusNode: _priceFocus,
                  controller: _priceCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _missingFields.remove('price')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'سعر البيع للجمهور (ر.ي) *'),
                    hasError: _missingFields.contains('price'),
                    errorText: 'أدخل سعر البيع',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: _stockKey,
                  focusNode: _stockFocus,
                  controller: _stockCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() => _missingFields.remove('stock')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'الكمية المتوفرة (عبوة) *'),
                    hasError: _missingFields.contains('stock'),
                    errorText: 'أدخل الكمية',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _discountCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'نسبة الخصم (%)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _expiryCtrl,
            decoration: const InputDecoration(labelText: 'تاريخ انتهاء الصلاحية (YYYY-MM-DD)'),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _busy ? null : _submit,
            icon: const Icon(Icons.save_rounded),
            label: Text(_busy ? 'جاري الحفظ...' : (isEdit ? 'حفظ التعديلات' : 'إضافة الدواء للمخزون')),
          ),
        ],
      ),
    );
  }
}
