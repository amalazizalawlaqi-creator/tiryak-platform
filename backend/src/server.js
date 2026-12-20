const http = require('http');
const fs = require('fs');
const path = require('path');
const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const rateLimit = require('express-rate-limit');
const { Server } = require('socket.io');
const jwt = require('jsonwebtoken');
const { PORT, ALLOWED_ORIGINS, GEMINI_API_KEY, JWT_SECRET } = require('./config/env');
const { checkConnection, pool } = require('./config/db');
const { seedDb } = require('./config/seedDb');

const authRoutes = require('./routes/auth.routes');
const patientsRoutes = require('./routes/patients.routes');
const catalogRoutes = require('./routes/catalog.routes');
const coldChainRoutes = require('./routes/coldChain.routes');
const clinicalRoutes = require('./routes/clinical.routes');
const ordersSosRoutes = require('./routes/ordersSos.routes');
const adminAiRoutes = require('./routes/adminAi.routes');
const pharmacyAccountingRoutes = require('./routes/pharmacyAccounting.routes');

function createApp() {
  const app = express();
  const server = http.createServer(app);

  const corsOrigin =
    ALLOWED_ORIGINS === '*'
      ? '*'
      : ALLOWED_ORIGINS.split(',').map((s) => s.trim()).filter(Boolean);

  const io = new Server(server, {
    cors: { origin: corsOrigin, methods: ['GET', 'POST', 'PATCH', 'PUT', 'DELETE'] },
  });
  app.set('io', io);

  io.use(async (socket, next) => {
    try {
      const token =
        socket.handshake.auth?.token ||
        (socket.handshake.headers?.authorization || '').replace(/^Bearer\s+/i, '').trim();
      if (!token) {
        socket.data.user = null;
        return next();
      }
      const decoded = jwt.verify(token, JWT_SECRET);
      const uRes = await pool.query('SELECT id, role, is_active FROM users WHERE id = $1', [decoded.sub]);
      const user = uRes.rows[0];
      if (!user || !user.is_active) return next();
      socket.data.user = user;
      if (user.role === 'PHARMACIST') {
        const ph = await pool.query('SELECT pharmacy_id FROM pharmacists WHERE user_id = $1 LIMIT 1', [user.id]);
        socket.data.pharmacyId = ph.rows[0]?.pharmacy_id || null;
      }
      return next();
    } catch (_) {
      socket.data.user = null;
      return next();
    }
  });

  io.on('connection', (socket) => {
    const u = socket.data.user;
    if (u) {
      socket.join(`user:${u.id}`);
      socket.join(`role:${u.role}`);
      if (socket.data.pharmacyId) {
        socket.join(`pharmacy:${socket.data.pharmacyId}`);
      }
    }
    socket.on('join:role', (room) => {
      if (!u || typeof room !== 'string' || room.length >= 64) return;
      const allowed = new Set([`user:${u.id}`, `role:${u.role}`]);
      if (socket.data.pharmacyId) allowed.add(`pharmacy:${socket.data.pharmacyId}`);
      if (allowed.has(room)) socket.join(room);
    });
  });

  // Periodic Escrow Auto-Refund Sweeper for expired unanswered consultations
  const escrowSweeper = setInterval(async () => {
    try {
      const expired = await pool.query(
        `SELECT c.id, c.fee_yer, p.user_id AS patient_user_id
         FROM consultations c
         JOIN patients p ON c.patient_id = p.id
         WHERE c.escrow_status = 'HELD' AND c.status IN ('PENDING', 'SCHEDULED') AND c.expires_at < NOW()`
      );
      for (const row of expired.rows) {
        const client = await pool.connect();
        try {
          await client.query('BEGIN');
          await client.query(
            `UPDATE consultations SET status = 'REFUNDED', escrow_status = 'REFUNDED', updated_at = NOW() WHERE id = $1 AND escrow_status = 'HELD'`,
            [row.id]
          );
          if (Number(row.fee_yer) > 0) {
            await client.query(
              `UPDATE wallets SET available_balance = available_balance + $1, held_balance = GREATEST(0, held_balance - $1), updated_at = NOW() WHERE user_id = $2`,
              [row.fee_yer, row.patient_user_id]
            );
            await client.query(
              `INSERT INTO wallet_transactions (id, user_id, type, amount, reference_id, notes)
               VALUES ($1, $2, 'ESCROW_REFUND', $3, $4, 'استرداد تلقائي لانتهاء مهلة 48 ساعة دون رد الطبيب')`,
              [`wtx_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`, row.patient_user_id, row.fee_yer, row.id]
            );
          }
          await client.query('COMMIT');
        } catch (_) {
          await client.query('ROLLBACK');
        } finally {
          client.release();
        }
      }
    } catch (_) {}
  }, 60000);
  if (escrowSweeper.unref) escrowSweeper.unref();

  app.set('trust proxy', 1);
  app.use(helmet({ contentSecurityPolicy: false, crossOriginResourcePolicy: { policy: 'cross-origin' } }));
  app.use(cors({ origin: corsOrigin }));
  app.use(express.json({ limit: '12mb' }));

  const limiter = rateLimit({
    windowMs: 15 * 60 * 1000,
    max: 600,
    standardHeaders: true,
    legacyHeaders: false,
  });
  app.use('/api', limiter);

  app.get('/api/health', async (req, res) => {
    try {
      const dbInfo = await checkConnection();
      res.json({
        status: 'healthy',
        system: 'Tiryak (ترياق) Rare Medicines & Cold-Chain Platform',
        version: '2.0.0',
        database: dbInfo.db,
        geminiConfigured: Boolean(GEMINI_API_KEY),
        realtimeSocket: 'active',
        timestamp: dbInfo.now,
      });
    } catch (err) {
      res.status(503).json({ status: 'unhealthy', error: err.message });
    }
  });

  app.use('/api/auth', authRoutes);
  app.use('/api/patients', patientsRoutes);
  app.use('/api', catalogRoutes);
  app.use('/api', coldChainRoutes);
  app.use('/api', clinicalRoutes);
  app.use('/api', ordersSosRoutes);
  app.use('/api', adminAiRoutes);
  app.use('/api/pharmacist', pharmacyAccountingRoutes);

  // Serve Web PWAs & Downloadable Android APKs so Doctor & Friends can test from a single public URL
  const projectRoot = path.resolve(__dirname, '../../../..');
  const bundledPwa = path.resolve(__dirname, '../public_web');
  const localPwa = path.join(projectRoot, 'نسخ_الويب_PWA');
  const pwaRoot = process.env.PUBLIC_WEB_DIR || (fs.existsSync(bundledPwa) ? bundledPwa : localPwa);
  const apkRoot = process.env.PUBLIC_APK_DIR || path.join(projectRoot, 'تطبيقات_الأندرويد_APK');

  const webApps = [
    { mount: '/patient', dir: path.join(pwaRoot, 'patient_web') },
    { mount: '/pharmacy', dir: path.join(pwaRoot, 'pharmacy_web') },
    { mount: '/portal', dir: path.join(pwaRoot, 'portal_web') },
  ];

  for (const w of webApps) {
    if (fs.existsSync(w.dir)) {
      app.get([w.mount, `${w.mount}/`], (req, res) => {
        if (!req.originalUrl.split('?')[0].endsWith('/')) {
          return res.redirect(301, `${w.mount}/`);
        }
        const idxPath = path.join(w.dir, 'index.html');
        if (!fs.existsSync(idxPath)) return res.status(404).send('Not found');
        const html = fs.readFileSync(idxPath, 'utf8').replace('<base href="/">', `<base href="${w.mount}/">`);
        return res.type('html').send(html);
      });
      app.use(w.mount, express.static(w.dir, { index: false }));
    }
  }

  if (fs.existsSync(apkRoot)) {
    app.get('/apk/:file', (req, res) => {
      const safeName = path.basename(req.params.file);
      const filePath = path.join(apkRoot, safeName);
      if (!safeName.endsWith('.apk') || !fs.existsSync(filePath)) {
        return res.status(404).json({ error: 'ملف التطبيق غير موجود' });
      }
      return res.download(filePath, safeName);
    });
  }

  app.get('/', (req, res) => {
    const apkFiles = fs.existsSync(apkRoot) ? fs.readdirSync(apkRoot).filter((f) => f.endsWith('.apk')) : [];
    const releaseBase = 'https://github.com/amalazizalawlaqi-creator/tiryak-platform/releases/download/v2.0';
    const envApkLinks = [
      {
        title: 'تطبيق المريض (ترياق)',
        desc: 'البحث عن الأدوية، السلة، الاستشارات الطبية، والمحفظة',
        url: (process.env.APK_PATIENT_URL || '').trim() || `${releaseBase}/tiryak-patient-arm64.apk`,
      },
      {
        title: 'نظام الصيدلية المحاسبي (ترياق)',
        desc: 'الكاشير POS، المحاسبة، الطلبات، ومراقبة التبريد',
        url: (process.env.APK_PHARMACY_URL || '').trim() || `${releaseBase}/tiryak-pharmacy-arm64.apk`,
      },
      {
        title: 'بوابة الطبيب والإدارة (ترياق)',
        desc: 'استشارات الأطباء، الوصفات الرقمية، والاعتماد الإداري',
        url: (process.env.APK_PORTAL_URL || '').trim() || `${releaseBase}/tiryak-portal-arm64.apk`,
      },
    ];
    const hasPatientWeb = fs.existsSync(path.join(pwaRoot, 'patient_web', 'index.html'));
    const hasPharmacyWeb = fs.existsSync(path.join(pwaRoot, 'pharmacy_web', 'index.html'));
    const hasPortalWeb = fs.existsSync(path.join(pwaRoot, 'portal_web', 'index.html'));
    const useLocalApk = (process.env.APK_PATIENT_URL || '').trim() === '' && apkFiles.length > 0;
    const sizeMb = (file) => {
      try {
        return `${Math.round(fs.statSync(path.join(apkRoot, file)).size / (1024 * 1024))} MB`;
      } catch (_) {
        return '';
      }
    };
    const apkTitle = (f) => {
      if (f.includes('المريض')) return 'تطبيق المريض (ترياق)';
      if (f.includes('الصيدلية')) return 'نظام الصيدلية المحاسبي (ترياق)';
      return 'بوابة الطبيب والإدارة (ترياق)';
    };
    const apkCardsHtml = useLocalApk
      ? apkFiles.map((f) => `<div class="card"><strong>${apkTitle(f)}</strong><div style="color:#64748b;font-size:13px;margin-top:4px;">${f} (${sizeMb(f)})</div><a class="btn" href="/apk/${encodeURIComponent(f)}">تحميل APK</a></div>`).join('')
      : envApkLinks.map((a) => `<div class="card"><strong>${a.title}</strong><div style="color:#64748b;font-size:13px;margin-top:4px;">${a.desc}</div><a class="btn" href="${a.url}" target="_blank" rel="noopener">تحميل نسخة الأندرويد (APK)</a></div>`).join('');
    res.type('html').send(`<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>منصة ترياق — بوابة التحميل والتجربة الحية</title>
  <style>
    body{font-family:Segoe UI,Tahoma,Arial,sans-serif;background:#f4f8f7;color:#0f172a;margin:0;padding:24px;}
    .wrap{max-width:860px;margin:0 auto;}
    .hero{background:linear-gradient(135deg,#047857,#0284c7);color:#fff;padding:26px;border-radius:20px;margin-bottom:20px;}
    .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:14px;margin-bottom:20px;}
    .card{background:#fff;border:1px solid #e2e8f0;border-radius:16px;padding:18px;}
    .btn{display:inline-block;padding:10px 16px;border-radius:12px;text-decoration:none;font-weight:bold;color:#fff;background:#047857;margin-top:10px;}
    .btn.cyan{background:#0284c7;}
  </style>
</head>
<body>
  <div class="wrap">
    <div class="hero">
      <h1 style="margin:0 0 8px;">منصة ترياق للأدوية النادرة وسلسلة التبريد</h1>
      <p style="margin:0;opacity:.92;">بوابة موحدة لتحميل تطبيقات الأندرويد (APK) أو تشغيل النسخ التفاعلية مباشرة عبر المتصفح</p>
    </div>
    <h2>1. تحميل تطبيقات الأندرويد (APK)</h2>
    <div class="grid">
      ${apkCardsHtml}
    </div>
    <h2>2. التشغيل المباشر من المتصفح (Web)</h2>
    <div class="grid">
      ${hasPatientWeb ? '<div class="card"><strong>تطبيق المريض (ويب)</strong><div>البحث عن الأدوية، السلة، الاستشارات الطبية، والمحفظة</div><a class="btn cyan" href="/patient/">فتح في المتصفح</a></div>' : ''}
      ${hasPharmacyWeb ? '<div class="card"><strong>نظام الصيدلية (ويب)</strong><div>الكاشير POS، المحاسبة، الطلبات، ومراقبة التبريد</div><a class="btn cyan" href="/pharmacy/">فتح في المتصفح</a></div>' : ''}
      ${hasPortalWeb ? '<div class="card"><strong>بوابة الطبيب والإدارة (ويب)</strong><div>استشارات الأطباء، الوصفات الرقمية، والاعتماد الإداري</div><a class="btn cyan" href="/portal/">فتح في المتصفح</a></div>' : ''}
    </div>
    <div class="card">
      <strong>ملاحظة الوصول والحسابات:</strong>
      <p style="margin:8px 0 0;line-height:1.75;font-size:14px;color:#475569;">
        تُرسل بيانات الدخول التجريبية الخاصة بالصيدليات والأطباء والإدارة بشكل خاص من قِبل مدير المشروع فقط لحماية النظام من العبث. كما يمكن للمرضى والشركاء الجدد إنشاء حساباتهم مباشرة من داخل التطبيق.
      </p>
    </div>
  </div>
</body>
</html>`);
  });

  return { app, server, io };
}

async function ensureDatabaseBootstrapped() {
  try {
    const chk = await pool.query("SELECT to_regclass('public.users') AS tbl");
    if (!chk.rows[0]?.tbl) {
      console.log('[Tiryak DB] Fresh database detected — running schema init & seed...');
      await seedDb();
    }
  } catch (err) {
    console.error('[Tiryak DB] Bootstrap check warning:', err.message);
  }
}

if (require.main === module) {
  ensureDatabaseBootstrapped().finally(() => {
    const { server } = createApp();
    server.listen(PORT, '0.0.0.0', () => {
      console.log(`[Tiryak Backend v2.0] Listening on http://0.0.0.0:${PORT}`);
    });
  });
}

module.exports = { createApp };
