import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';

class DoctorWorkspace extends StatefulWidget {
  const DoctorWorkspace({super.key});

  @override
  State<DoctorWorkspace> createState() => _DoctorWorkspaceState();
}

class _DoctorWorkspaceState extends State<DoctorWorkspace> {
  int _tab = 0;
  bool _loading = true;
  bool _showProcessedConsultations = false;
  final Set<String> _openedConsultationIds = {};
  final Map<String, TextEditingController> _replyCtrls = {};

  List<Map<String, dynamic>> _consultations = [];
  List<Map<String, dynamic>> _prescriptions = [];
  List<Map<String, dynamic>> _medicines = [];
  List<Map<String, dynamic>> _patients = [];
  Map<String, dynamic>? _wallet;

  // 10-second Quick Rx Composer State
  String _selectedPatientId = 'pat_1';
  String _selectedMedId = 'med_exjade';
  final _diagCtrl = TextEditingController(text: 'متابعة الثلاسيميا الكبرى - تجديد جرعة');
  final _dosageCtrl = TextEditingController(text: 'قرص واحد صباحاً قبل الأكل');
  final _notesCtrl = TextEditingController();
  final _diagFocus = FocusNode();
  final _dosageFocus = FocusNode();
  final _diagKey = GlobalKey();
  final _dosageKey = GlobalKey();
  Set<String> _rxMissingFields = {};
  bool _issuingRx = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _diagCtrl.dispose();
    _dosageCtrl.dispose();
    _notesCtrl.dispose();
    _diagFocus.dispose();
    _dosageFocus.dispose();
    for (final c in _replyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _replyCtrlFor(String id) =>
      _replyCtrls.putIfAbsent(id, () => TextEditingController());

  String _statusLabelAr(String status) {
    switch (status) {
      case 'PENDING':
      case 'SCHEDULED':
        return 'بانتظار رد الطبيب';
      case 'ACCEPTED':
        return 'تم القبول';
      case 'IN_PROGRESS':
        return 'تم الرد / جارية';
      case 'RESCHEDULED':
        return 'تم تحديد موعد آخر';
      case 'REJECTED':
        return 'تم الاعتذار';
      case 'COMPLETED':
        return 'مكتملة';
      case 'REFUNDED':
        return 'مستردة';
      default:
        return status;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'ACCEPTED':
      case 'COMPLETED':
        return TiryakColors.success;
      case 'IN_PROGRESS':
      case 'RESCHEDULED':
        return TiryakColors.cyan;
      case 'REJECTED':
      case 'REFUNDED':
        return TiryakColors.danger;
      default:
        return TiryakColors.warning;
    }
  }

  Future<bool> _openRescheduleDialog(Map<String, dynamic> cons) async {
    final timeCtrl = TextEditingController(text: 'غداً الساعة 06:00 مساءً');
    final noteCtrl = TextEditingController(text: 'الدكتور مشغول في هذا الوقت، يمكنك الدخول في الموعد المحدد.');
    final timeFocus = FocusNode();
    Set<String> missing = {};
    bool done = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('تحديد موعد آخر للمريض'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: timeFocus,
                controller: timeCtrl,
                onChanged: (_) => setDlg(() => missing.remove('time')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'الوقت المقترح الجديد *'),
                  hasError: missing.contains('time'),
                  errorText: 'يرجى تحديد الموعد الجديد',
                ),
              ),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'رسالة توضيحية للمريض')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(
                      id: 'time',
                      label: 'الوقت المقترح الجديد',
                      isMissing: timeCtrl.text.trim().isEmpty,
                      focusNode: timeFocus,
                    ),
                  ],
                );
                if (!ok) return;
                await context.read<TiryakApiClient>().patch('/consultations/${cons['id']}/respond', {
                  'action': 'RESCHEDULE',
                  'rescheduledAt': timeCtrl.text.trim(),
                  'message': noteCtrl.text.trim(),
                });
                done = true;
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadData();
              },
              child: const Text('إرسال الموعد للمريض'),
            ),
          ],
        ),
      ),
    );
    timeCtrl.dispose();
    noteCtrl.dispose();
    timeFocus.dispose();
    return done;
  }

  Future<bool> _openRejectDialog(Map<String, dynamic> cons) async {
    final reasonCtrl = TextEditingController();
    final altTimeCtrl = TextEditingController();
    final reasonFocus = FocusNode();
    Set<String> missing = {};
    bool done = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('رفض الاستشارة مع ذكر السبب'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                focusNode: reasonFocus,
                controller: reasonCtrl,
                onChanged: (_) => setDlg(() => missing.remove('reason')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'سبب الرفض / الاعتذار *'),
                  hasError: missing.contains('reason'),
                  errorText: 'يرجى كتابة سبب الاعتذار للمريض',
                ),
              ),
              const SizedBox(height: 8),
              TextField(controller: altTimeCtrl, decoration: const InputDecoration(labelText: 'وقت آخر مقترح (اختياري)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تراجع')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: TiryakColors.danger),
              onPressed: () async {
                final ok = TiryakFormValidator.validateAndFocus(
                  ctx,
                  onMissingIds: (ids) => setDlg(() => missing = ids),
                  checks: [
                    TiryakFieldCheck(
                      id: 'reason',
                      label: 'سبب الرفض / الاعتذار',
                      isMissing: reasonCtrl.text.trim().isEmpty,
                      focusNode: reasonFocus,
                    ),
                  ],
                );
                if (!ok) return;
                await context.read<TiryakApiClient>().patch('/consultations/${cons['id']}/respond', {
                  'action': 'REJECT',
                  'rejectionReason': reasonCtrl.text.trim(),
                  'rescheduledAt': altTimeCtrl.text.trim(),
                });
                done = true;
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadData();
              },
              child: const Text('تأكيد الرفض وإبلاغ المريض'),
            ),
          ],
        ),
      ),
    );
    reasonCtrl.dispose();
    altTimeCtrl.dispose();
    reasonFocus.dispose();
    return done;
  }

  void _openConsultationDetailsSheet(Map<String, dynamic> c) {
    final id = c['id'].toString();
    setState(() => _openedConsultationIds.add(id));

    final msgs = (c['messages'] as List?) ?? [];
    final replyCtrl = _replyCtrlFor(id);
    final replyFocus = FocusNode();
    Set<String> missingReply = {};
    final attach = (c['attachment_url'] ?? '').toString();
    final pName = (c['patient_name_input'] ?? '').toString().isNotEmpty
        ? c['patient_name_input']
        : (c['patient_name'] ?? 'مريض');
    final pAge = c['patient_age'] != null ? '${c['patient_age']} سنة' : '--';
    final disease = (c['disease_category'] ?? '').toString().isNotEmpty ? '${c['disease_category']}' : '--';
    final modeAr = c['consultation_type'] == 'DOCTOR_FOLLOWUP' ? 'متابعة حالة' : 'تشخيص جديد';
    final status = (c['status'] ?? 'PENDING').toString();
    final isClosed = ['COMPLETED', 'REFUNDED', 'REJECTED', 'CANCELLED'].contains(status);
    final netDoc = (c['doctor_net_yer'] as num?)?.toDouble() ?? 0;
    final commFee = (c['platform_commission_yer'] as num?)?.toDouble() ?? 0;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.88),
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
                        'ملف استشارة: $pName',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    TiryakStatusBadge(label: _statusLabelAr(status), color: _statusColor(status)),
                  ],
                ),
                const Divider(),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: TiryakColors.cyan.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('العنوان: ${c['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      const SizedBox(height: 4),
                      Text('نوع الاستشارة: $modeAr • العمر: $pAge • المرض: $disease', style: const TextStyle(fontSize: 12.5)),
                      Text(
                        'الرسوم المدفوعة: ${c['fee_yer'] ?? 0} ر.ي • الموعد: ${c['rescheduled_at']?.toString().isNotEmpty == true ? c['rescheduled_at'] : (c['scheduled_slot'] ?? '--')}',
                        style: const TextStyle(fontSize: 12.5, color: TiryakColors.emerald, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (status == 'COMPLETED' && netDoc > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TiryakStatusBadge(
                      label: 'تم تحويل ${netDoc.round()} ر.ي لمحفظتك (عمولة المنصة: ${commFee.round()} ر.ي)',
                      color: TiryakColors.success,
                    ),
                  ),
                ...msgs.map((m) => Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: m['senderRole'] == 'DOCTOR'
                            ? TiryakColors.cyan.withValues(alpha: 0.10)
                            : TiryakColors.emerald.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('${m['senderName']}: ${m['text']}'),
                    )),
                if (attach.startsWith('data:image'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: GestureDetector(
                      onTap: () => showDialog(
                        context: ctx,
                        builder: (_) => Dialog(
                          child: InteractiveViewer(
                            child: Image.memory(base64Decode(attach.split(',').last), fit: BoxFit.contain),
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          base64Decode(attach.split(',').last),
                          height: 160,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                if (!isClosed) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (status == 'PENDING' || status == 'SCHEDULED')
                        ElevatedButton.icon(
                          onPressed: () async {
                            await context.read<TiryakApiClient>().patch('/consultations/${c['id']}/respond', {
                              'action': 'ACCEPT',
                              'message': replyCtrl.text.trim(),
                            });
                            replyCtrl.clear();
                            if (ctx.mounted) Navigator.pop(ctx);
                            await _loadData();
                          },
                          icon: const Icon(Icons.thumb_up_alt_outlined, size: 17),
                          label: const Text('قبول الاستشارة'),
                        ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final didUpdate = await _openRescheduleDialog(c);
                          if (didUpdate && ctx.mounted) Navigator.pop(ctx);
                        },
                        icon: const Icon(Icons.schedule_rounded, size: 17, color: TiryakColors.cyan),
                        label: const Text('مشغول — تحديد وقت آخر'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: TiryakColors.danger),
                        onPressed: () async {
                          final didUpdate = await _openRejectDialog(c);
                          if (didUpdate && ctx.mounted) Navigator.pop(ctx);
                        },
                        icon: const Icon(Icons.cancel_outlined, size: 17),
                        label: const Text('رفض مع ذكر السبب'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          focusNode: replyFocus,
                          controller: replyCtrl,
                          onChanged: (_) => setModal(() => missingReply.remove('reply')),
                          decoration: TiryakFormValidator.withError(
                            const InputDecoration(hintText: 'اكتب الرد والتوجيه السريري للمريض...'),
                            hasError: missingReply.contains('reply'),
                            errorText: 'يرجى كتابة نص الرد أولاً',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: () async {
                          final ok = TiryakFormValidator.validateAndFocus(
                            ctx,
                            onMissingIds: (ids) => setModal(() => missingReply = ids),
                            checks: [
                              TiryakFieldCheck(
                                id: 'reply',
                                label: 'نص الرد الطبي',
                                isMissing: replyCtrl.text.trim().isEmpty,
                                focusNode: replyFocus,
                              ),
                            ],
                          );
                          if (!ok) return;
                          await context.read<TiryakApiClient>().post('/consultations/${c['id']}/messages', {
                            'text': replyCtrl.text.trim(),
                          });
                          replyCtrl.clear();
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadData();
                        },
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () async {
                      await context.read<TiryakApiClient>().patch('/consultations/${c['id']}/complete', {
                        'action': 'COMPLETE',
                        'doctorSummary': replyCtrl.text.trim().isNotEmpty
                            ? replyCtrl.text.trim()
                            : 'تمت مراجعة الحالة والفحوصات وإصدار التوجيه العلاجي.',
                      });
                      replyCtrl.clear();
                      if (ctx.mounted) Navigator.pop(ctx);
                      await _loadData();
                    },
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('إنهاء الاستشارة وتحويل المستحقات (85%)'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() => replyFocus.dispose());
  }

  Future<void> _loadData() async {
    final api = context.read<TiryakApiClient>();
    setState(() => _loading = true);
    try {
      final cons = await api.get('/consultations');
      final rx = await api.get('/prescriptions');
      final meds = await api.get('/medicines');
      final analytics = await api.get('/doctors/analytics');
      Map<String, dynamic>? docWallet;
      try {
        final w = await api.get('/auth/wallet');
        if (w is Map && w['wallet'] is Map) docWallet = Map<String, dynamic>.from(w['wallet']);
      } catch (_) {}

      setState(() {
        _consultations = List<Map<String, dynamic>>.from(cons);
        _prescriptions = List<Map<String, dynamic>>.from(rx);
        _medicines = List<Map<String, dynamic>>.from(meds);
        _patients = List<Map<String, dynamic>>.from(analytics['patients'] ?? []);
        _wallet = docWallet;
        if (_patients.isNotEmpty) _selectedPatientId = _patients.first['id'].toString();
        if (_medicines.isNotEmpty) _selectedMedId = _medicines.first['id'].toString();
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _issueSignedRx() async {
    final ok = TiryakFormValidator.validateAndFocus(
      context,
      onMissingIds: (ids) => setState(() => _rxMissingFields = ids),
      checks: [
        TiryakFieldCheck(
          id: 'diag',
          label: 'التشخيص السريري',
          isMissing: _diagCtrl.text.trim().isEmpty,
          focusNode: _diagFocus,
          key: _diagKey,
        ),
        TiryakFieldCheck(
          id: 'dosage',
          label: 'الجرعة والتعليمات',
          isMissing: _dosageCtrl.text.trim().isEmpty,
          focusNode: _dosageFocus,
          key: _dosageKey,
        ),
      ],
    );
    if (!ok) return;

    final api = context.read<TiryakApiClient>();
    final med = _medicines.firstWhere((m) => m['id'] == _selectedMedId, orElse: () => {});
    setState(() => _issuingRx = true);
    try {
      final res = await api.post('/prescriptions', {
        'patientId': _selectedPatientId,
        'diagnosis': _diagCtrl.text.trim(),
        'items': [
          {
            'medicineId': _selectedMedId,
            'medicineName': med['name_ar'] ?? 'دواء تخصصي',
            'dosage': _dosageCtrl.text.trim(),
            'quantity': 1,
          }
        ],
        'notes': _notesCtrl.text.trim(),
      });
      await _loadData();
      if (!mounted) return;
      final rx = res['prescription'];
      final warnings = (res['safety']?['warnings'] as List?) ?? [];
      showDialog(
        context: context,
        builder: (_) => TiryakQrPreviewDialog(
          title: 'تم إصدار الوصفة الطبية (${rx['rx_code']})',
          badgeText: warnings.isEmpty
              ? 'فحص التداخلات: آمن تماماً • رمز التأكيد: ${rx['dispense_pin']}'
              : 'تنبيه سريري: ${warnings.first['message']}',
          qrData: jsonEncode(rx['qr_payload']),
          subtitle: 'تم إرسال الوصفة وتذكرة QR إلى تطبيق المريض، وتُصرف من الصيدلية لمرة واحدة فقط.',
        ),
      );
    } catch (e) {
      if (mounted) TiryakFormValidator.showBanner(context, e.toString());
    } finally {
      if (mounted) setState(() => _issuingRx = false);
    }
  }

  bool _hasDoctorReplied(Map<String, dynamic> c) {
    final status = (c['status'] ?? 'PENDING').toString();
    if (status != 'PENDING' && status != 'SCHEDULED') return true;
    final msgs = (c['messages'] as List?) ?? [];
    return msgs.any((m) => m['senderRole'] == 'DOCTOR');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    final newConsultations = _consultations.where((c) => !_hasDoctorReplied(c)).toList();
    final repliedConsultations = _consultations.where(_hasDoctorReplied).toList();
    final activeConsultations = _showProcessedConsultations ? repliedConsultations : newConsultations;

    final views = [
      // Tab 1: Clean Compact Name-Only Consultations List (Tap Name -> Details; Replied -> Separate List)
      RefreshIndicator(
        onRefresh: _loadData,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: TiryakColors.emerald.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.account_balance_wallet_rounded, color: TiryakColors.emerald),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'محفظة مستحقات الطبيب: ${_wallet?['available_balance'] ?? 0} ر.ي',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: TiryakColors.emerald),
                        ),
                        const Text(
                          'جميع الاستشارات الواردة مدفوعة ومضمونة • صافي حصتك 85% بعد عمولة المنصة (15%).',
                          style: TextStyle(fontSize: 11.5, color: TiryakColors.lightMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text('طلبات جديدة (${newConsultations.length})')),
                ButtonSegment(value: true, label: Text('تمت قراءتها والرد عليها (${repliedConsultations.length})')),
              ],
              selected: {_showProcessedConsultations},
              onSelectionChanged: (s) => setState(() => _showProcessedConsultations = s.first),
            ),
            const SizedBox(height: 12),
            if (activeConsultations.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 34),
                child: Center(
                  child: Text(
                    _showProcessedConsultations
                        ? 'لا توجد استشارات تمت قراءتها والرد عليها بعد'
                        : 'لا توجد استشارات جديدة بانتظار المعاينة والرد حالياً',
                    style: const TextStyle(color: TiryakColors.lightMuted),
                  ),
                ),
              )
            else
              ...activeConsultations.map((c) {
                final id = c['id'].toString();
                final pName = (c['patient_name_input'] ?? '').toString().isNotEmpty
                    ? c['patient_name_input']
                    : (c['patient_name'] ?? 'مريض');
                final status = (c['status'] ?? 'PENDING').toString();
                final isUnread = !_hasDoctorReplied(c) && !_openedConsultationIds.contains(id);
                final accent = _statusColor(status);
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    onTap: () => _openConsultationDetailsSheet(c),
                    leading: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        CircleAvatar(
                          backgroundColor: accent.withValues(alpha: 0.14),
                          child: Icon(Icons.person_outline_rounded, color: accent),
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
                    title: Text('$pName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    subtitle: Text(
                      isUnread
                          ? 'استشارة طبية جديدة — اضغط على الاسم لعرض التفاصيل'
                          : '${c['subject']} • اضغط لعرض التفاصيل',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TiryakStatusBadge(label: isUnread ? 'جديد' : _statusLabelAr(status), color: accent),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right_rounded, size: 20, color: TiryakColors.lightMuted),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),

      // Tab 2: 10-Second Signed e-Prescription Issuer + Templates
      ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('إصدار وصفة طبية إلكترونية سريعة (QR)',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        label: const Text('قالب: ثلاسيميا (إكسجيد)'),
                        onPressed: () => setState(() {
                          _selectedMedId = 'med_exjade';
                          _diagCtrl.text = 'بيتا ثلاسيميا الكبرى - خفض الحديد';
                          _dosageCtrl.text = 'قرص 500 ملغ مذاب في الماء قبل الإفطار';
                          _rxMissingFields.clear();
                        }),
                      ),
                      ActionChip(
                        label: const Text('قالب: SMA (سبينرازا)'),
                        onPressed: () => setState(() {
                          _selectedMedId = 'med_spinraza';
                          _diagCtrl.text = 'ضمور العضلات الشوكي (SMA) - جرعة دورية';
                          _dosageCtrl.text = 'حقن داخل القناة الشوكية في المركز المعتمد';
                          _rxMissingFields.clear();
                        }),
                      ),
                      ActionChip(
                        label: const Text('قالب: تليف كيسي (تريكافتا)'),
                        onPressed: () => setState(() {
                          _selectedMedId = 'med_trikafta';
                          _diagCtrl.text = 'التليف الكيسي - بروتوكول المداومة';
                          _dosageCtrl.text = 'قرصان صباحاً + قرص مساءً مع وجبة دهنية';
                          _rxMissingFields.clear();
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _selectedPatientId,
                    decoration: const InputDecoration(labelText: 'المريض'),
                    items: _patients
                        .map((p) => DropdownMenuItem(value: p['id'].toString(), child: Text('${p['name']} (${p['governorate']})')))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedPatientId = v ?? 'pat_1'),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _selectedMedId,
                    decoration: const InputDecoration(labelText: 'الدواء النادر / التخصصي'),
                    items: _medicines
                        .map((m) => DropdownMenuItem(value: m['id'].toString(), child: Text('${m['name_ar']}')))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedMedId = v ?? 'med_exjade'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: _diagKey,
                    focusNode: _diagFocus,
                    controller: _diagCtrl,
                    onChanged: (_) => setState(() => _rxMissingFields.remove('diag')),
                    decoration: TiryakFormValidator.withError(
                      const InputDecoration(labelText: 'التشخيص السريري *'),
                      hasError: _rxMissingFields.contains('diag'),
                      errorText: 'يرجى إدخال التشخيص السريري',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: _dosageKey,
                    focusNode: _dosageFocus,
                    controller: _dosageCtrl,
                    onChanged: (_) => setState(() => _rxMissingFields.remove('dosage')),
                    decoration: TiryakFormValidator.withError(
                      const InputDecoration(labelText: 'الجرعة والتعليمات *'),
                      hasError: _rxMissingFields.contains('dosage'),
                      errorText: 'يرجى إدخال الجرعة والتعليمات',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _notesCtrl, decoration: const InputDecoration(labelText: 'ملاحظات للصيدلي (اختياري)')),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    onPressed: _issuingRx ? null : _issueSignedRx,
                    icon: const Icon(Icons.qr_code_2_rounded),
                    label: Text(_issuingRx ? 'جاري التوقيع التشفيري...' : 'توقيع وإصدار الوصفة (HMAC QR)'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('الوصفات الصادرة مؤخراً', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          ..._prescriptions.map((rx) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const Icon(Icons.verified_outlined, color: TiryakColors.emerald),
                  title: Text('${rx['rx_code']} • ${rx['patient_name']}'),
                  subtitle: Text('${rx['diagnosis']} • PIN: ${rx['dispense_pin']}'),
                  trailing: TiryakStatusBadge(
                    label: '${rx['status']}',
                    color: rx['status'] == 'ISSUED' ? TiryakColors.success : TiryakColors.lightMuted,
                  ),
                ),
              )),
        ],
      ),

      // Tab 3: Patient Medical Profiles & Adherence Analytics
      ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _patients.length,
        itemBuilder: (_, i) {
          final p = _patients[i];
          final rare = (p['rare_diseases'] as List?) ?? [];
          final allergies = (p['drug_allergies'] as List?) ?? [];
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: TiryakColors.cyan.withValues(alpha: 0.14),
                child: Text('${p['blood_type'] ?? 'O+'}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              ),
              title: Text('${p['name']} (${p['governorate']})', style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                'الأمراض: ${rare.isEmpty ? "عام" : rare.join("، ")}\n'
                'الحساسية: ${allergies.isEmpty ? "لا يوجد" : allergies.join("، ")} • جرعات مسجلة: ${p['total_doses_taken']}',
              ),
              isThreeLine: true,
            ),
          );
        },
      ),
    ];

    return Scaffold(
      body: views[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Badge(
              isLabelVisible: newConsultations.isNotEmpty,
              label: Text('${newConsultations.length}'),
              child: const Icon(Icons.forum_outlined),
            ),
            label: 'الاستشارات',
          ),
          const NavigationDestination(icon: Icon(Icons.qr_code_2_rounded), label: 'وصفة رقمية'),
          const NavigationDestination(icon: Icon(Icons.monitor_heart_outlined), label: 'التزام المرضى'),
        ],
      ),
    );
  }
}
