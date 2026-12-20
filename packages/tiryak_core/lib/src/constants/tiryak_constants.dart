/// Shared Domain Constants & Helpers across Patient, Pharmacy, and Doctor/Admin Apps
class TiryakConstants {
  static const List<String> yemenGovernorates = [
    'الكل',
    'أمانة العاصمة (صنعاء)',
    'صنعاء',
    'عدن',
    'تعز',
    'الحديدة',
    'إب',
    'ذمار',
    'حضرموت - المكلا',
    'المهرة',
    'شبوة',
    'أبين',
    'لحج',
    'الضالع',
    'البيضاء',
    'مأرب',
    'الجوف',
    'حجة',
    'عمران',
    'صعدة',
    'المحويت',
    'ريمة',
    'سقطرى',
  ];

  static const Map<String, List<double>> governorateCoords = {
    'أمانة العاصمة (صنعاء)': [15.3547, 44.2067],
    'صنعاء': [15.3694, 44.1910],
    'عدن': [12.7855, 45.0187],
    'تعز': [13.5795, 44.0209],
    'الحديدة': [14.7979, 42.9545],
    'إب': [13.9667, 44.1833],
    'ذمار': [14.5426, 44.4051],
    'حضرموت - المكلا': [14.5425, 49.1242],
    'المهرة': [16.2079, 52.1760],
    'شبوة': [14.5377, 46.8319],
    'أبين': [13.1287, 45.3807],
    'لحج': [13.0567, 44.8819],
    'الضالع': [13.6957, 44.7314],
    'البيضاء': [13.9852, 45.5727],
    'مأرب': [15.4620, 45.3250],
    'الجوف': [16.1667, 44.7833],
    'حجة': [15.6917, 43.6028],
    'عمران': [15.6594, 43.9439],
    'صعدة': [16.9402, 43.7639],
    'المحويت': [15.4701, 43.5448],
    'ريمة': [14.6820, 43.7111],
    'سقطرى': [12.6488, 54.0189],
  };

  /// Maps patient-selectable disease categories to doctor specialization keywords
  static const List<Map<String, dynamic>> diseaseSpecialties = [
    {
      'disease': 'الثلاسيميا وأمراض الدم الوراثية',
      'specialty': 'أمراض الدم الوراثية والنادرة',
      'keywords': ['دم', 'ثلاسيميا', 'وراثية', 'إكسجيد'],
    },
    {
      'disease': 'الأعصاب والضمور العضلي (SMA)',
      'specialty': 'الأعصاب والأمراض النادرة',
      'keywords': ['أعصاب', 'ضمور', 'عضلي', 'sma', 'سبينرازا'],
    },
    {
      'disease': 'السكري والغدد الصماء وضغط الدم',
      'specialty': 'السكري والغدد الصماء والأمراض المزمنة',
      'keywords': ['سكري', 'غدد', 'ضغط', 'مزمنة', 'أنسولين'],
    },
    {
      'disease': 'الأمراض الصدرية والتليف الكيسي',
      'specialty': 'الأمراض الصدرية والتليف الكيسي والحساسية',
      'keywords': ['صدرية', 'تليف', 'كيسي', 'تنفس', 'حساسية'],
    },
    {
      'disease': 'طب الأطفال والأمراض الوراثية',
      'specialty': 'طب الأطفال والأمراض الوراثية',
      'keywords': ['أطفال', 'تمثيل', 'وراثية', 'طفل'],
    },
    {
      'disease': 'المناعة والحساسية والروماتيزم',
      'specialty': 'المناعة والحساسية والأمراض المزمنة',
      'keywords': ['مناعة', 'حساسية', 'روماتيزم', 'بيولوجية'],
    },
  ];

  static bool doctorMatchesDisease(Map<String, dynamic> doctor, String disease) {
    if (disease.isEmpty || disease == 'الكل') return true;
    final entry = diseaseSpecialties.firstWhere(
      (e) => e['disease'] == disease,
      orElse: () => const <String, dynamic>{},
    );
    final hay =
        '${doctor['specialization'] ?? ''} ${doctor['bio'] ?? ''} ${doctor['hospital_or_clinic'] ?? ''}'.toLowerCase();
    final spec = (entry['specialty'] ?? '').toString().toLowerCase();
    if (spec.isNotEmpty && hay.contains(spec)) return true;
    final kws = (entry['keywords'] as List?)?.cast<String>() ?? disease.toLowerCase().split(' ');
    return kws.any((k) => k.isNotEmpty && hay.contains(k.toLowerCase()));
  }

  static String paymentMethodLabel(String method) {
    switch (method) {
      case 'CASH_ON_DELIVERY':
        return 'كاش وقت الاستلام';
      case 'BANK_DEPOSIT':
        return 'إيداع إلى حساب';
      case 'MONEY_TRANSFER':
        return 'حوالة مالية';
      case 'WALLET':
        return 'محفظة ترياق';
      case 'BANK_TRANSFER':
        return 'حوالة / إيداع بنكي';
      default:
        return method;
    }
  }
}
