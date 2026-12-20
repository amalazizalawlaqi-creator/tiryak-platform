const { Pool } = require('pg');
const { DATABASE_URL } = require('./env');

const useSsl =
  DATABASE_URL.includes('.render.com') ||
  DATABASE_URL.includes('neon.tech') ||
  DATABASE_URL.includes('supabase') ||
  DATABASE_URL.includes('sslmode=require') ||
  process.env.DB_SSL === 'true';

const pool = new Pool({
  connectionString: DATABASE_URL,
  ssl: useSsl ? { rejectUnauthorized: false } : false,
  max: 15,
  idleTimeoutMillis: 30000,
});

async function checkConnection() {
  const res = await pool.query('SELECT current_database() AS db, NOW() AS now');
  return res.rows[0];
}

module.exports = {
  pool,
  checkConnection,
};
