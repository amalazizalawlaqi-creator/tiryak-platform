const { GoogleGenAI } = require('@google/genai');
const { pool } = require('../config/db');
const { GEMINI_API_KEY, GEMINI_MODEL } = require('../config/env');

let _aiClient = null;
function getGeminiClient() {
  if (!GEMINI_API_KEY) return null;
  if (!_aiClient) {
    _aiClient = new GoogleGenAI({ apiKey: GEMINI_API_KEY });
  }
  return _aiClient;
}

function normalizeMedicalText(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670]/g, '') // strip Arabic diacritics
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .trim();
}

function levenshtein(a, b) {
  if (Math.abs(a.length - b.length) > 2) return 99;
  const dp = Array.from({ length: a.length + 1 }, (_, i) => [i]);
  for (let j = 1; j <= b.length; j++) dp[0][j] = j;
  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      dp[i][j] = Math.min(
        dp[i - 1][j] + 1,
        dp[i][j - 1] + 1,
        dp[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1)
      );
    }
  }
  return dp[a.length][b.length];
}

function fuzzyIncludes(haystack, term) {
  const h = normalizeMedicalText(haystack);
  const t = normalizeMedicalText(term);
  if (!t) return false;
  if (h.includes(t)) return true;
  if (t.length < 4) return false;
  const words = h.split(/[\s,،.؛()/+-]+/).filter((w) => w.length >= 4);
  return words.some((w) => levenshtein(w, t) <= 1);
}

const LOCAL_CLINICAL_GUIDES = [
  {
    keywords: ['سبينرازا', 'spinraza', 'نوسينيرسين', 'ضمور', 'sma'],
    title: 'سبينرازا (Spinraza / Nusinersen)',
    reply:
      '• الاستخدام: علاج الضمور العضلي الشوكي (SMA).\n' +
      '• سلسلة التبريد: يجب حفظه بين 2°م و 8°م بعيداً عن الضوء، ويُمنع تجميده نهائياً.\n' +
      '• التنبيه: يُعطى بالحقن النخاعي في مركز طبي متخصص تحت إشراف طبيب الأعصاب.',
  },
  {
    keywords: ['إكسجيد', 'exjade', 'ثلاسيميا', 'حديد', 'deferasirox'],
    title: 'إكسجيد (Exjade / Deferasirox)',
    reply:
      '• الاستخدام: التخلص من الحديد الزائد لدى مرضى الثلاسيميا الكبرى.\n' +
      '• طريقة التناول: يُذاب القرص في كوب ماء قبل الأكل بـ 30 دقيقة مرة يومياً.\n' +
      '• المتابعة: يُنصح بفحص مخزون الحديد (Ferritin) ووظائف الكلى بانتظام.',
  },
  {
    keywords: ['تريكافتا', 'trikafta', 'تليف كيسي', 'cystic'],
    title: 'تريكافتا (Trikafta)',
    reply:
      '• الاستخدام: علاج التليف الكيسي (Cystic Fibrosis).\n' +
      '• طريقة التناول: يؤخذ مع وجبة تحتوي على دهون صحية (مثل الحليب أو الزيتون) لزيادة الامتصاص.\n' +
      '• التخزين: في درجة حرارة الغرفة (20°م - 25°م).',
  },
  {
    keywords: ['أنسولين', 'لانتوس', 'insulin', 'lantus', 'سكري'],
    title: 'الأنسولين وسلسلة التبريد',
    reply:
      '• قبل الفتح: يحفظ في الثلاجة (2°م - 8°م) ولا يوضع في الفريزر.\n' +
      '• بعد الفتح: يمكن حفظ القلم المستخدم في حرارة معتدلة أقل من 25°م لمدة 28 يوماً.',
  },
  {
    keywords: ['تبريد', 'كهرباء', 'شمسية', 'ثلاجة', 'حرارة', 'mkt'],
    title: 'بروتوكول سلسلة التبريد الذكي في ترياق',
    reply:
      '• تراقب منصة ترياق ثلاجات الصيدليات المعتمدة على مدار الساعة وتستخدم معادلة MKT العلمية.\n' +
      '• عند البحث عن دواء مبرد، يعطي النظام أولوية للصيدليات ذات التبريد الآمن (SAFE).',
  },
  {
    keywords: ['نسيت', 'جرعة', 'missed'],
    title: 'التعامل مع الجرعات المنسية',
    reply:
      '• تناول الجرعة فور تذكرها إلا إذا اقترب موعد الجرعة التالية.\n' +
      '• لا تضاعف الجرعة أبداً لتعويض جرعة فائتة، واستخدم منبه ترياق لتجنب النسيان.',
  },
];

