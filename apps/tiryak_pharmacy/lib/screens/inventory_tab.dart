import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';
import 'pharmacist_inventory_sheet.dart';

class InventoryTab extends StatefulWidget {
  const InventoryTab({super.key});

  @override
  State<InventoryTab> createState() => _InventoryTabState();
}

class _InventoryTabState extends State<InventoryTab> {
  final _searchCtrl = TextEditingController();
  String _filter = 'ALL'; // ALL, LOW_STOCK, EXPIRING, COLD_CHAIN, RARE
  String _departmentFilter = 'الكل';
  bool _groupByDepartment = true;

  static const _departments = [
    'الكل',
    'أدوية نادرة',
    'أمراض مزمنة',
    'مضادات حيوية',
    'مسكنات وخافض حرارة',
    'الجهاز الهضمي',
    'فيتامينات ومكملات',
  ];

  IconData _deptIcon(String dept) {
    switch (dept) {
      case 'أدوية نادرة':
        return Icons.biotech_rounded;
      case 'أمراض مزمنة':
        return Icons.favorite_border_rounded;
      case 'مضادات حيوية':
        return Icons.coronavirus_outlined;
      case 'مسكنات وخافض حرارة':
        return Icons.healing_outlined;
      case 'الجهاز الهضمي':
        return Icons.medical_information_outlined;
      case 'فيتامينات ومكملات':
        return Icons.wb_sunny_outlined;
      default:
        return Icons.medication_outlined;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _deleteMedicine(PharmacyState state, Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: Text('هل تريد حذف "${item['name_ar']}" من مخزون الصيدلية؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('تراجع')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف نهائياً'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await state.api.delete('/pharmacist/medicines/${item['medicine_id']}');
    await state.loadAll();
  }

  Future<void> _openBatchIntakeDialog(PharmacyState state, {String? presetMedId}) async {
    final meds = state.globalMedicines.isNotEmpty ? state.globalMedicines : state.inventory;
    if (meds.isEmpty) return;

    String selectedMedId = presetMedId ?? (meds.first['id'] ?? meds.first['medicine_id']).toString();
    final batchCtrl = TextEditingController(text: 'LOT-${DateTime.now().year}-${DateTime.now().millisecond}');
    final supplierCtrl = TextEditingController(text: 'الموزع الطبي المعتمد');
    final qtyCtrl = TextEditingController(text: '20');
    final expCtrl = TextEditingController(text: '2027-12-31');
    final tempCtrl = TextEditingController(text: '4.5');
    final priceCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.qr_code_2_rounded, color: TiryakColors.emerald),
              SizedBox(width: 8),
              Expanded(child: Text('توريد تشغيلة دوائية جديدة (FEFO)', style: TextStyle(fontSize: 16))),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedMedId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الدواء'),
                    items: meds
                        .map((m) => DropdownMenuItem<String>(
                              value: (m['id'] ?? m['medicine_id']).toString(),
                              child: Text('${m['name_ar']}', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setDlg(() => selectedMedId = v ?? selectedMedId),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: batchCtrl, decoration: const InputDecoration(labelText: 'رقم التشغيلة *'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية *'))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: expCtrl, decoration: const InputDecoration(labelText: 'الصلاحية (YYYY-MM-DD)'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: tempCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'حرارة الاستلام (°م)'))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: supplierCtrl, decoration: const InputDecoration(labelText: 'المورد / الوكيل')),
                  const SizedBox(height: 8),
                  TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'سعر البيع (اختياري)')),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                if (batchCtrl.text.trim().isEmpty || qty <= 0) return;
                await state.api.post('/batches', {
                  'medicineId': selectedMedId,
                  'batchNo': batchCtrl.text.trim(),
                  'supplierName': supplierCtrl.text.trim(),
                  'quantity': qty,
                  'expiryDate': expCtrl.text.trim(),
                  'arrivalTempC': double.tryParse(tempCtrl.text.trim()) ?? 5.0,
                  if (priceCtrl.text.trim().isNotEmpty) 'unitPrice': double.tryParse(priceCtrl.text.trim()),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('حفظ التشغيلة وتوليد QR'),
            ),
          ],
        ),
      ),
    );
    batchCtrl.dispose();
    supplierCtrl.dispose();
    qtyCtrl.dispose();
    expCtrl.dispose();
    tempCtrl.dispose();
    priceCtrl.dispose();
  }

  bool _isExpiringSoon(dynamic expRaw) {
    final dt = DateTime.tryParse((expRaw ?? '').toString());
    if (dt == null) return false;
    return dt.difference(DateTime.now()).inDays <= 90;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();
    final acc = state.accountingSummary ?? {};
    final q = _searchCtrl.text.trim().toLowerCase();

    final filtered = state.inventory.where((m) {
      final stock = (m['stock_quantity'] as num?)?.toInt() ?? 0;
      if (_departmentFilter != 'الكل' && (m['category'] ?? '') != _departmentFilter) return false;
      if (_filter == 'LOW_STOCK' && stock > 5) return false;
      if (_filter == 'EXPIRING' && !_isExpiringSoon(m['expiry_date'])) return false;
      if (_filter == 'COLD_CHAIN' && m['requires_cold_chain'] != true) return false;
      if (_filter == 'RARE' && m['is_rare_medicine'] != true) return false;
      if (q.isEmpty) return true;
      return '${m['name_ar']} ${m['name_en']} ${m['scientific_name']} ${m['category']} ${m['rare_disease_target'] ?? ''} ${m['barcode'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();

    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final m in filtered) {
      final cat = (m['category'] ?? 'أخرى').toString();
      grouped.putIfAbsent(cat, () => []).add(m);
    }

    Widget buildMedCard(Map<String, dynamic> m) {
      final stock = (m['stock_quantity'] as num?)?.toInt() ?? 0;
      final cost = (m['cost_price'] as num?)?.toDouble() ?? 0;
      final price = (m['unit_price'] as num?)?.toDouble() ?? 0;
      final margin = price - cost;
      final expStr = (m['expiry_date'] ?? '--').toString();
      final expShort = expStr.length >= 10 ? expStr.substring(0, 10) : expStr;
      final expSoon = _isExpiringSoon(m['expiry_date']);
      final targetTreat = (m['rare_disease_target'] ?? '').toString();

      return Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('${m['name_ar']} (${m['strength'] ?? ''})',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                  ),
                  if (m['requires_cold_chain'] == true)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: TiryakStatusBadge(
                        label: m['batch_thermal_status'] == 'COMPROMISED' ? 'معزول حرارياً' : 'مبرد',
                        color: m['batch_thermal_status'] == 'COMPROMISED' ? TiryakColors.danger : TiryakColors.cyan,
                        icon: Icons.ac_unit_rounded,
                      ),
                    ),
                  TiryakStatusBadge(
                    label: stock > 5 ? 'متوفر: $stock' : 'نقص: $stock',
                    color: stock > 5 ? TiryakColors.success : TiryakColors.danger,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (targetTreat.isNotEmpty)
                Text('نوع العلاج والاستخدام: $targetTreat • ${m['dosage_form'] ?? ''}',
                    style: const TextStyle(fontSize: 12, color: TiryakColors.emerald, fontWeight: FontWeight.w600)),
              Text(
                'القسم: ${m['category'] ?? ''} • العلمية: ${m['scientific_name'] ?? ''} • الانتهاء: $expShort${expSoon ? ' (قريب!)' : ''}',
                style: TextStyle(fontSize: 12, color: expSoon ? TiryakColors.danger : TiryakColors.lightMuted),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text('التكلفة: ${cost.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12.5)),
                        Text('البيع: ${price.toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                        Text('الربح: ${margin.toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontSize: 12.5, color: TiryakColors.cyan)),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'توريد تشغيلة',
                    icon: const Icon(Icons.add_box_outlined, color: TiryakColors.emerald, size: 20),
                    onPressed: () => _openBatchIntakeDialog(state, presetMedId: m['medicine_id'].toString()),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'تعديل',
                    icon: const Icon(Icons.edit_outlined, color: TiryakColors.cyan, size: 20),
                    onPressed: () => showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => PharmacistMedicineFormSheet(existing: m, onSaved: state.loadAll),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'حذف',
                    icon: const Icon(Icons.delete_outline, color: TiryakColors.danger, size: 20),
                    onPressed: () => _deleteMedicine(state, m),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: state.loadAll,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InvKpi('إجمالي الأصناف', '${acc['total_skus'] ?? state.inventory.length}', TiryakColors.emerald),
              _InvKpi('إجمالي العبوات', '${acc['total_units'] ?? 0}', TiryakColors.cyan),
              _InvKpi('نواقص (<=5)', '${acc['low_stock_count'] ?? 0}', TiryakColors.warning),
              _InvKpi('تنتهي خلال 90 يوماً', '${acc['expiring_soon_count'] ?? 0}', TiryakColors.danger),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: MediaQuery.sizeOf(context).width >= 760 ? 340 : double.infinity,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'ابحث في المخزون أو الباركود...',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => PharmacistMedicineFormSheet(
                    globalMedicines: state.globalMedicines,
                    onSaved: state.loadAll,
                  ),
                ),
                icon: const Icon(Icons.add_rounded),
                label: const Text('إضافة دواء'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openBatchIntakeDialog(state),
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('توريد تشغيلة (FEFO)'),
              ),
              FilterChip(
                avatar: const Icon(Icons.folder_copy_outlined, size: 16),
                label: Text(_groupByDepartment ? 'مرتب بالأقسام' : 'قائمة عادية'),
                selected: _groupByDepartment,
                onSelected: (v) => setState(() => _groupByDepartment = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text('الأقسام العلاجية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _departments.map((d) {
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    avatar: Icon(_deptIcon(d), size: 15),
                    label: Text(d, style: const TextStyle(fontSize: 12)),
                    selected: _departmentFilter == d,
                    onSelected: (_) => setState(() => _departmentFilter = d),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ('ALL', 'الكل (${state.inventory.length})'),
                ('LOW_STOCK', 'نواقص المخزون'),
                ('EXPIRING', 'قريب الانتهاء'),
                ('COLD_CHAIN', 'أدوية مبردة 2-8°م'),
                ('RARE', 'أدوية نادرة'),
              ].map((f) {
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text(f.$2, style: const TextStyle(fontSize: 12)),
                    selected: _filter == f.$1,
                    onSelected: (_) => setState(() => _filter = f.$1),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),
          if (filtered.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('لا توجد أصناف مطابقة لهذا التصنيف')),
              ),
            )
          else if (_groupByDepartment)
            ...grouped.entries.map((entry) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 6, bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: TiryakColors.emerald.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(_deptIcon(entry.key), color: TiryakColors.emerald, size: 19),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('قسم: ${entry.key}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: TiryakColors.emerald)),
                          ),
                          TiryakStatusBadge(label: '${entry.value.length} أصناف', color: TiryakColors.emerald),
                        ],
                      ),
                    ),
                    ...entry.value.map(buildMedCard),
                  ],
                ))
          else
            ...filtered.map(buildMedCard),
        ],
      ),
    );
  }
}

class _InvKpi extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _InvKpi(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: TiryakColors.lightMuted)),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}
