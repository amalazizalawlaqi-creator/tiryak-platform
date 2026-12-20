const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const { JWT_SECRET } = require('../config/env');
const { pool } = require('../config/db');

function signUserToken(user) {
  const jti = `jti_${Date.now()}_${crypto.randomBytes(6).toString('hex')}`;
  return jwt.sign(
    {
      sub: user.id,
      role: user.role,
      email: user.email,
      jti,
    },
    JWT_SECRET,
    { expiresIn: '7d' }
  );
}

async function authenticateToken(req, res, next) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (!token) {
    return res.status(401).json({ error: 'مطلوب تسجيل الدخول للوصول إلى هذه الخدمة' });
  }
  try {
    const decoded = jwt.verify(token, JWT_SECRET);
    if (decoded.jti) {
      const rev = await pool.query('SELECT 1 FROM revoked_tokens WHERE token_jti = $1', [decoded.jti]);
      if (rev.rows.length > 0) {
        return res.status(401).json({ error: 'تم تسجيل الخروج مسبقاً، يرجى إعادة الدخول' });
      }
    }
    const uRes = await pool.query(
      'SELECT id, name, email, phone, role, is_active FROM users WHERE id = $1',
      [decoded.sub]
    );
    const user = uRes.rows[0];
    if (!user || !user.is_active) {
      return res.status(401).json({ error: 'الحساب غير موجود أو معطّل' });
    }
    req.user = { ...user, jti: decoded.jti, exp: decoded.exp };
    return next();
  } catch (err) {
    return res.status(401).json({ error: 'جلسة الدخول منتهية أو غير صالحة' });
  }
}

function requireRoles(...allowedRoles) {
  return (req, res, next) => {
    if (!req.user || !allowedRoles.includes(req.user.role)) {
      return res.status(403).json({
        error: `غير مصرح: هذه العملية تتطلب صلاحية (${allowedRoles.join(' / ')})`,
      });
    }
    return next();
  };
}

module.exports = { signUserToken, authenticateToken, requireRoles };
