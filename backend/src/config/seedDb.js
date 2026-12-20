const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const { pool } = require('./db');
const { initDb } = require('./initDb');
const { signPrescription } = require('../services/rxCryptoService');
const { canonicalJson } = require('../services/auditChainService');

function sha256(str) {
  return crypto.createHash('sha256').update(str).digest('hex');
}

async function seedDb() {
  await initDb();
  const client = await pool.connect();

  try {
    await client.query('BEGIN');

    const adminEmail = (process.env.ADMIN_EMAIL || 'admin@tiryak.ye').trim().toLowerCase();
    const adminPass = (process.env.ADMIN_PASSWORD || '').trim() || 'Trk#Adm94!2026';

    // 1. Core Users (Patient, Doctors 1..6, Pharmacists 1 & 2, Admin) - Dedicated Private Test Passwords
    const users = [
      ['usr_pat_1', 'أحمد محمد الحميري', 'patient@tiryak.ye', '771234567', 'PATIENT', 'Trk#Pat33@2026'],
      ['usr_doc_1', 'د. سارة عبدالله السقاف', 'doctor@tiryak.ye', '772345678', 'DOCTOR', 'Trk#Doc71@2026'],
      ['usr_doc_2', 'د. خالد يحيى المتوكل', 'doctor2@tiryak.ye', '733456789', 'DOCTOR', 'Trk#Doc72@2026'],
      ['usr_doc_3', 'د. مازن عبدالرحمن الأهدل', 'doctor3@tiryak.ye', '773112244', 'DOCTOR', 'Trk#Doc73@2026'],
      ['usr_doc_4', 'د. ندى علي الشامي', 'doctor4@tiryak.ye', '734998877', 'DOCTOR', 'Trk#Doc74@2026'],
      ['usr_doc_5', 'د. وليد محمد الصبري', 'doctor5@tiryak.ye', '775223311', 'DOCTOR', 'Trk#Doc75@2026'],
      ['usr_doc_6', 'د. أروى غالب العريقي', 'doctor6@tiryak.ye', '736445522', 'DOCTOR', 'Trk#Doc76@2026'],
      ['usr_phm_1', 'ص. طارق علي الشرجبي', 'pharmacist@tiryak.ye', '774567890', 'PHARMACIST', 'Trk#Phm51@2026'],
      ['usr_phm_2', 'ص. منى سالم باوزير', 'pharmacist.aden@tiryak.ye', '735678901', 'PHARMACIST', 'Trk#Phm52@2026'],
      ['usr_adm_1', 'إدارة منصة ترياق', adminEmail, '770000001', 'ADMIN', adminPass],
    ];

    for (const [id, name, email, phone, role, plainPass] of users) {
      const hashToUse = await bcrypt.hash(plainPass, 10);
      await client.query(
        `INSERT INTO users (id, name, email, phone, role, password_hash, is_active)
         VALUES ($1, $2, $3, $4, $5, $6, TRUE)
         ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, role = EXCLUDED.role, email = EXCLUDED.email, password_hash = EXCLUDED.password_hash`,
        [id, name, email, phone, role, hashToUse]
      );
    }

    // 2. Comprehensive Patient Medical Profile (with past diseases, allergies, prior meds)
    await client.query(
      `INSERT INTO patients (
        id, user_id, date_of_birth, gender, blood_type, weight_kg, governorate, address,
        emergency_contact_name, emergency_contact_phone,
        rare_diseases, chronic_conditions, drug_allergies, previous_medications, medical_documents
      ) VALUES (
        'pat_1', 'usr_pat_1', '1998-05-14', 'ذكر', 'O+', 64.5, 'صنعاء', 'شارع الزبيري - أمام المستشفى الجمهوري',
        'محمد الحميري (الأب)', '771112233',
        $1::jsonb, $2::jsonb, $3::jsonb, $4::jsonb, $5::jsonb
      ) ON CONFLICT (id) DO NOTHING`,
      [
        JSON.stringify(['بيتا ثلاسيميا الكبرى (Beta Thalassemia Major)']),
        JSON.stringify(['ارتفاع ضغط الدم الخفيف']),
        JSON.stringify(['البنسلين (Penicillin)', 'السلفوناميدات (Sulfonamides)']),
        JSON.stringify([
          { name: 'إكسجيد 500 ملغ (Exjade)', period: '2024 - الآن', note: 'خافض حديد يومي' },
          { name: 'حمض الفوليك 5 ملغ', period: '2022 - الآن', note: 'دعم يومي' },
          { name: 'أموكسيسيلين', period: '2021 (توقف بسبب حساسية)', note: 'سبب طفحاً جلدياً' }
        ]),
        JSON.stringify([
          { title: 'تحليل مخزون الحديد (Serum Ferritin)', date: '2026-11-20', lab: 'مختبرات العولقي - صنعاء', summary: 'Ferritin: 1450 ng/mL' },
          { title: 'فحص تخطيط القلب السنوي', date: '2026-10-12', lab: 'مستشفى الثورة العام', summary: 'النتيجة طبيعية مستقرة' }
        ])
      ]
    );

    // 3. Specialist Doctors with Schedules & Fees
    await client.query(
      `INSERT INTO doctors (
        id, user_id, license_number, specialization, hospital_or_clinic, governorate,
        years_of_experience, consultation_fee_yer, follow_up_fee_yer, available_slots, is_verified, bio
      ) VALUES
      ('doc_1', 'usr_doc_1', 'MED-YE-4410', 'أمراض الدم الوراثية والنادرة', 'مركز الثلاسيميا وأمراض الدم - صنعاء', 'صنعاء', 14, 4000, 2000,
       '["16:00","16:30","17:00","18:00","19:00","20:00"]'::jsonb, TRUE,
       'استشارية أمراض الدم الوراثية والثلاسيميا، خبرة 14 عاماً في متابعة البروتوكولات العلاجية عن بُعد.'),
      ('doc_2', 'usr_doc_2', 'MED-YE-5192', 'الأعصاب والأمراض النادرة', 'المستشفى الاستشاري - عدن', 'عدن', 11, 4500, 2200,
       '["09:30","10:30","18:30","19:30","20:30"]'::jsonb, TRUE,
       'أخصائي أمراض الأعصاب والضمور العضلي الشوكي ومتابعة الجرعات البيولوجية.'),
      ('doc_3', 'usr_doc_3', 'MED-YE-6304', 'السكري والغدد الصماء والأمراض المزمنة', 'مستشفى جامعة العلوم والتكنولوجيا - صنعاء', 'صنعاء', 16, 3500, 1800,
       '["10:00","11:00","16:00","17:30","19:00"]'::jsonb, TRUE,
       'استشاري السكري وضغط الدم وضبط جرعات الأنسولين ومراجعة التحاليل الدورية.'),
      ('doc_4', 'usr_doc_4', 'MED-YE-7120', 'الأمراض الصدرية والتليف الكيسي والحساسية', 'مستشفى اليمن الدولي - تعز', 'تعز', 9, 3800, 1900,
       '["09:00","11:30","17:00","18:30","20:00"]'::jsonb, TRUE,
       'أخصائية الأمراض الصدرية والتليف الكيسي ومتابعة العلاجات الاستنشاقية والتنفسية.'),
      ('doc_5', 'usr_doc_5', 'MED-YE-8215', 'طب الأطفال والأمراض الوراثية', 'مستشفى السبعين للأمومة والطفولة - أمانة العاصمة (صنعاء)', 'أمانة العاصمة (صنعاء)', 12, 3500, 1800,
       '["09:00","12:00","17:00","19:00"]'::jsonb, TRUE,
       'استشاري طب الأطفال والأمراض الوراثية والتمثيل الغذائي ومتابعة جرعات الأطفال.'),
      ('doc_6', 'usr_doc_6', 'MED-YE-9310', 'المناعة والحساسية والأمراض المزمنة', 'المستشفى الجمهوري - حضرموت - المكلا', 'حضرموت - المكلا', 10, 3600, 1800,
       '["10:00","16:30","18:00","20:00"]'::jsonb, TRUE,
       'أخصائية أمراض المناعة والحساسية والروماتيزم والعلاجات البيولوجية.')
      ON CONFLICT (id) DO NOTHING`
    );

    // 4. Verified Pharmacies across Yemen with Real Coordinates, Cold-Chain Tiers & Bank/Transfer Payout Info
    const pharmacies = [
      ['pharm_sanaa_1', 'صيدلية النخبة التخصصية', 'PH-SA-101', 'صنعاء', 'شارع الستين الجنوبي - جوار مستشفى العلوم', '01-445566', '24 ساعة', true, 'TIER_2_IOT', 'IOT-KEY-SANAA-01', 15.3522, 44.1856, 4.9,
       'صيدلية النخبة التخصصية', 'بنك الكريمي للتمويل الأصغر', '3011224455', 'طارق علي الشرجبي', '774567890'],
      ['pharm_sanaa_2', 'صيدلية الشفاء المركزي', 'PH-SA-102', 'صنعاء', 'شارع حدة - جولة المصباحي', '01-223344', '8 ص - 12 م', true, 'TIER_1_MANUAL', null, 15.3324, 44.2055, 4.7,
       'صيدلية الشفاء المركزي', 'بنك التضامن (محفظة / حساب)', '4022335566', 'عادل محمد السالمي', '771998877'],
      ['pharm_aden_1', 'صيدلية المنار للرعاية النادرة', 'PH-AD-201', 'عدن', 'خور مكسر - الشارع الرئيسي', '02-234567', '24 ساعة', true, 'TIER_2_IOT', 'IOT-KEY-ADEN-01', 12.8012, 45.0335, 4.9,
       'صيدلية المنار للرعاية النادرة', 'بنك القطيبي الإسلامي / الكريمي', '5033446677', 'منى سالم باوزير', '735678901'],
      ['pharm_taiz_1', 'صيدلية الحياة التخصصية', 'PH-TZ-301', 'تعز', 'شارع جمال عبد الناصر', '04-212233', '8 ص - 11 م', true, 'TIER_1_MANUAL', null, 13.5776, 44.0178, 4.8,
       'صيدلية الحياة التخصصية', 'بنك الكريمي / النجم للصرافة', '6044557788', 'فؤاد سعيد الحاج', '773221144'],
      ['pharm_mukalla_1', 'صيدلية حضرموت للأدوية الحيوية', 'PH-MK-401', 'حضرموت - المكلا', 'الديس - الشارع العام', '05-304050', '24 ساعة', true, 'TIER_2_IOT', 'IOT-KEY-MK-01', 14.5425, 49.1242, 4.8,
       'صيدلية حضرموت للأدوية الحيوية', 'بنك العمقي / الكريمي', '7055668899', 'سالم عوض باحميد', '770112299'],
      ['pharm_ibb_1', 'صيدلية اللواء الأخضر', 'PH-IB-501', 'إب', 'شارع تعز - الدائري الغربي', '04-405060', '8 ص - 11 م', false, 'TIER_1_MANUAL', null, 13.9667, 44.1833, 4.6,
       'صيدلية اللواء الأخضر', 'بنك الكريمي للتمويل الأصغر', '8066779900', 'نبيل يحيى الجرادي', '772889900'],
    ];

    for (const [id, name, lic, gov, addr, phone, hrs, cold, tier, iotKey, lat, lng, rating, bAccName, bName, bAccNo, tRecName, tRecPhone] of pharmacies) {
      await client.query(
        `INSERT INTO pharmacies (
          id, name, license_no, governorate, address, phone, working_hours,
          cold_chain_equipped, cold_chain_tier, iot_device_key, latitude, longitude, rating,
          bank_account_name, bank_name, bank_account_number, transfer_receiver_name, transfer_receiver_phone, is_verified
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,TRUE)
        ON CONFLICT (id) DO UPDATE SET
          bank_account_name = COALESCE(NULLIF(pharmacies.bank_account_name, ''), EXCLUDED.bank_account_name),
          bank_name = COALESCE(NULLIF(pharmacies.bank_name, ''), EXCLUDED.bank_name),
          bank_account_number = COALESCE(NULLIF(pharmacies.bank_account_number, ''), EXCLUDED.bank_account_number),
          transfer_receiver_name = COALESCE(NULLIF(pharmacies.transfer_receiver_name, ''), EXCLUDED.transfer_receiver_name),
          transfer_receiver_phone = COALESCE(NULLIF(pharmacies.transfer_receiver_phone, ''), EXCLUDED.transfer_receiver_phone)`,
        [id, name, lic, gov, addr, phone, hrs, cold, tier, iotKey, lat, lng, rating, bAccName, bName, bAccNo, tRecName, tRecPhone]
      );
    }

    await client.query(
      `INSERT INTO pharmacists (id, user_id, pharmacy_id, license_number, is_verified)
       VALUES
       ('phm_1', 'usr_phm_1', 'pharm_sanaa_1', 'PHM-YE-901', TRUE),
       ('phm_2', 'usr_phm_2', 'pharm_aden_1', 'PHM-YE-902', TRUE)
       ON CONFLICT (id) DO NOTHING`
    );

    // 5. Rich Rare, Chronic & Everyday Medicines (with true scientific-name alternatives!)
    const meds = [
      [
        'med_spinraza', 'سبينرازا 12 ملغ (نوسينيرسين)', 'Spinraza 12mg', 'Nusinersen', 'أدوية نادرة',
        'ضمور العضلات الشوكي (SMA)', 'حقن في السائل الشوكي - كل 4 أشهر', '12mg / 5ml',
        'يُحقن داخل القناة الشوكية في مركز متخصص فقط.', 'تبريد طبي صارم (2°م - 8°م) - يمنع التجميد',
        2.0, 8.0, true, true, true, 480000,
        ['نقص الصفيحات الدموية الحاد', 'اضطرابات التخثر الشديدة'],
        [{ drug: 'وارفارين / مميعات الدم', severity: 'HIGH', warning: 'يزيد خطر النزيف عند الحقن النخاعي' }]
      ],
      [
        'med_exjade', 'إكسجيد 500 ملغ (ديفيراسيروكس)', 'Exjade 500mg', 'Deferasirox', 'أدوية نادرة',
        'تراكم الحديد لدى مرضى الثلاسيميا الكبرى', 'أقراص تذوب في الماء - مرة يومياً قبل الأكل', '500mg',
        'يُذاب القرص في كوب ماء ويُشرب فوراً.', 'يحفظ في درجة حرارة الغرفة (أقل من 25°م)',
        15.0, 25.0, false, true, true, 65000,
        ['الفشل الكلوي المتقدم', 'قرحة المعدة النشطة'],
        [{ drug: 'بروفين / أيبوبروفين', severity: 'MODERATE', warning: 'قد يرفع خطر تهيج المعدة وتأثر الكلى' }]
      ],
      [
        'med_desferal', 'ديسفيرال 500 ملغ (بديل خافض حديد)', 'Desferal 500mg', 'Deferasirox', 'أدوية نادرة',
        'تراكم الحديد لدى مرضى الثلاسيميا', 'قارورة حقن/محلول يومي', '500mg',
        'بديل علاجي فعال لحالات الثلاسيميا عند تعذر توفر إكسجيد.', 'يحفظ في مكان بارد وجاف',
        15.0, 25.0, false, true, true, 42000,
        ['الفشل الكلوي الشديد'],
        []
      ],
      [
        'med_trikafta', 'تريكافتا (علاج التليف الكيسي)', 'Trikafta', 'Elexacaftor / Tezacaftor / Ivacaftor', 'أدوية نادرة',
        'التليف الكيسي (Cystic Fibrosis)', 'قرصان صباحاً + قرص مساءً مع وجبة دهنية', '100/50/75mg',
        'يجب تناوله مع وجبة تحتوي دهوناً صحية.', 'يحفظ في درجة حرارة الغرفة (20°م - 25°م)',
        15.0, 25.0, false, true, true, 320000,
        ['قصور الكبد الحاد'],
        [{ drug: 'ريفامبيسين', severity: 'HIGH', warning: 'تداخل إنزيمي كبدي قوي' }]
      ],
      [
        'med_insulin', 'أنسولين لانتوس طويل المفعول', 'Lantus SoloStar', 'Insulin Glargine', 'أمراض مزمنة',
        'السكري النوع الأول والثاني', 'حقنة تحت الجلد مرة واحدة يومياً', '100 IU/ml',
        'يُبدّل موضع الحقن يومياً ولا يُرج القلم.', 'تبريد طبي (2°م - 8°م) قبل الفتح',
        2.0, 8.0, true, true, false, 11500,
        ['هبوط السكر الحاد'],
        [{ drug: 'كونكور', severity: 'MODERATE', warning: 'قد يخفي أعراض هبوط السكر' }]
      ],
      [
        'med_mixtard', 'أنسولين ميكستارد 30/70', 'Mixtard 30 HM', 'Insulin Glargine', 'أمراض مزمنة',
        'تنظيم السكر لمرضى السكري', 'حقنة قبل الوجبة بـ 30 دقيقة', '100 IU/ml',
        'بديل متاح لتنظيم سكر الدم تحت إشراف الطبيب.', 'تبريد طبي (2°م - 8°م)',
        2.0, 8.0, true, true, false, 8900,
        ['هبوط السكر الحاد'],
        []
      ],
      [
        'med_concor', 'كونكور 5 ملغ (بيسوبرولول)', 'Concor 5mg', 'Bisoprolol', 'أمراض مزمنة',
        'ارتفاع ضغط الدم وتنظيم ضربات القلب', 'قرص واحد صباحاً', '5mg',
        'لا توقف الدواء فجأة دون استشارة الطبيب.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, true, false, 5200,
        ['بطء القلب الشديد'],
        []
      ],
      [
        'med_bisoheart', 'بيسوهارت 5 ملغ (بديل كونكور)', 'Bisoheart 5mg', 'Bisoprolol', 'أمراض مزمنة',
        'ضغط الدم والقلب', 'قرص واحد صباحاً', '5mg',
        'نفس المادة العلمية لدواء كونكور بسعر اقتصادي.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, true, false, 3400,
        ['بطء القلب الشديد'],
        []
      ],
      [
        'med_amoxil', 'أموكسيل 500 ملغ (أموكسيسيلين)', 'Amoxil 500mg', 'Amoxicillin', 'مضادات حيوية',
        'الالتهابات البكتيرية والحلق', 'كبسولة كل 8 ساعات لمدة 7 أيام', '500mg',
        'يُكمل الكورس كاملاً.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, true, false, 3200,
        ['حساسية البنسلين'],
        [{ drug: 'البنسلين (Penicillin)', severity: 'CRITICAL', warning: 'خطر صدمة تحسسية لمرضى حساسية البنسلين' }]
      ],
      [
        'med_augmentin', 'أوغمنتين 1 جم (أموكسيسيلين + كلافولانيك)', 'Augmentin 1g', 'Amoxicillin', 'مضادات حيوية',
        'الالتهابات البكتيرية التنفسية', 'قرص كل 12 ساعة بعد الأكل', '1000mg',
        'مضاد حيوي واسع الطيف بديل قوي لأموكسيل.', 'يحفظ في مكان جاف',
        15.0, 25.0, false, true, false, 6800,
        ['حساسية البنسلين'],
        [{ drug: 'البنسلين (Penicillin)', severity: 'CRITICAL', warning: 'ممنوع لمرضى حساسية البنسلين' }]
      ],
      [
        'med_brufen', 'بروفين 400 ملغ (أيبوبروفين)', 'Brufen 400mg', 'Ibuprofen', 'مسكنات وخافض حرارة',
        'تسكين الألم والحمى والالتهاب', 'قرص بعد الأكل كل 8 ساعات', '400mg',
        'لا يؤخذ على معدة فارغة.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, false, false, 2100,
        ['قرحة المعدة', 'الفشل الكلوي'],
        [{ drug: 'إكسجيد / ديفيراسيروكس', severity: 'MODERATE', warning: 'التزامن مع خافضات الحديد قد يؤذي المعدة' }]
      ],
      [
        'med_panadol', 'بنادول أدفانس 500 ملغ', 'Panadol Advance', 'Paracetamol', 'مسكنات وخافض حرارة',
        'تسكين الصداع وخفض الحرارة بأمان للمعدة', 'قرصان عند اللزوم حتى 4 مرات', '500mg',
        'مسكن آمن للمعدة كبديل للبروفين.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, false, false, 1800,
        ['فشل الكبد الحاد'],
        []
      ],
      [
        'med_nexium', 'نيكسيوم 40 ملغ (إيزوميبرازول)', 'Nexium 40mg', 'Esomeprazole', 'الجهاز الهضمي',
        'ارتجاع المريء وقرحة المعدة', 'قرص قبل الإفطار بنصف ساعة', '40mg',
        'يؤخذ على معدة فارغة صباحاً.', 'يحفظ في درجة حرارة الغرفة',
        15.0, 25.0, false, false, false, 6200,
        [],
        []
      ],
      [
        'med_vitd3', 'فيتامين د3 5000 وحدة دولية', 'Vitamin D3 5000 IU', 'Cholecalciferol', 'فيتامينات ومكملات',
        'دعم المناعة والعظام ونقص فيتامين د', 'كبسولة يومياً بعد الغداء', '5000 IU',
        'يفضل تناوله بعد وجبة دهنية.', 'يحفظ في مكان جاف وبارد',
        15.0, 25.0, false, false, false, 4500,
        ['ارتفاع الكالسيوم الشديد'],
        []
      ]
    ];

    for (const m of meds) {
      const barcode = `628100${String(meds.indexOf(m) + 101).padStart(4, '0')}`;
      await client.query(
        `INSERT INTO medicines (
          id, name_ar, name_en, scientific_name, category, rare_disease_target,
          dosage_form, strength, usage_instructions, storage_condition,
          storage_min_c, storage_max_c, requires_cold_chain, requires_prescription, is_rare_medicine,
          reference_price_yer, barcode, contraindications, drug_interactions
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18::jsonb,$19::jsonb)
        ON CONFLICT (id) DO UPDATE SET
          category = EXCLUDED.category,
          barcode = COALESCE(medicines.barcode, EXCLUDED.barcode)`,
        [...m.slice(0, 16), barcode, JSON.stringify(m[16]), JSON.stringify(m[17])]
      );
    }

    // 6. Pharmacy Inventory (with cost_price & expiry_date) + Granular FEFO Batches
    const invRows = [
      ['inv_1', 'pharm_sanaa_1', 'med_spinraza', 410000, 475000, 0, 4, '2027-03-15'],
      ['inv_2', 'pharm_sanaa_1', 'med_exjade', 51000, 64000, 5, 18, '2027-06-30'],
      ['inv_3', 'pharm_sanaa_1', 'med_insulin', 8800, 11200, 0, 35, '2027-01-20'],
      ['inv_4', 'pharm_sanaa_1', 'med_brufen', 1450, 2000, 0, 80, '2027-11-01'],
      ['inv_5', 'pharm_sanaa_1', 'med_vitd3', 3200, 4400, 10, 50, '2027-10-15'],
      ['inv_15', 'pharm_sanaa_1', 'med_panadol', 1200, 1750, 0, 120, '2028-02-01'],
      ['inv_16', 'pharm_sanaa_1', 'med_concor', 3900, 5100, 0, 40, '2027-08-20'],
      ['inv_17', 'pharm_sanaa_1', 'med_nexium', 4600, 6000, 0, 30, '2027-09-10'],
      ['inv_18', 'pharm_sanaa_1', 'med_desferal', 33000, 41500, 0, 6, '2027-04-01'],
      ['inv_6', 'pharm_sanaa_2', 'med_exjade', 52000, 66000, 0, 10, '2027-07-01'],
      ['inv_7', 'pharm_sanaa_2', 'med_amoxil', 2200, 3100, 0, 60, '2027-12-01'],
      ['inv_8', 'pharm_sanaa_2', 'med_brufen', 1500, 2100, 0, 100, '2027-10-01'],
      ['inv_19', 'pharm_sanaa_2', 'med_bisoheart', 2400, 3300, 0, 55, '2028-01-15'],
      ['inv_20', 'pharm_sanaa_2', 'med_augmentin', 5100, 6700, 0, 25, '2027-05-15'],
      ['inv_9', 'pharm_aden_1', 'med_spinraza', 415000, 480000, 0, 3, '2027-05-01'],
      ['inv_10', 'pharm_aden_1', 'med_trikafta', 270000, 315000, 0, 5, '2027-08-10'],
      ['inv_11', 'pharm_aden_1', 'med_insulin', 8600, 11000, 0, 40, '2027-04-20'],
      ['inv_21', 'pharm_aden_1', 'med_mixtard', 6800, 8800, 0, 30, '2027-06-15'],
      ['inv_12', 'pharm_taiz_1', 'med_exjade', 52000, 65000, 0, 8, '2027-09-01'],
      ['inv_13', 'pharm_taiz_1', 'med_insulin', 9000, 11800, 0, 22, '2027-03-01'],
      ['inv_22', 'pharm_taiz_1', 'med_panadol', 1250, 1800, 0, 90, '2028-01-01'],
      ['inv_14', 'pharm_mukalla_1', 'med_trikafta', 275000, 320000, 0, 2, '2027-07-20'],
      ['inv_23', 'pharm_ibb_1', 'med_bisoheart', 2450, 3400, 0, 45, '2027-11-11'],
    ];

    for (const [id, phId, mId, cost, price, disc, qty, exp] of invRows) {
      await client.query(
        `INSERT INTO pharmacy_inventory (id, pharmacy_id, medicine_id, cost_price, unit_price, discount_percent, stock_quantity, expiry_date, is_available)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,TRUE)
         ON CONFLICT (id) DO UPDATE SET
           cost_price = EXCLUDED.cost_price,
           expiry_date = EXCLUDED.expiry_date`,
        [id, phId, mId, cost, price, disc, qty, exp]
      );
    }

    // Seed sample POS Sales & Expenses for Pharmacy Accounting Demo
    await client.query(
      `INSERT INTO pos_sales (
        id, invoice_number, pharmacy_id, cashier_user_id, customer_name, payment_method,
        items, subtotal, discount_amount, total_amount, total_cost, net_profit, notes
      ) VALUES (
        'pos_seed_1', 'INV-2026-10001', 'pharm_sanaa_1', 'usr_phm_1', 'عميل مباشر - صنعاء', 'CASH',
        $1::jsonb, 15200, 0, 15200, 11200, 4000, 'فاتورة كاشير مباشرة'
      ) ON CONFLICT (id) DO NOTHING`,
      [JSON.stringify([
        { medicineId: 'med_insulin', nameAr: 'أنسولين لانتوس طويل المفعول', quantity: 1, unitPrice: 11200, costPrice: 8800, lineTotal: 11200 },
        { medicineId: 'med_brufen', nameAr: 'بروفين 400 ملغ (أيبوبروفين)', quantity: 2, unitPrice: 2000, costPrice: 1200, lineTotal: 4000 }
      ])]
    );

    await client.query(
      `INSERT INTO accounting_expenses (id, pharmacy_id, title, category, amount, notes, recorded_by)
       VALUES ('exp_seed_1', 'pharm_sanaa_1', 'صيانة نظام الطاقة الشمسية للثلاجة', 'ELECTRICITY_SOLAR', 12000, 'فحص البطاريات ومنظم الشحن', 'ص. طارق الشرجبي')
       ON CONFLICT (id) DO NOTHING`
    );

    const batches = [
      ['bat_1', 'pharm_sanaa_1', 'med_spinraza', 'SPZ-2026-A1', 4, 4, '2027-03-15', 4.4, 4.6, 'SAFE', 'QR-BAT-SPZ-A1'],
      ['bat_2', 'pharm_sanaa_1', 'med_exjade', 'EXJ-2026-B4', 18, 18, '2027-06-30', 21.0, 21.5, 'SAFE', 'QR-BAT-EXJ-B4'],
      ['bat_3', 'pharm_sanaa_1', 'med_insulin', 'INS-2026-C2', 35, 35, '2027-01-20', 4.8, 4.9, 'SAFE', 'QR-BAT-INS-C2'],
      ['bat_4', 'pharm_aden_1', 'med_trikafta', 'TRK-2026-D9', 5, 5, '2027-08-10', 22.0, 22.0, 'SAFE', 'QR-BAT-TRK-D9'],
      ['bat_5', 'pharm_aden_1', 'med_spinraza', 'SPZ-2026-E3', 3, 3, '2027-05-01', 4.2, 4.3, 'SAFE', 'QR-BAT-SPZ-E3'],
    ];

    for (const b of batches) {
      await client.query(
        `INSERT INTO pharmacy_batches (
          id, pharmacy_id, medicine_id, batch_no, quantity, remaining_quantity, expiry_date,
          arrival_temp_c, mkt_celsius, thermal_status, qr_code_token
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) ON CONFLICT (id) DO NOTHING`,
        b
      );
    }

    // 7. Initial Cold-Chain Telemetry Logs (last 6 hours realistic readings)
    const now = Date.now();
    const temps = [4.2, 4.4, 4.6, 4.3, 4.5, 4.7];
    for (let i = 0; i < temps.length; i++) {
      const ts = new Date(now - (temps.length - i) * 3600 * 1000).toISOString();
      await client.query(
        `INSERT INTO cold_chain_logs (
          id, pharmacy_id, unit_name, temperature_c, humidity_percent, solar_battery_percent,
          source_tier, is_excursion, excursion_minutes, recorded_by, recorded_at
        ) VALUES ($1, 'pharm_sanaa_1', 'ثلاجة الأدوية البيولوجية #1', $2, 42.0, $3, 'TIER_2_IOT', FALSE, 0, 'ESP32-Sensor-01', $4)
        ON CONFLICT (id) DO NOTHING`,
        [`cc_seed_${i + 1}`, temps[i], 96 - i * 2, ts]
      );
    }

    // 8. Seed Signed e-Prescription (RSA-SHA256 verifiable online & offline!)
    const rxCore = {
      rxCode: 'RX-2026-1042',
      patientId: 'pat_1',
      patientName: 'أحمد محمد الحميري',
      doctorId: 'doc_1',
      doctorName: 'د. سارة عبدالله السقاف',
      doctorLicense: 'MED-YE-4410',
      diagnosis: 'متابعة الثلاسيميا الكبرى - تجديد جرعة خافض الحديد',
      items: [{ medicineId: 'med_exjade', medicineName: 'إكسجيد 500 ملغ (Exjade)', dosage: 'قرص واحد صباحاً قبل الأكل', quantity: 1 }],
      expiresAt: '2027-01-30T23:59:59.000Z',
    };
    const { signature: sig, qrPayload } = signPrescription(rxCore);

    await client.query(
      `INSERT INTO prescriptions (
        id, rx_code, patient_id, doctor_id, diagnosis, items, is_urgent, notes,
        dispense_pin, hmac_signature, qr_payload, status, expires_at
      ) VALUES (
        'rx_seed_1', 'RX-2026-1042', 'pat_1', 'doc_1', $1, $2::jsonb, FALSE,
        'يرجى صرف العبوة والتأكد من فحص وظائف الكلى شهرياً', '4829', $3, $4::jsonb, 'ISSUED', '2027-01-30T23:59:59.000Z'
      ) ON CONFLICT (id) DO UPDATE SET
        hmac_signature = EXCLUDED.hmac_signature,
        qr_payload = EXCLUDED.qr_payload`,
      [rxCore.diagnosis, JSON.stringify(rxCore.items), sig, JSON.stringify(qrPayload)]
    );

    // 8b. Seed Wallets for Escrow & Wallet Payments
    await client.query(
      `INSERT INTO wallets (user_id, available_balance, held_balance) VALUES
       ('usr_pat_1', 50000, 2000),
       ('usr_doc_1', 0, 0),
       ('usr_doc_2', 0, 0),
       ('usr_doc_3', 0, 0),
       ('usr_doc_4', 0, 0),
       ('usr_doc_5', 0, 0),
       ('usr_doc_6', 0, 0),
       ('usr_adm_1', 0, 0)
       ON CONFLICT (user_id) DO NOTHING`
    );

    // 9. Seed Consultation + Reminders + Initial Hash-Chained Audit Entry
    await client.query(
      `INSERT INTO consultations (
        id, patient_id, doctor_id, consultation_type, subject, symptoms_or_notes,
        scheduled_slot, fee_yer, escrow_status, status, max_messages, used_messages, messages, expires_at
      ) VALUES (
        'cons_seed_1', 'pat_1', 'doc_1', 'DOCTOR_LAB_REVIEW',
        'مراجعة نتيجة مخزون الحديد (Serum Ferritin = 1450)',
        'أجريت التحليل اليوم في صنعاء وأرغب في التأكد هل أستمر على نفس جرعة إكسجيد 500 ملغ.',
        '18:00', 2000, 'HELD', 'SCHEDULED', 10, 1,
        $1::jsonb, NOW() + INTERVAL '48 hours'
      ) ON CONFLICT (id) DO NOTHING`,
      [JSON.stringify([{ senderRole: 'PATIENT', senderName: 'أحمد محمد الحميري', text: 'مرفق نتيجة فحص Ferritin: 1450 ng/mL، هل أواصل على جرعة 500 ملغ؟', sentAt: new Date().toISOString() }])]
    );

    await client.query(
      `INSERT INTO reminders (id, user_id, medicine_name, dosage, time_of_day, food_relation, is_active, taken_dates)
       VALUES
       ('rem_1', 'usr_pat_1', 'إكسجيد 500 ملغ', 'قرص واحد مذاب في الماء', '07:30', 'قبل الإفطار بـ 30 دقيقة', TRUE, '["2026-12-13","2026-12-14"]'::jsonb),
       ('rem_2', 'usr_pat_1', 'حمض الفوليك 5 ملغ', 'قرص واحد', '14:00', 'بعد الغداء', TRUE, '["2026-12-14"]'::jsonb)
       ON CONFLICT (id) DO NOTHING`
    );

    // Genesis Hash-Chained Audit Log
    const existingAudit = await client.query('SELECT COUNT(*)::int AS cnt FROM audit_logs');
    if (existingAudit.rows[0].cnt === 0) {
      const genesisPrev = '0'.repeat(64);
      const details = { system: 'Tiryak v2.0', note: 'Genesis Audit Anchor' };
      const entryHash = sha256(`${genesisPrev}|SYSTEM_INIT|platform|${canonicalJson(details)}`);
      await client.query(
        `INSERT INTO audit_logs (id, user_id, action, resource, details, prev_hash, entry_hash)
         VALUES ('audit_genesis', 'usr_adm_1', 'SYSTEM_INIT', 'platform', $1::jsonb, $2, $3)`,
        [JSON.stringify(details), genesisPrev, entryHash]
      );
    }

    await client.query('COMMIT');
    console.log('[Tiryak DB] Seed data committed cleanly.');
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

if (require.main === module) {
  seedDb()
    .then(() => process.exit(0))
    .catch((err) => {
      console.error('[Tiryak DB] Seed failed:', err);
      process.exit(1);
    });
}

module.exports = { seedDb };
