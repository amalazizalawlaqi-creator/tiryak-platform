const crypto = require('crypto');
const { pool } = require('../config/db');

function canonicalJson(val) {
  if (val === null || typeof val !== 'object') return JSON.stringify(val);
  if (Array.isArray(val)) return '[' + val.map(canonicalJson).join(',') + ']';
  const keys = Object.keys(val).sort();
  return '{' + keys.map((k) => `${JSON.stringify(k)}:${canonicalJson(val[k])}`).join(',') + '}';
}

function sha256(str) {
  return crypto.createHash('sha256').update(str).digest('hex');
}

async function appendAuditLog({ userId = null, action, resource, details = {} }, client = null) {
  const ownClient = !client;
  const runner = client || (await pool.connect());
  try {
    if (ownClient) await runner.query('BEGIN');
    // Serialize hash-chain appends to prevent concurrent race conditions breaking prev_hash
    await runner.query('SELECT pg_advisory_xact_lock(987654321)');

    const lastRes = await runner.query('SELECT entry_hash FROM audit_logs ORDER BY seq DESC LIMIT 1');
    const prevHash = lastRes.rows[0]?.entry_hash || '0'.repeat(64);
    const id = `aud_${Date.now()}_${crypto.randomBytes(3).toString('hex')}`;
    const canonical = `${prevHash}|${action}|${resource}|${canonicalJson(details)}`;
    const entryHash = sha256(canonical);

    await runner.query(
      `INSERT INTO audit_logs (id, user_id, action, resource, details, prev_hash, entry_hash)
       VALUES ($1, $2, $3, $4, $5::jsonb, $6, $7)`,
      [id, userId, action, resource, JSON.stringify(details), prevHash, entryHash]
    );

    if (ownClient) await runner.query('COMMIT');
    return { id, prevHash, entryHash };
  } catch (err) {
    if (ownClient) await runner.query('ROLLBACK');
    throw err;
  } finally {
    if (ownClient) runner.release();
  }
}

async function verifyAuditChain() {
  const res = await pool.query(
    'SELECT seq, id, action, resource, details, prev_hash, entry_hash, created_at FROM audit_logs ORDER BY seq ASC'
  );
  const rows = res.rows;
  let expectedPrev = '0'.repeat(64);
  for (let i = 0; i < rows.length; i++) {
    const r = rows[i];
    if (r.prev_hash !== expectedPrev) {
      return { chainValid: false, brokenAtSeq: r.seq, totalEntries: rows.length, reason: 'prev_hash mismatch' };
    }
    const recomputed = sha256(`${r.prev_hash}|${r.action}|${r.resource}|${canonicalJson(r.details)}`);
    if (recomputed !== r.entry_hash) {
      return { chainValid: false, brokenAtSeq: r.seq, totalEntries: rows.length, reason: 'entry_hash tampered' };
    }
    expectedPrev = r.entry_hash;
  }
  return { chainValid: true, totalEntries: rows.length, latestHash: expectedPrev };
}

module.exports = { appendAuditLog, verifyAuditChain, canonicalJson };
