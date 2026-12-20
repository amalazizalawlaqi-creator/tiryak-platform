import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';

class AccountingTab extends StatefulWidget {
  const AccountingTab({super.key});

  @override
  State<AccountingTab> createState() => _AccountingTabState();
}

class _AccountingTabState extends State<AccountingTab> {
  Future<void> _addExpenseDialog(PharmacyState state) async {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final titleFocus = FocusNode();
    final amountFocus = FocusNode();
    Set<String> missing = {};
    String category = 'تشغيل وإيجار';
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('تسجيل مصروف تشغيلي جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: titleFocus,
                controller: titleCtrl,
                onChanged: (_) => setDlg(() => missing.remove('title')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'بيان المصروف (كهرباء / رواتب / شراء) *'),
                  hasError: missing.contains('title'),
                  errorText: 'يرجى كتابة بيان المصروف',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(labelText: 'البند'),
                items: ['تشغيل وإيجار', 'رواتب', 'كهرباء وتبريد', 'شحن ونقل', 'مشتريات وأدوات']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setDlg(() => category = v ?? 'تشغيل وإيجار'),
              ),
              const SizedBox(height: 8),
              TextField(
                focusNode: amountFocus,
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setDlg(() => missing.remove('amount')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'المبلغ (ر.ي) *'),
                  hasError: missing.contains('amount'),
                  errorText: 'يرجى إدخال مبلغ صحيح أكبر من 0',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(
                      id: 'title',
                      label: 'بيان المصروف',
                      isMissing: titleCtrl.text.trim().isEmpty,
                      focusNode: titleFocus,
                    ),
                    TiryakFieldCheck(
                      id: 'amount',
                      label: 'المبلغ',
                      isMissing: amt <= 0,
                      focusNode: amountFocus,
                    ),
                  ],
                );
                if (!ok) return;
                await state.api.post('/pharmacist/accounting/expenses', {
                  'title': titleCtrl.text.trim(),
                  'category': category,
                  'amount': amt,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('حفظ المصروف'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    amountCtrl.dispose();
    titleFocus.dispose();
    amountFocus.dispose();
  }

  Future<void> _editPayoutDetailsDialog(PharmacyState state) async {
    final p = state.pharmacyInfo ?? {};
    final accNameCtrl = TextEditingController(text: (p['bank_account_name'] ?? '').toString());
    final bankCtrl = TextEditingController(text: (p['bank_name'] ?? '').toString());
    final accNoCtrl = TextEditingController(text: (p['bank_account_number'] ?? '').toString());
    final recNameCtrl = TextEditingController(text: (p['transfer_receiver_name'] ?? '').toString());
    final recPhoneCtrl = TextEditingController(text: (p['transfer_receiver_phone'] ?? '').toString());
    final accNameFocus = FocusNode();
    final bankFocus = FocusNode();
    final accNoFocus = FocusNode();
    final recPhoneFocus = FocusNode();
    Set<String> missing = {};
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('بيانات الحساب البنكي واستلام الحوالات', style: TextStyle(fontSize: 15.5)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  focusNode: accNameFocus,
                  controller: accNameCtrl,
                  onChanged: (_) => setDlg(() => missing.remove('accName')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'اسم صاحب الحساب / المستفيد *'),
                    hasError: missing.contains('accName'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  focusNode: bankFocus,
                  controller: bankCtrl,
                  onChanged: (_) => setDlg(() => missing.remove('bank')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'اسم البنك أو شركة الصرافة *'),
                    hasError: missing.contains('bank'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  focusNode: accNoFocus,
                  controller: accNoCtrl,
                  onChanged: (_) => setDlg(() => missing.remove('accNo')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'رقم الحساب للإيداع *'),
                    hasError: missing.contains('accNo'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: recNameCtrl, decoration: const InputDecoration(labelText: 'الاسم الرباعي لمستلم الحوالة')),
                const SizedBox(height: 8),
                TextField(
                  focusNode: recPhoneFocus,
                  controller: recPhoneCtrl,
                  keyboardType: TextInputType.phone,
                  onChanged: (_) => setDlg(() => missing.remove('recPhone')),
                  decoration: TiryakFormValidator.withError(
                    const InputDecoration(labelText: 'رقم هاتف الحوالة *'),
                    hasError: missing.contains('recPhone'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(id: 'accName', label: 'اسم صاحب الحساب', isMissing: accNameCtrl.text.trim().isEmpty, focusNode: accNameFocus),
                    TiryakFieldCheck(id: 'bank', label: 'اسم البنك أو الصرافة', isMissing: bankCtrl.text.trim().isEmpty, focusNode: bankFocus),
                    TiryakFieldCheck(id: 'accNo', label: 'رقم الحساب', isMissing: accNoCtrl.text.trim().isEmpty, focusNode: accNoFocus),
                    TiryakFieldCheck(id: 'recPhone', label: 'رقم هاتف الحوالة', isMissing: recPhoneCtrl.text.trim().isEmpty, focusNode: recPhoneFocus),
                  ],
                );
                if (!ok) return;
                await state.api.put('/pharmacist/payment-details', {
                  'bankAccountName': accNameCtrl.text.trim(),
                  'bankName': bankCtrl.text.trim(),
                  'bankAccountNumber': accNoCtrl.text.trim(),
                  'transferReceiverName': recNameCtrl.text.trim(),
                  'transferReceiverPhone': recPhoneCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('حفظ البيانات'),
            ),
          ],
        ),
      ),
    );
    accNameCtrl.dispose();
    bankCtrl.dispose();
    accNoCtrl.dispose();
    recNameCtrl.dispose();
    recPhoneCtrl.dispose();
    accNameFocus.dispose();
    bankFocus.dispose();
    accNoFocus.dispose();
    recPhoneFocus.dispose();
  }

  Future<void> _refundInvoice(PharmacyState state, Map<String, dynamic> sale) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مرتجع فاتورة كاشير'),
        content: Text('هل تريد إرجاع الفاتورة (${sale['invoice_number']}) واستعادة الأصناف إلى المخزون؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('تراجع')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد المرتجع'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await state.api.post('/pharmacist/pos/sale/${sale['id']}/refund', {});
    await state.loadAll();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();
    final acc = state.accountingSummary ?? {};
    final totalRev = (acc['totalRevenue'] as num?)?.toDouble() ?? 0;
    final posRev = (acc['posRevenue'] as num?)?.toDouble() ?? 0;
    final onlineRev = (acc['onlineRevenue'] as num?)?.toDouble() ?? 0;
    final netProfit = (acc['netProfitAfterExpenses'] as num?)?.toDouble() ?? 0;

    return RefreshIndicator(
      onRefresh: state.loadAll,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: TiryakColors.emerald.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.3)),
            ),
            child: const Row(
              children: [
                Icon(Icons.lock_outline_rounded, color: TiryakColors.emerald),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'الخصوصية المالية: جميع أرقام مبيعاتك وتكاليفك وأرباحك خاصة بصيدليتك فقط ولا تظهر للإدارة أو أي صيدلية أخرى.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: MediaQuery.sizeOf(context).width >= 880 ? 4 : 2,
            childAspectRatio: MediaQuery.sizeOf(context).width >= 600 ? 1.9 : 1.32,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            children: [
              _FinTile('إجمالي الإيرادات', '${totalRev.round()} ر.ي', TiryakColors.emerald),
              _FinTile('صافي الربح بعد المصاريف', '${netProfit.round()} ر.ي', TiryakColors.cyan),
              _FinTile('إجمالي المصروفات', '${acc['totalExpenses'] ?? 0} ر.ي', TiryakColors.danger),
              _FinTile('قيمة المخزون (تكلفة/بيع)', '${(acc['inventory_cost_value'] as num?)?.round() ?? 0} / ${(acc['inventory_retail_value'] as num?)?.round() ?? 0}', TiryakColors.gold),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('توزيع الإيرادات (الكاشير مقابل المنصة)', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: totalRev > 0 ? (posRev / totalRev).clamp(0.0, 1.0) : 0.5,
                    minHeight: 10,
                    borderRadius: BorderRadius.circular(10),
                    backgroundColor: TiryakColors.cyan.withValues(alpha: 0.25),
                    color: TiryakColors.emerald,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text('كاشير الصيدلية: ${posRev.round()} ر.ي (${acc['invoicesCount'] ?? 0} فاتورة)',
                          style: const TextStyle(fontSize: 12, color: TiryakColors.emerald, fontWeight: FontWeight.bold)),
                      Text('طلبات المنصة: ${onlineRev.round()} ر.ي (${acc['onlineOrdersCount'] ?? 0} طلب)',
                          style: const TextStyle(fontSize: 12, color: TiryakColors.cyan, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Builder(builder: (_) {
            final p = state.pharmacyInfo ?? {};
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('بيانات الحساب والحوالات (تظهر للعملاء عند الدفع)',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                        OutlinedButton.icon(
                          onPressed: () => _editPayoutDetailsDialog(state),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('تعديل'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('الحساب: ${p['bank_account_name'] ?? p['name'] ?? '--'} • ${p['bank_name'] ?? '--'} (${p['bank_account_number'] ?? '--'})',
                        style: const TextStyle(fontSize: 12.5)),
                    Text('مستلم الحوالات: ${p['transfer_receiver_name'] ?? '--'} • هاتف: ${p['transfer_receiver_phone'] ?? '--'}',
                        style: const TextStyle(fontSize: 12.5, color: TiryakColors.lightMuted)),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('سجل فواتير الكاشير (POS)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Text('${state.recentSales.length} فواتير', style: const TextStyle(color: TiryakColors.lightMuted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 6),
          if (state.recentSales.isEmpty)
            const Text('لا توجد فواتير مسجلة حتى الآن', style: TextStyle(color: TiryakColors.lightMuted))
          else
            ...state.recentSales.map((s) {
              final isRefunded = (s['notes'] ?? '').toString().contains('[REFUNDED]');
              final items = (s['items'] as List?) ?? [];
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ExpansionTile(
                  leading: Icon(
                    isRefunded ? Icons.assignment_return_outlined : Icons.point_of_sale_rounded,
                    color: isRefunded ? TiryakColors.danger : TiryakColors.emerald,
                  ),
                  title: Text('${s['invoice_number']} • ${s['customer_name']}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        decoration: isRefunded ? TextDecoration.lineThrough : null,
                      )),
                  subtitle: Text('${s['payment_method']} • صافي الربح: ${s['net_profit']} ر.ي'),
                  trailing: Text('${s['total_amount']} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...items.map((it) => Text('• ${it['nameAr']} × ${it['quantity']} = ${it['lineTotal']} ر.ي',
                              style: const TextStyle(fontSize: 12.5))),
                          const SizedBox(height: 8),
                          if (!isRefunded)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                                onPressed: () => _refundInvoice(state, s),
                                icon: const Icon(Icons.undo_rounded, size: 17),
                                label: const Text('مرتجع فاتورة واستعادة المخزون'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('دفتر المصروفات التشغيلية', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              ElevatedButton.icon(
                onPressed: () => _addExpenseDialog(state),
                icon: const Icon(Icons.add_card_rounded, size: 17),
                label: const Text('تسجيل مصروف'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...state.recentExpenses.map((ex) => Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.money_off_rounded, color: TiryakColors.danger),
                  title: Text('${ex['title']} (${ex['category']})', style: const TextStyle(fontWeight: FontWeight.w600)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('-${ex['amount']} ر.ي', style: const TextStyle(color: TiryakColors.danger, fontWeight: FontWeight.bold)),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          await state.api.delete('/pharmacist/accounting/expenses/${ex['id']}');
                          await state.loadAll();
                        },
                      ),
                    ],
                  ),
                ),
              )),
        ],
      ),
    );
  }
}

class _FinTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _FinTile(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: TiryakColors.lightMuted)),
            const SizedBox(height: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
