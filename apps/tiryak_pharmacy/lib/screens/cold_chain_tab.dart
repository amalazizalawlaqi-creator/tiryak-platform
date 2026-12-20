import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/pharmacy_state.dart';

class ColdChainTab extends StatefulWidget {
  const ColdChainTab({super.key});

  @override
  State<ColdChainTab> createState() => _ColdChainTabState();
}

class _ColdChainTabState extends State<ColdChainTab> {
  Future<void> _logManualReading(PharmacyState state) async {
    final tempCtrl = TextEditingController(text: '4.6');
    final batCtrl = TextEditingController(text: '92');
    final tempFocus = FocusNode();
    final batFocus = FocusNode();
    Set<String> missing = {};
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('تسجيل قراءة حرارة يدوية / مستشعر'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: tempFocus,
                controller: tempCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setDlg(() => missing.remove('temp')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'درجة الحرارة (°م) — الآمن 2 إلى 8 *'),
                  hasError: missing.contains('temp'),
                  errorText: 'أدخل درجة حرارة صالحة',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                focusNode: batFocus,
                controller: batCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setDlg(() => missing.remove('bat')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'نسبة بطارية الطاقة الشمسية (%) *'),
                  hasError: missing.contains('bat'),
                  errorText: 'أدخل نسبة البطارية',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final temp = double.tryParse(tempCtrl.text.trim());
                final bat = int.tryParse(batCtrl.text.trim());
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(id: 'temp', label: 'درجة الحرارة', isMissing: temp == null, focusNode: tempFocus),
                    TiryakFieldCheck(id: 'bat', label: 'نسبة البطارية', isMissing: bat == null || bat < 0 || bat > 100, focusNode: batFocus),
                  ],
                );
                if (!ok) return;
                await state.api.post('/cold-chain/telemetry', {
                  'temperatureC': temp!,
                  'solarBatteryPercent': bat!,
                  'sourceTier': 'TIER_1_MANUAL',
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('حفظ القراءة وحساب MKT'),
            ),
          ],
        ),
      ),
    );
    tempCtrl.dispose();
    batCtrl.dispose();
    tempFocus.dispose();
    batFocus.dispose();
  }

  Future<void> _openNewShipmentDialog(PharmacyState state) async {
    final myPharmId = state.api.currentUser?['pharmacyId']?.toString();
    final otherPharms = state.allPharmacies.where((p) => p['id'].toString() != myPharmId).toList();
    if (otherPharms.isEmpty || state.batches.isEmpty) return;

    String toPharmId = otherPharms.first['id'].toString();
    Map<String, dynamic> selectedBatch = state.batches.first;
    final qtyCtrl = TextEditingController(text: '1');
    final tempCtrl = TextEditingController(text: '4.5');

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('إرسال شحنة مبردة لصيدلية شقيقة'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: toPharmId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الصيدلية المستلمة'),
                  items: otherPharms
                      .map((p) => DropdownMenuItem<String>(
                            value: p['id'].toString(),
                            child: Text('${p['name']} (${p['governorate']})', overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) => setDlg(() => toPharmId = v ?? toPharmId),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: selectedBatch['id'].toString(),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'التشغيلة المرسلة'),
                  items: state.batches
                      .map((b) => DropdownMenuItem<String>(
                            value: b['id'].toString(),
                            child: Text('${b['name_ar']} • ${b['batch_no']} (متبقي ${b['remaining_quantity']})',
                                overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (v) {
                    final found = state.batches.firstWhere((b) => b['id'].toString() == v, orElse: () => state.batches.first);
                    setDlg(() => selectedBatch = found);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الكمية'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: tempCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'حرارة الإرسال (°م)'))),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final qty = int.tryParse(qtyCtrl.text.trim()) ?? 1;
                final temp = double.tryParse(tempCtrl.text.trim()) ?? 4.5;
                await state.api.post('/shipments', {
                  'toPharmacyId': toPharmId,
                  'medicineId': selectedBatch['medicine_id'],
                  'batchNo': selectedBatch['batch_no'],
                  'quantity': qty,
                  'dispatchTempC': temp,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await state.loadAll();
              },
              child: const Text('إرسال الشحنة'),
            ),
          ],
        ),
      ),
    );
    qtyCtrl.dispose();
    tempCtrl.dispose();
  }

  Future<void> _openReceiveShipmentDialog(PharmacyState state, Map<String, dynamic> shipment) async {
    final tempCtrl = TextEditingController(text: '4.8');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('فحص واستلام الشحنة (${shipment['tracking_no']})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('الدواء: ${shipment['medicine_name']} • الكمية: ${shipment['quantity']}'),
            const SizedBox(height: 8),
            TextField(
              controller: tempCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'حرارة الوصول (°م) — الآمن 2 إلى 8'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () async {
              final temp = double.tryParse(tempCtrl.text.trim()) ?? 5.0;
              await state.api.patch('/shipments/${shipment['id']}/receive', {'arrivalTempC': temp});
              if (ctx.mounted) Navigator.pop(ctx);
              await state.loadAll();
            },
            child: const Text('تأكيد الفحص'),
          ),
        ],
      ),
    );
    tempCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PharmacyState>();
    final health = state.coldChainHealth ?? {};
    final thermalStatus = (health['thermalStatus'] ?? 'SAFE').toString();
    final latestTemp = health['latestTempC'] ?? 4.5;
    final mktC = health['mktCelsius'] ?? 4.5;
    final batPct = health['solarBatteryPercent'] ?? 100;
    final predictiveAlert = health['predictiveAlertAr']?.toString();
    final isCompromised = thermalStatus == 'COMPROMISED';
    final isWarning = thermalStatus == 'WARNING';
    final myPharmId = state.api.currentUser?['pharmacyId']?.toString();

    return RefreshIndicator(
      onRefresh: state.loadAll,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isCompromised
                    ? [const Color(0xFF991B1B), TiryakColors.danger]
                    : isWarning
                        ? [const Color(0xFFB45309), TiryakColors.warning]
                        : [const Color(0xFF0E7490), TiryakColors.emerald],
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('مراقبة سلسلة التبريد الذكية (2° - 8° م)',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                    TiryakStatusBadge(
                      label: isCompromised ? 'معزول حرج' : (isWarning ? 'تحذير مؤقت' : 'آمن 100%'),
                      color: Colors.white,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'الحرارة الحالية: $latestTemp °م  •  MKT الموزونة: $mktC °م  •  الطاقة الشمسية: $batPct%',
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text('${health['recommendationAr'] ?? 'سلسلة التبريد مستقرة وآمنة'}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
                if (predictiveAlert != null && predictiveAlert.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(10)),
                    child: Text(predictiveAlert, style: const TextStyle(color: Colors.amberAccent, fontSize: 12)),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: TiryakColors.emerald),
                      onPressed: () => _logManualReading(state),
                      icon: const Icon(Icons.thermostat_rounded, size: 17),
                      label: const Text('تسجيل قراءة يدوية'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white),
                      onPressed: () async {
                        await state.api.post('/cold-chain/simulate', {'scenario': 'RESET_SAFE'});
                        await state.loadAll();
                      },
                      child: const Text('استقرار (4.4°م)'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.warning, foregroundColor: Colors.white),
                      onPressed: () async {
                        await state.api.post('/cold-chain/simulate', {'scenario': 'POWER_OUTAGE_WARNING'});
                        await state.loadAll();
                      },
                      child: const Text('تحذير انقطاع'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger, foregroundColor: Colors.white),
                      onPressed: () async {
                        await state.api.post('/cold-chain/simulate', {'scenario': 'POWER_OUTAGE_CRITICAL'});
                        await state.loadAll();
                      },
                      child: const Text('محاكاة تلف وعزل'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (state.coldLogs.isNotEmpty) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('منحنى درجات الحرارة الأخيرة (النطاق الآمن 2° - 8°م)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 120,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _TempChartPainter(
                          state.coldLogs.take(18).toList().reversed.map((l) => (l['temperature_c'] as num).toDouble()).toList(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          const Text('تشغيلات الأدوية المبردة في الصيدلية (FEFO)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...state.batches.map((b) {
            final safe = b['thermal_status'] != 'COMPROMISED';
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.ac_unit_rounded, color: safe ? TiryakColors.success : TiryakColors.danger, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('${b['name_ar']} • تشغيلة ${b['batch_no']}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                        ),
                        TiryakStatusBadge(
                          label: safe ? 'تبريد سليم' : 'معزول تلقائياً',
                          color: safe ? TiryakColors.success : TiryakColors.danger,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'المتبقي: ${b['remaining_quantity']} عبوة • MKT: ${b['mkt_celsius']}°م • الانتهاء: ${b['expiry_date'].toString().substring(0, 10)}',
                      style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted),
                    ),
                  ],
                ),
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
              const Text('التحويلات المبردة بين الصيدليات', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              OutlinedButton.icon(
                onPressed: state.batches.isEmpty ? null : () => _openNewShipmentDialog(state),
                icon: const Icon(Icons.local_shipping_outlined, size: 17),
                label: const Text('إرسال شحنة'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (state.shipments.isEmpty)
            const Text('لا توجد شحنات تحويل بين الصيدليات حالياً', style: TextStyle(color: TiryakColors.lightMuted))
          else
            ...state.shipments.map((sh) {
              final isIncoming = sh['to_pharmacy_id'] == myPharmId && sh['status'] == 'IN_TRANSIT';
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.local_shipping_rounded, color: TiryakColors.cyan, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${sh['tracking_no']} • ${sh['medicine_name']} (×${sh['quantity']})',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                          ),
                          if (!isIncoming)
                            TiryakStatusBadge(
                              label: '${sh['status']}',
                              color: sh['status'] == 'RECEIVED_SAFE'
                                  ? TiryakColors.success
                                  : (sh['status'] == 'REJECTED_THERMAL' ? TiryakColors.danger : TiryakColors.cyan),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'من ${sh['from_pharmacy_name']} إلى ${sh['to_pharmacy_name']} • حرارة الإرسال: ${sh['dispatch_temp_c']}°م',
                        style: const TextStyle(fontSize: 12, color: TiryakColors.lightMuted),
                      ),
                      if (isIncoming) ...[
                        const SizedBox(height: 8),
                        ElevatedButton(
                          onPressed: () => _openReceiveShipmentDialog(state, sh),
                          child: const Text('استلام وفحص'),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _TempChartPainter extends CustomPainter {
  final List<double> temps;
  _TempChartPainter(this.temps);

  @override
  void paint(Canvas canvas, Size size) {
    if (temps.isEmpty) return;
    const minY = 0.0;
    const maxY = 16.0;
    double yFor(double t) => size.height - ((t.clamp(minY, maxY) - minY) / (maxY - minY)) * size.height;

    // Safe 2C-8C shaded zone
    final safeTop = yFor(8.0);
    final safeBottom = yFor(2.0);
    canvas.drawRect(
      Rect.fromLTRB(0, safeTop, size.width, safeBottom),
      Paint()..color = TiryakColors.success.withValues(alpha: 0.12),
    );

    final linePaint = Paint()
      ..color = TiryakColors.cyan
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke;

    final path = Path();
    for (int i = 0; i < temps.length; i++) {
      final x = temps.length == 1 ? size.width / 2 : (i / (temps.length - 1)) * size.width;
      final y = yFor(temps[i]);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      final dotColor = (temps[i] < 2.0 || temps[i] > 8.0) ? TiryakColors.danger : TiryakColors.emerald;
      canvas.drawCircle(Offset(x, y), 3.6, Paint()..color = dotColor);
    }
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _TempChartPainter oldDelegate) => oldDelegate.temps != temps;
}
