import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';

/// Hybrid AI Clinical Assistant Sheet (Gemini RAG + Offline DB Fallback)
class AiAssistantSheet extends StatefulWidget {
  const AiAssistantSheet({super.key});

  @override
  State<AiAssistantSheet> createState() => _AiAssistantSheetState();
}

class _AiAssistantSheetState extends State<AiAssistantSheet> {
  final _ctrl = TextEditingController();
  final List<Map<String, dynamic>> _msgs = [
    {
      'isUser': false,
      'text':
          'أهلاً بك في المساعد الذكي لترياق!\nاسألني عن أي دواء نادر (مثل سبينرازا أو إكسجيد أو تريكافتا)، وسأعرض لك التوفر الفعلي والأسعار في الصيدليات وشروط التبريد.',
    },
  ];
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    if (text.trim().isEmpty) return;
    final q = text.trim();
    _ctrl.clear();
    setState(() {
      _msgs.add({'isUser': true, 'text': q});
      _busy = true;
    });
    try {
      final res = await context.read<TiryakApiClient>().post('/ai/chat', {'message': q});
      setState(() {
        _msgs.add({'isUser': false, 'text': '${res['reply']}', 'mode': res['mode']});
      });
    } catch (e) {
      setState(() {
        _msgs.add({'isUser': false, 'text': 'تعذر الاتصال بالمساعد حالياً: $e'});
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.78,
      decoration: BoxDecoration(
        color: isDark ? TiryakColors.darkSurface : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
              const TiryakLogo(height: 28, iconOnly: true),
              const SizedBox(width: 8),
              const Expanded(child: Text('مساعد ترياق الذكي للأدوية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          const Divider(),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['أين أجد سبينرازا؟', 'معلومات عن إكسجيد', 'شروط حفظ الأنسولين', 'نسيت جرعتي']
                  .map((q) => Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ActionChip(label: Text(q, style: const TextStyle(fontSize: 12)), onPressed: () => _send(q)),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: _msgs.length,
              itemBuilder: (_, i) {
                final m = _msgs[i];
                final isUser = m['isUser'] == true;
                return Align(
                  alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                    decoration: BoxDecoration(
                      color: isUser
                          ? TiryakColors.emerald
                          : (isDark ? TiryakColors.darkBg : TiryakColors.lightBg),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '${m['text']}',
                      style: TextStyle(color: isUser ? Colors.white : null, height: 1.45),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  decoration: const InputDecoration(hintText: 'اكتب سؤالك الدوائي هنا...'),
                  onSubmitted: _send,
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _busy ? null : () => _send(_ctrl.text),
                icon: const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Dedicated Doctor Medical Consultations Hub (Separated cleanly from Pharmacist Rx)
class ConsultationHubSheet extends StatefulWidget {
  final bool initialScrollToReplies;
  const ConsultationHubSheet({super.key, this.initialScrollToReplies = false});

  @override
  State<ConsultationHubSheet> createState() => _ConsultationHubSheetState();
}

class _ConsultationHubSheetState extends State<ConsultationHubSheet> {
  String _selectedDisease = 'الكل';
  String _consultationMode = 'DOCTOR_FOLLOWUP'; // DOCTOR_FOLLOWUP | DOCTOR_NEW_DIAGNOSIS
  String _paymentMethod = 'WALLET'; // WALLET | BANK_DEPOSIT | MONEY_TRANSFER
  String? _selectedDoctorId;
  String _selectedSlot = '18:00';
  final _patientNameCtrl = TextEditingController();
  final _ageCtrl = TextEditingController();
  final _diseaseInputCtrl = TextEditingController();
  final _subjCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _docSearchCtrl = TextEditingController();
  final _payRefCtrl = TextEditingController();
  final _patientNameFocus = FocusNode();
  final _ageFocus = FocusNode();
  final _diseaseFocus = FocusNode();
  final _subjFocus = FocusNode();
  final _payRefFocus = FocusNode();
  final _patientNameKey = GlobalKey();
  final _ageKey = GlobalKey();
  final _diseaseKey = GlobalKey();
  final _subjKey = GlobalKey();
  final _payRefKey = GlobalKey();
  final _payReceiptKey = GlobalKey();
  final _repliesSectionKey = GlobalKey();
  Set<String> _missingFields = {};
  final Map<String, TextEditingController> _replyCtrls = {};
  final _picker = ImagePicker();
  String? _attachmentName;
  String? _attachmentB64;
  String? _payReceiptName;
  String? _payReceiptB64;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final api = context.read<TiryakApiClient>();
    final state = context.read<PatientState>();
    _patientNameCtrl.text = (api.currentUser?['name'] ?? '').toString();
    final dob = state.medicalProfile?['date_of_birth']?.toString();
    if (dob != null && dob.length >= 4) {
      final yr = int.tryParse(dob.substring(0, 4));
      if (yr != null && yr > 1900) {
        _ageCtrl.text = '${DateTime.now().year - yr}';
      }
    }
    if (widget.initialScrollToReplies) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ctx = _repliesSectionKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 280), alignment: 0.05);
        }
      });
    }
  }

  @override
  void dispose() {
    _patientNameCtrl.dispose();
    _ageCtrl.dispose();
    _diseaseInputCtrl.dispose();
    _subjCtrl.dispose();
    _notesCtrl.dispose();
    _docSearchCtrl.dispose();
    _payRefCtrl.dispose();
    _patientNameFocus.dispose();
    _ageFocus.dispose();
    _diseaseFocus.dispose();
    _subjFocus.dispose();
    _payRefFocus.dispose();
    for (final c in _replyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _replyCtrlFor(String id) =>
      _replyCtrls.putIfAbsent(id, () => TextEditingController());

  Future<void> _pickAttachment(ImageSource src) async {
    try {
      final f = await _picker.pickImage(source: src, maxWidth: 1000, imageQuality: 80);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      setState(() {
        _attachmentName = f.name;
        _attachmentB64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر اختيار الملف: $e')));
      }
    }
  }

  List<Map<String, dynamic>> _filterDoctors(List<Map<String, dynamic>> all) {
    final q = _docSearchCtrl.text.trim().toLowerCase();
    return all.where((d) {
      if (!TiryakConstants.doctorMatchesDisease(d, _selectedDisease)) return false;
      if (q.isNotEmpty) {
        final hay = '${d['name']} ${d['specialization']} ${d['bio'] ?? ''} ${d['hospital_or_clinic'] ?? ''}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  (String, Color) _statusMeta(String status) {
    switch (status) {
      case 'PENDING_PAYMENT_VERIFICATION':
        return ('بانتظار مراجعة الإدارة لسند الإيداع', TiryakColors.warning);
      case 'ACCEPTED':
        return ('تم القبول — متاح للمتابعة', TiryakColors.success);
      case 'IN_PROGRESS':
        return ('جارية (يرد الدكتور)', TiryakColors.emerald);
      case 'RESCHEDULED':
        return ('موعد بديل محدد من الدكتور', TiryakColors.cyan);
      case 'REJECTED':
        return ('اعتذر الطبيب (مرفوضة)', TiryakColors.danger);
      case 'COMPLETED':
        return ('مكتملة', TiryakColors.lightMuted);
      case 'REFUNDED':
        return ('ملغاة ومستردة', TiryakColors.warning);
      default:
        return ('بانتظار قبول الطبيب', TiryakColors.warning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final api = context.watch<TiryakApiClient>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final diseaseOptions = [
      'الكل',
      ...TiryakConstants.diseaseSpecialties.map((e) => e['disease'].toString()),
    ];
    final filteredDoctors = _filterDoctors(state.doctors);
    if (filteredDoctors.isEmpty) {
      _selectedDoctorId = null;
    } else if (_selectedDoctorId != null && !filteredDoctors.any((d) => d['id'].toString() == _selectedDoctorId)) {
      _selectedDoctorId = null;
    }
    final activeDoc = _selectedDoctorId == null
        ? <String, dynamic>{}
        : filteredDoctors.firstWhere(
            (d) => d['id'].toString() == _selectedDoctorId,
            orElse: () => <String, dynamic>{},
          );
    final docSlots = (activeDoc['available_slots'] as List?)?.map((e) => e.toString()).toList() ??
        ['16:00', '17:00', '18:00', '19:00', '20:00'];
    if (!docSlots.contains(_selectedSlot) && docSlots.isNotEmpty) {
      _selectedSlot = docSlots.first;
    }

    // Filter strictly doctor consultations (separated cleanly from pharmacist Rx requests!)
    final doctorConsultations = state.consultations
        .where((c) => c['consultation_type'] != 'PHARMACIST_RX_REVIEW')
        .toList();

    final doctorAlertCount = doctorConsultations
        .where((c) => ['ACCEPTED', 'IN_PROGRESS', 'RESCHEDULED', 'REJECTED'].contains(c['status']))
        .length;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.90,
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
              const Expanded(
                child: Text('الاستشارات الطبية ومراجعة الفحوصات',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
              ),
              if (doctorAlertCount > 0)
                TiryakStatusBadge(label: '$doctorAlertCount ردود', color: TiryakColors.cyan, icon: Icons.notifications_active_outlined),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: TiryakColors.cyan.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'هذا القسم مخصص للاستشارات الطبية مع الأطباء المتخصصين فقط (متابعة حالة أو تشخيص جديد وإرسال فحوصات وصور الأدوية). لإرسال روشتة لصيدلية استخدم "اطلب بالروشتة".',
              style: TextStyle(fontSize: 12, height: 1.45),
            ),
          ),
          const SizedBox(height: 12),

          // Step 1: Select Disease Type from Dropdown -> Linked to Doctor Specialty
          DropdownButtonFormField<String>(
            initialValue: diseaseOptions.contains(_selectedDisease) ? _selectedDisease : 'الكل',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: '1) اختر نوع المرض / التخصص المطلوب *',
              prefixIcon: Icon(Icons.medical_information_outlined, color: TiryakColors.emerald),
            ),
            items: diseaseOptions
                .map((d) => DropdownMenuItem<String>(
                      value: d,
                      child: Text(d == 'الكل' ? 'جميع الأمراض والتخصصات الطبية' : d, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (v) => setState(() {
              _selectedDisease = v ?? 'الكل';
              _selectedDoctorId = null;
              if (_selectedDisease != 'الكل') {
                _diseaseInputCtrl.text = _selectedDisease;
              }
            }),
          ),
          const SizedBox(height: 10),

          // Optional quick search by doctor name
          TextField(
            controller: _docSearchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'بحث سريع باسم الدكتور...',
              prefixIcon: const Icon(Icons.person_search_rounded),
              isDense: true,
              suffixIcon: _docSearchCtrl.text.isNotEmpty
                  ? IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _docSearchCtrl.clear()))
                  : null,
            ),
          ),
          const SizedBox(height: 10),

          // Step 2: Matching Specialist Doctors List
          const Text('2) الأطباء المتخصصون في هذا المرض (اختر الطبيب المناسب):',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          if (filteredDoctors.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('لا يوجد أطباء متاحون لهذا التخصص حالياً؛ اختر تخصصاً آخر أو جميع التخصصات.',
                  style: TextStyle(color: TiryakColors.danger, fontSize: 12.5)),
            )
          else
            ...filteredDoctors.map((d) {
              final isSelected = d['id'].toString() == _selectedDoctorId;
              final fee = _consultationMode == 'DOCTOR_FOLLOWUP' ? d['follow_up_fee_yer'] : d['consultation_fee_yer'];
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: isSelected ? TiryakColors.emerald : TiryakColors.lightBorder,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: ListTile(
                  dense: true,
                  onTap: () => setState(() => _selectedDoctorId = d['id'].toString()),
                  leading: CircleAvatar(
                    backgroundColor: (isSelected ? TiryakColors.emerald : TiryakColors.cyan).withValues(alpha: 0.14),
                    child: Icon(Icons.medical_services_rounded,
                        color: isSelected ? TiryakColors.emerald : TiryakColors.cyan, size: 19),
                  ),
                  title: Text('${d['name']} (${d['governorate']})',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  subtitle: Text(
                    'التخصص: ${d['specialization']} • ${d['hospital_or_clinic']}\nالرسوم: $fee ر.ي • خبرة ${d['years_of_experience']} سنة',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  isThreeLine: true,
                  trailing: isSelected
                      ? const Icon(Icons.check_circle_rounded, color: TiryakColors.emerald)
                      : const Icon(Icons.radio_button_unchecked, color: TiryakColors.lightMuted),
                ),
              );
            }),

          // Step 3: Patient Details Window/Form appears clearly when doctor is chosen
          if (_selectedDoctorId != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: TiryakColors.emerald.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '3) بيانات المريض وتفاصيل الاستشارة لـ ${activeDoc['name'] ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: TiryakColors.emerald),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: _patientNameKey,
                          focusNode: _patientNameFocus,
                          controller: _patientNameCtrl,
                          onChanged: (_) => setState(() => _missingFields.remove('patientName')),
                          decoration: TiryakFormValidator.withError(
                            const InputDecoration(labelText: 'اسم المريض *', isDense: true),
                            hasError: _missingFields.contains('patientName'),
                            errorText: 'يرجى إدخال اسم المريض',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: _ageKey,
                          focusNode: _ageFocus,
                          controller: _ageCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() => _missingFields.remove('age')),
                          decoration: TiryakFormValidator.withError(
                            const InputDecoration(labelText: 'العمر *', isDense: true),
                            hasError: _missingFields.contains('age'),
                            errorText: 'أدخل العمر',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: _diseaseKey,
                    focusNode: _diseaseFocus,
                    controller: _diseaseInputCtrl,
                    onChanged: (_) => setState(() => _missingFields.remove('disease')),
                    decoration: TiryakFormValidator.withError(
                      const InputDecoration(labelText: 'نوع المرض / الحالة الصحية *', isDense: true),
                      hasError: _missingFields.contains('disease'),
                      errorText: 'يرجى كتابة نوع المرض أو الحالة',
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text('نوع الاستشارة المطلوبة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'DOCTOR_FOLLOWUP', label: Text('متابعة لحالة مريض')),
                      ButtonSegment(value: 'DOCTOR_NEW_DIAGNOSIS', label: Text('تشخيص جديد')),
                    ],
                    selected: {_consultationMode},
                    onSelectionChanged: (s) => setState(() => _consultationMode = s.first),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey('slot_$_selectedDoctorId'),
                    initialValue: _selectedSlot,
                    decoration: const InputDecoration(labelText: 'الموعد المفضل للجلسة', isDense: true),
                    items: docSlots.map((s) => DropdownMenuItem(value: s, child: Text('الساعة $s'))).toList(),
                    onChanged: (v) => setState(() => _selectedSlot = v ?? docSlots.first),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: _subjKey,
                    focusNode: _subjFocus,
                    controller: _subjCtrl,
                    onChanged: (_) => setState(() => _missingFields.remove('subject')),
                    decoration: TiryakFormValidator.withError(
                      const InputDecoration(labelText: 'ملخص/عنوان الاستشارة *', isDense: true),
                      hasError: _missingFields.contains('subject'),
                      errorText: 'يرجى كتابة عنوان أو ملخص الاستشارة',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _notesCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'الأعراض، الأدوية الحالية، أو تفاصيل الفحص'),
                  ),
                  const SizedBox(height: 10),
                  const Text('إرفاق صورة فحوصات أو صور الأدوية (اختياري):',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickAttachment(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text('تصوير الفحص/الدواء'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pickAttachment(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined, size: 18),
                          label: const Text('من المعرض'),
                        ),
                      ),
                    ],
                  ),
                  if (_attachmentName != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: TiryakStatusBadge(
                        label: 'تم إرفاق: $_attachmentName',
                        color: TiryakColors.success,
                        icon: Icons.check_circle_outline,
                      ),
                    ),
                  const Divider(height: 20),
                  Builder(builder: (_) {
                    final fee = ((_consultationMode == 'DOCTOR_FOLLOWUP'
                                ? activeDoc['follow_up_fee_yer']
                                : activeDoc['consultation_fee_yer']) as num?)
                            ?.toDouble() ??
                        0;
                    final walletBal = ((state.wallet?['available_balance']) as num?)?.toDouble() ?? 0;
                    final pAcc = state.platformAccounts ?? {};
                    final bankName = (pAcc['bankName'] ?? 'بنك الكريمي للتمويل الأصغر').toString();
                    final accName = (pAcc['bankAccountName'] ?? 'منصة ترياق للرعاية الدوائية').toString();
                    final accNo = (pAcc['bankAccountNumber'] ?? '3099887766').toString();
                    final recName = (pAcc['transferReceiverName'] ?? 'الإدارة المالية - منصة ترياق').toString();
                    final recPhone = (pAcc['transferReceiverPhone'] ?? '770000001').toString();
                    final copyVal = _paymentMethod == 'BANK_DEPOSIT' ? accNo : recPhone;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'رسوم الاستشارة: ${fee.round()} ر.ي (محفوظة بالضمان وتُسترد خلال 48 ساعة إذا لم يرد الدكتور)',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: TiryakColors.emerald),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              label: Text('محفظة ترياق (${walletBal.round()} ر.ي)', style: const TextStyle(fontSize: 11.5)),
                              selected: _paymentMethod == 'WALLET',
                              onSelected: (_) => setState(() => _paymentMethod = 'WALLET'),
                            ),
                            ChoiceChip(
                              label: const Text('إيداع حساب المنصة', style: TextStyle(fontSize: 11.5)),
                              selected: _paymentMethod == 'BANK_DEPOSIT',
                              onSelected: (_) => setState(() => _paymentMethod = 'BANK_DEPOSIT'),
                            ),
                            ChoiceChip(
                              label: const Text('حوالة مالية للمنصة', style: TextStyle(fontSize: 11.5)),
                              selected: _paymentMethod == 'MONEY_TRANSFER',
                              onSelected: (_) => setState(() => _paymentMethod = 'MONEY_TRANSFER'),
                            ),
                          ],
                        ),
                        if (_paymentMethod == 'WALLET' && walletBal < fee)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'رصيد المحفظة الحالي غير كافٍ (${walletBal.round()} < ${fee.round()} ر.ي). يمكنك شحن المحفظة من "ملفي الصحي" أو الدفع بسند إيداع/حوالة مباشرة.',
                              style: const TextStyle(fontSize: 11.5, color: TiryakColors.danger, fontWeight: FontWeight.w600),
                            ),
                          ),
                        if (_paymentMethod == 'BANK_DEPOSIT' || _paymentMethod == 'MONEY_TRANSFER') ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: TiryakColors.cyan.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _paymentMethod == 'BANK_DEPOSIT'
                                      ? 'حساب منصة ترياق: $accName ($bankName)'
                                      : 'مستلم الحوالة للمنصة: $recName',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  _paymentMethod == 'BANK_DEPOSIT' ? 'رقم الحساب: $accNo' : 'رقم الهاتف: $recPhone',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: TiryakColors.emerald),
                                ),
                                TextButton.icon(
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(text: copyVal));
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم نسخ: $copyVal')));
                                  },
                                  icon: const Icon(Icons.copy_rounded, size: 14),
                                  label: const Text('نسخ الرقم', style: TextStyle(fontSize: 11.5)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: _payRefKey,
                            focusNode: _payRefFocus,
                            controller: _payRefCtrl,
                            onChanged: (_) => setState(() => _missingFields.remove('payRef')),
                            decoration: TiryakFormValidator.withError(
                              const InputDecoration(labelText: 'رقم سند الإيداع / الحوالة *', isDense: true),
                              hasError: _missingFields.contains('payRef'),
                              errorText: 'يرجى إدخال رقم سند الإيداع أو الحوالة',
                            ),
                          ),
                          const SizedBox(height: 6),
                          TiryakRequiredSection(
                            key: _payReceiptKey,
                            hasError: _missingFields.contains('payReceipt'),
                            errorText: 'مطلوب تصوير أو إرفاق صورة سند الإيداع/الحوالة',
                            child: Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      final f = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1000, imageQuality: 80);
                                      if (f == null) return;
                                      final b = await f.readAsBytes();
                                      setState(() {
                                        _payReceiptName = f.name;
                                        _payReceiptB64 = 'data:image/jpeg;base64,${base64Encode(b)}';
                                        _missingFields.remove('payReceipt');
                                      });
                                    },
                                    icon: const Icon(Icons.camera_alt_outlined, size: 16),
                                    label: const Text('تصوير السند', style: TextStyle(fontSize: 11.5)),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      final f = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1000, imageQuality: 80);
                                      if (f == null) return;
                                      final b = await f.readAsBytes();
                                      setState(() {
                                        _payReceiptName = f.name;
                                        _payReceiptB64 = 'data:image/jpeg;base64,${base64Encode(b)}';
                                        _missingFields.remove('payReceipt');
                                      });
                                    },
                                    icon: const Icon(Icons.upload_file_rounded, size: 16),
                                    label: const Text('إرفاق السند *', style: TextStyle(fontSize: 11.5)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_payReceiptName != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: TiryakStatusBadge(label: 'سند الدفع مرفق: $_payReceiptName', color: TiryakColors.success),
                            ),
                        ],
                      ],
                    );
                  }),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.send_rounded),
                    onPressed: _busy
                        ? null
                        : () async {
                            if (!api.isAuthenticated) {
                              TiryakFormValidator.showBanner(context, 'يرجى تسجيل الدخول أولاً لإرسال الاستشارة الطبية');
                              return;
                            }
                            final messenger = ScaffoldMessenger.of(context);
                            final pName = _patientNameCtrl.text.trim();
                            final ageVal = int.tryParse(_ageCtrl.text.trim()) ?? 0;
                            final disease = _diseaseInputCtrl.text.trim().isNotEmpty
                                ? _diseaseInputCtrl.text.trim()
                                : (_selectedDisease == 'الكل' ? '' : _selectedDisease);
                            final subj = _subjCtrl.text.trim();
                            final isTransfer = _paymentMethod == 'BANK_DEPOSIT' || _paymentMethod == 'MONEY_TRANSFER';
                            final fee = ((_consultationMode == 'DOCTOR_FOLLOWUP'
                                        ? activeDoc['follow_up_fee_yer']
                                        : activeDoc['consultation_fee_yer']) as num?)
                                    ?.toDouble() ??
                                0;
                            final walletBal = ((state.wallet?['available_balance']) as num?)?.toDouble() ?? 0;

                            final ok = TiryakFormValidator.validateAndFocus(
                              context,
                              onMissingIds: (ids) => setState(() => _missingFields = ids),
                              checks: [
                                TiryakFieldCheck(
                                  id: 'patientName',
                                  label: 'اسم المريض',
                                  isMissing: pName.isEmpty,
                                  focusNode: _patientNameFocus,
                                  key: _patientNameKey,
                                ),
                                TiryakFieldCheck(
                                  id: 'age',
                                  label: 'عمر المريض',
                                  isMissing: ageVal <= 0,
                                  focusNode: _ageFocus,
                                  key: _ageKey,
                                ),
                                TiryakFieldCheck(
                                  id: 'disease',
                                  label: 'نوع المرض / الحالة الصحية',
                                  isMissing: disease.isEmpty,
                                  focusNode: _diseaseFocus,
                                  key: _diseaseKey,
                                ),
                                TiryakFieldCheck(
                                  id: 'subject',
                                  label: 'ملخص/عنوان الاستشارة',
                                  isMissing: subj.isEmpty,
                                  focusNode: _subjFocus,
                                  key: _subjKey,
                                ),
                                if (isTransfer) ...[
                                  TiryakFieldCheck(
                                    id: 'payRef',
                                    label: 'رقم سند الإيداع / الحوالة',
                                    isMissing: _payRefCtrl.text.trim().isEmpty,
                                    focusNode: _payRefFocus,
                                    key: _payRefKey,
                                  ),
                                  TiryakFieldCheck(
                                    id: 'payReceipt',
                                    label: 'صورة سند الإيداع / الحوالة',
                                    isMissing: _payReceiptB64 == null || _payReceiptB64!.isEmpty,
                                    key: _payReceiptKey,
                                  ),
                                ],
                              ],
                            );
                            if (!ok) return;

                            if (_paymentMethod == 'WALLET' && walletBal < fee) {
                              TiryakFormValidator.showBanner(
                                context,
                                'رصيد المحفظة الحالي (${walletBal.round()} ر.ي) غير كافٍ لدفع الرسوم (${fee.round()} ر.ي). اشحن المحفظة أو اختر الإيداع/الحوالة.',
                              );
                              return;
                            }

                            setState(() => _busy = true);
                            try {
                              await api.post('/consultations', {
                                'consultationType': _consultationMode,
                                'doctorId': _selectedDoctorId,
                                'paymentMethod': _paymentMethod,
                                'paymentReference': _payRefCtrl.text.trim(),
                                'paymentReceiptImageUrl': _payReceiptB64 ?? '',
                                'patientName': pName,
                                'patientAge': _ageCtrl.text.trim(),
                                'diseaseCategory': disease,
                                'subject': subj,
                                'symptomsOrNotes': _notesCtrl.text.trim(),
                                'attachmentUrl': _attachmentB64,
                                'scheduledSlot': _selectedSlot,
                              });
                              await state.loadPrivateData();
                              _subjCtrl.clear();
                              _notesCtrl.clear();
                              _payRefCtrl.clear();
                              setState(() {
                                _attachmentName = null;
                                _attachmentB64 = null;
                                _payReceiptName = null;
                                _payReceiptB64 = null;
                                _missingFields = {};
                              });
                              if (!context.mounted) return;
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(_paymentMethod == 'WALLET'
                                      ? 'تم حجز الرسوم بالضمان وإرسال الاستشارة للدكتور بنجاح!'
                                      : 'تم إرسال سند الدفع للمراجعة؛ ستُحوّل الاستشارة للدكتور فور التحقق!'),
                                  backgroundColor: TiryakColors.success,
                                ),
                              );
                            } catch (e) {
                              if (context.mounted) {
                                TiryakFormValidator.showBanner(context, '$e');
                              }
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    label: Text(api.isAuthenticated ? 'إرسال الطلب للدكتور الآن' : 'يرجى تسجيل الدخول أولاً'),
                  ),
                ],
              ),
            ),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('اختر اسماً من قائمة الأطباء أعلاه لفتح نافذة تسجيل بيانات المريض وإرسال الاستشارة.',
                  style: TextStyle(fontSize: 12, color: TiryakColors.lightMuted)),
            ),

          if (doctorConsultations.isNotEmpty) ...[
            const Divider(height: 28),
            Text('استشاراتك الطبية وردود الأطباء',
                key: _repliesSectionKey,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            ...doctorConsultations.asMap().entries.map((entry) {
              final idx = entry.key;
              final c = entry.value;
              final msgs = (c['messages'] as List?) ?? [];
              final status = (c['status'] ?? 'PENDING').toString();
              final meta = _statusMeta(status);
              final modeText = c['consultation_type'] == 'DOCTOR_FOLLOWUP' ? 'متابعة حالة' : 'تشخيص جديد';
              final docName = c['doctor_name'] ?? 'طبيب مختص';
              final replyCtrl = _replyCtrlFor(c['id'].toString());
              final resched = (c['rescheduled_at'] ?? '').toString();
              final rejReason = (c['rejection_reason'] ?? '').toString();
              final canChat = !['COMPLETED', 'REFUNDED', 'CANCELLED', 'REJECTED'].contains(status);

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ExpansionTile(
                  initiallyExpanded: widget.initialScrollToReplies && idx == 0,
                  title: Text('${c['subject']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$modeText • $docName (${c['specialization'] ?? ''})', style: const TextStyle(fontSize: 12)),
                      const SizedBox(height: 4),
                      TiryakStatusBadge(label: meta.$1, color: meta.$2),
                    ],
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (resched.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: TiryakColors.cyan.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: TiryakColors.cyan),
                              ),
                              child: Text(
                                'موعد الدخول المحدد من الدكتور: $resched (يمكنك الدخول والمتابعة في هذا الوقت)',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                              ),
                            ),
                          if (rejReason.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: TiryakColors.danger.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: TiryakColors.danger),
                              ),
                              child: Text(
                                'سبب اعتذار الطبيب: $rejReason',
                                style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.danger, fontSize: 12.5),
                              ),
                            ),
                          ...msgs.map((m) => Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: m['senderRole'] == 'DOCTOR'
                                      ? TiryakColors.emerald.withValues(alpha: 0.10)
                                      : (isDark ? TiryakColors.darkBg : TiryakColors.lightBg),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text('${m['senderName']}: ${m['text']}', style: const TextStyle(fontSize: 13)),
                              )),
                          if ((c['doctor_summary'] ?? '').toString().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('التوصية النهائية: ${c['doctor_summary']}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald)),
                            ),
                          if (canChat) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: replyCtrl,
                                    decoration: const InputDecoration(hintText: 'اكتب ردك أو أضف استفساراً للدكتور...', isDense: true),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                IconButton.filled(
                                  icon: const Icon(Icons.send_rounded),
                                  onPressed: () async {
                                    if (replyCtrl.text.trim().isEmpty) return;
                                    await api.post('/consultations/${c['id']}/messages', {'text': replyCtrl.text.trim()});
                                    replyCtrl.clear();
                                    await state.loadPrivateData();
                                  },
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () => showDialog(
                                context: context,
                                builder: (_) => TiryakQrPreviewDialog(
                                  title: 'تذكرة الاستشارة الطبية',
                                  badgeText: 'موعد: ${resched.isNotEmpty ? resched : (c['scheduled_slot'] ?? '18:00')}',
                                  qrData: jsonEncode({
                                    'type': 'TIRYAK_CONSULTATION_TICKET',
                                    'id': c['id'],
                                    'subject': c['subject'],
                                    'doctor': c['doctor_name'],
                                    'slot': resched.isNotEmpty ? resched : c['scheduled_slot'],
                                  }),
                                  subtitle: 'اعرض هذه التذكرة عند مراجعة الطبيب لربطها بملف الاستشارة.',
                                ),
                              ),
                              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                              label: const Text('تذكرة الموعد QR'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

/// Auth Login / Quick Demo / Register Sheet
class PatientAuthSheet extends StatefulWidget {
  final VoidCallback onSuccess;
  const PatientAuthSheet({super.key, required this.onSuccess});

  @override
  State<PatientAuthSheet> createState() => _PatientAuthSheetState();
}

class _PatientAuthSheetState extends State<PatientAuthSheet> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _nameFocus = FocusNode();
  final _emailFocus = FocusNode();
  final _passFocus = FocusNode();
  final _nameKey = GlobalKey();
  final _emailKey = GlobalKey();
  final _passKey = GlobalKey();
  Set<String> _missingFields = {};
  bool _isRegister = false;
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _nameCtrl.dispose();
    _nameFocus.dispose();
    _emailFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ok = TiryakFormValidator.validateAndFocus(
      context,
      onMissingIds: (ids) => setState(() => _missingFields = ids),
      checks: [
        if (_isRegister)
          TiryakFieldCheck(
            id: 'name',
            label: 'الاسم الكامل',
            isMissing: _nameCtrl.text.trim().isEmpty,
            focusNode: _nameFocus,
            key: _nameKey,
          ),
        TiryakFieldCheck(
          id: 'email',
          label: 'البريد الإلكتروني',
          isMissing: _emailCtrl.text.trim().isEmpty,
          focusNode: _emailFocus,
          key: _emailKey,
        ),
        TiryakFieldCheck(
          id: 'pass',
          label: 'كلمة المرور',
          isMissing: _passCtrl.text.isEmpty,
          focusNode: _passFocus,
          key: _passKey,
        ),
      ],
    );
    if (!ok) return;

    final api = context.read<TiryakApiClient>();
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final res = _isRegister
          ? await api.post('/auth/register', {
              'name': _nameCtrl.text.trim(),
              'email': _emailCtrl.text.trim(),
              'password': _passCtrl.text,
            })
          : await api.post('/auth/login', {
              'email': _emailCtrl.text.trim(),
              'password': _passCtrl.text,
            });
      await api.saveSession(res['token'], Map<String, dynamic>.from(res['user']));
      widget.onSuccess();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _err = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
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
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: TiryakLogo(height: 54)),
            const SizedBox(height: 12),
            if (_err != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_err!, style: const TextStyle(color: TiryakColors.danger, fontWeight: FontWeight.bold)),
              ),
            if (_isRegister) ...[
              TextField(
                key: _nameKey,
                focusNode: _nameFocus,
                controller: _nameCtrl,
                onChanged: (_) => setState(() => _missingFields.remove('name')),
                decoration: TiryakFormValidator.withError(
                  const InputDecoration(labelText: 'الاسم الكامل *'),
                  hasError: _missingFields.contains('name'),
                ),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: _emailKey,
              focusNode: _emailFocus,
              controller: _emailCtrl,
              onChanged: (_) => setState(() => _missingFields.remove('email')),
              decoration: TiryakFormValidator.withError(
                const InputDecoration(labelText: 'البريد الإلكتروني *'),
                hasError: _missingFields.contains('email'),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: _passKey,
              focusNode: _passFocus,
              controller: _passCtrl,
              obscureText: true,
              onChanged: (_) => setState(() => _missingFields.remove('pass')),
              decoration: TiryakFormValidator.withError(
                const InputDecoration(labelText: 'كلمة المرور *'),
                hasError: _missingFields.contains('pass'),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'جاري الدخول...' : (_isRegister ? 'إنشاء حساب مريض' : 'تسجيل الدخول')),
            ),
            TextButton(
              onPressed: () => setState(() => _isRegister = !_isRegister),
              child: Text(_isRegister ? 'لدي حساب بالفعل' : 'إنشاء حساب جديد'),
            ),
          ],
        ),
      ),
    );
  }
}