async function retrieveLiveCatalogContext(query) {
  const q = normalizeMedicalText(query);
  const terms = q.split(/[\s,،.؛?!]+/).filter((t) => t.length >= 2).slice(0, 8);

  const medsRes = await pool.query(`
    SELECT m.id, m.name_ar, m.name_en, m.scientific_name, m.rare_disease_target,
           m.dosage_form, m.storage_condition, m.requires_cold_chain, m.requires_prescription,
           m.reference_price_yer, m.barcode, m.contraindications, m.drug_interactions,
           COALESCE(
             json_agg(
               json_build_object(
                 'pharmacyId', ph.id,
                 'pharmacyName', ph.name,
                 'governorate', ph.governorate,
                 'price', ROUND(pi.unit_price * (1 - pi.discount_percent / 100.0)),
                 'stock', pi.stock_quantity,
                 'coldChainEquipped', ph.cold_chain_equipped
               )
             ) FILTER (WHERE pi.id IS NOT NULL AND pi.is_available = TRUE AND pi.stock_quantity > 0 AND ph.is_verified = TRUE),
             '[]'::json
           ) AS available_offers
    FROM medicines m
    LEFT JOIN pharmacy_inventory pi ON m.id = pi.medicine_id
    LEFT JOIN pharmacies ph ON pi.pharmacy_id = ph.id
    GROUP BY m.id
  `);

  const allMeds = medsRes.rows;
  const matched = allMeds.filter((m) => {
    const hay = `${m.name_ar} ${m.name_en} ${m.scientific_name} ${m.rare_disease_target} ${m.barcode || ''}`;
    return terms.some((t) => fuzzyIncludes(hay, t));
  });

  return { matched, allMeds };
}

async function askClinicalAssistant(query, patientProfile = null) {
  const { matched, allMeds } = await retrieveLiveCatalogContext(query);
  const ai = getGeminiClient();

  if (ai) {
    try {
      const catalogContext = (matched.length > 0 ? matched : allMeds.slice(0, 5)).map((m) => ({
        nameAr: m.name_ar,
        nameEn: m.name_en,
        scientificName: m.scientific_name,
        target: m.rare_disease_target,
        storage: m.storage_condition,
        requiresPrescription: m.requires_prescription,
        offers: m.available_offers,
      }));

      const profileSummary = patientProfile
        ? {
            rareDiseases: patientProfile.rare_diseases,
            chronicConditions: patientProfile.chronic_conditions,
            drugAllergies: patientProfile.drug_allergies,
          }
        : null;

      const systemPrompt =
        `أنت المساعد الطبي الذكي لمنصة "ترياق" للأدوية النادرة وسلسلة التبريد في اليمن.\n` +
        `أجب بالعربية بوضوح وبساطة للمريض، والتزم الصدق التام استناداً إلى بيانات الدليل والمخزون الحقيقي المرفق أدناه (لا تخترع أسعاراً أو صيدليات غير موجودة).\n` +
        `تذكر: لا تقدم تشخيصاً طبياً نهائياً؛ وجّه المريض لاستشارة الطبيب المختص عند اللزوم.\n` +
        `بيانات الكتالوج والمخزون المتاح الآن: ${JSON.stringify(catalogContext)}\n` +
        (profileSummary ? `ملف المريض الصحي: ${JSON.stringify(profileSummary)}` : '');

      const response = await ai.models.generateContent({
        model: GEMINI_MODEL,
        contents: `${systemPrompt}\n\nسؤال المريض: ${query}`,
      });

      if (response && response.text) {
        return {
          mode: 'GEMINI_RAG',
          reply: response.text.trim(),
          matchedMedicines: matched.map((m) => ({
            id: m.id,
            nameAr: m.name_ar,
            nameEn: m.name_en,
            offers: m.available_offers,
          })),
        };
      }
    } catch (err) {
      console.warn('[Tiryak AI] Gemini fallback triggered:', err.message);
    }
  }

  // Offline / Local Hybrid RAG Fallback (always works with zero 503!)
  const parts = [];
  if (matched.length > 0) {
    for (const m of matched.slice(0, 3)) {
      const offers = Array.isArray(m.available_offers) ? m.available_offers : [];
      const offerSummary =
        offers.length > 0
          ? offers.map((o) => `• ${o.pharmacyName} (${o.governorate}) — ${o.price} ر.ي (متوفر: ${o.stock})`).join('\n')
          : '• غير متوفر حالياً في المخزون — يمكنك إرسال نداء طوارئ SOS لتوفيره.';
      parts.push(
        `💊 **${m.name_ar}** (${m.name_en})\n` +
          `الاستخدام: ${m.rare_disease_target}\n` +
          `التخزين: ${m.storage_condition}\n` +
          `التوفر الفعلي في الصيدليات:\n${offerSummary}`
      );
    }
  }

  const lowerQ = String(query || '').toLowerCase();
  const guideHit = LOCAL_CLINICAL_GUIDES.find((g) => g.keywords.some((k) => lowerQ.includes(k)));
  if (guideHit) {
    parts.push(`🩺 **${guideHit.title}**\n${guideHit.reply}`);
  }

  if (parts.length === 0) {
    parts.push(
      'أهلاً بك في مساعد «ترياق» الدوائي. استناداً إلى قاعدة البيانات الحالية:\n' +
        '• يمكنك سؤالي عن أي دواء (مثل: سبينرازا، إكسجيد، تريكافتا، أنسولين، بروفين) لمعرفة التوفر والأسعار والتخزين.\n' +
        '• أو اسألني عن شروط التبريد، الجرعات المنسية، أو تداخلات أدويتك المسجلة في ملفك الصحي.'
    );
  }

  return {
    mode: 'LOCAL_HYBRID_RAG',
    reply: parts.join('\n\n'),
    matchedMedicines: matched.map((m) => ({
      id: m.id,
      nameAr: m.name_ar,
      nameEn: m.name_en,
      offers: m.available_offers,
    })),
  };
}

async function scanPrescriptionOrMedicineImage(imageBase64, mimeType = 'image/jpeg', hintText = '') {
  const medsRes = await pool.query(
    'SELECT id, name_ar, name_en, scientific_name, dosage_form, strength, reference_price_yer, requires_prescription, barcode FROM medicines'
  );
  const allMeds = medsRes.rows;

  const ai = getGeminiClient();
  let extractedText = hintText || '';
  let detectedNames = [];
  let mode = 'LOCAL_TEXT_MATCH';

  if (ai && imageBase64) {
    try {
      const cleanBase64 = imageBase64.includes(',') ? imageBase64.split(',').pop() : imageBase64;
      const catalogList = allMeds.map((m) => `${m.name_ar} | ${m.name_en} | ${m.scientific_name}`).join('\n');
      const prompt =
        'أنت قارئ طبي دقيق للوصفات وعلب الأدوية (بالعربية والإنجليزية وخط اليد).\n' +
        'استخرج أسماء الأدوية والجرعات الظاهرة في الصورة وأرجع JSON فقط بالصيغة:\n' +
        '{"extractedText":"...","detectedMedicines":["..."],"dosageNotes":"..."}\n' +
        `قائمة الأدوية المرجعية للمساعدة في المطابقة:\n${catalogList}`;

      const response = await ai.models.generateContent({
        model: GEMINI_MODEL,
        contents: [
          {
            role: 'user',
            parts: [
              { text: prompt },
              { inlineData: { mimeType, data: cleanBase64 } },
            ],
          },
        ],
      });

      const raw = (response.text || '').replace(/```json|```/g, '').trim();
      const parsed = JSON.parse(raw);
      extractedText = parsed.extractedText || raw;
      detectedNames = Array.isArray(parsed.detectedMedicines) ? parsed.detectedMedicines : [];
      mode = 'GEMINI_VISION';
    } catch (err) {
      console.warn('[Tiryak Vision] Gemini fallback:', err.message);
    }
  }

  // Match extracted/hint text or barcode against catalog (with Arabic/fuzzy matching)
  const searchPool = normalizeMedicalText([extractedText, ...detectedNames, hintText].join(' '));
  const matchedMedicines = allMeds.filter((m) => {
    if (m.barcode && searchPool.includes(String(m.barcode).toLowerCase())) return true;
    const tokens = [
      m.name_ar,
      m.name_en,
      m.scientific_name,
      ...m.name_en.split(/\s+/),
      ...m.name_ar.split(/\s+/),
    ]
      .map(normalizeMedicalText)
      .filter((t) => t.length >= 3);
    return tokens.some((t) => fuzzyIncludes(searchPool, t));
  });

  return {
    mode,
    extractedText,
    detectedNames,
    matchedMedicines,
  };
}

module.exports = { askClinicalAssistant, scanPrescriptionOrMedicineImage, normalizeMedicalText, fuzzyIncludes };
