const fs = require('fs');
const path = require('path');
const { pool } = require('./db');

async function initDb() {
  const schemaPath = path.join(__dirname, 'schema.sql');
  const sql = fs.readFileSync(schemaPath, 'utf8');
  await pool.query(sql);
  // Ensure idempotent column upgrades for existing tables
  await pool.query(`
    ALTER TABLE pharmacy_inventory
      ADD COLUMN IF NOT EXISTS cost_price DOUBLE PRECISION NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS expiry_date DATE DEFAULT '2027-12-31';
    ALTER TABLE medicines
      ADD COLUMN IF NOT EXISTS barcode TEXT,
      ADD COLUMN IF NOT EXISTS max_daily_dose_mg_per_kg DOUBLE PRECISION,
      ADD COLUMN IF NOT EXISTS min_age_years INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE orders
      ADD COLUMN IF NOT EXISTS delivery_fee DOUBLE PRECISION NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS pickup_qr_token TEXT,
      ADD COLUMN IF NOT EXISTS payment_reference TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS payment_receipt_image_url TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS payment_status TEXT NOT NULL DEFAULT 'UNPAID',
      ADD COLUMN IF NOT EXISTS payment_confirmed_by TEXT,
      ADD COLUMN IF NOT EXISTS payment_confirmed_at TIMESTAMPTZ,
      ADD COLUMN IF NOT EXISTS fulfillment_message TEXT DEFAULT '';
    ALTER TABLE doctors
      ADD COLUMN IF NOT EXISTS practice_license_image_url TEXT;
    ALTER TABLE pharmacies
      ADD COLUMN IF NOT EXISTS bank_account_name TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS bank_name TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS bank_account_number TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS transfer_receiver_name TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS transfer_receiver_phone TEXT DEFAULT '';
    ALTER TABLE pharmacists
      ADD COLUMN IF NOT EXISTS practice_license_image_url TEXT;
    ALTER TABLE order_items
      ADD COLUMN IF NOT EXISTS cost_price DOUBLE PRECISION NOT NULL DEFAULT 0;
    ALTER TABLE consultations
      ADD COLUMN IF NOT EXISTS patient_name_input TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS patient_age INTEGER,
      ADD COLUMN IF NOT EXISTS disease_category TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS rejection_reason TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS rescheduled_at TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS platform_commission_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS doctor_net_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS payment_method TEXT NOT NULL DEFAULT 'WALLET',
      ADD COLUMN IF NOT EXISTS payment_reference TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS payment_receipt_image_url TEXT DEFAULT '',
      ADD COLUMN IF NOT EXISTS quote_items JSONB NOT NULL DEFAULT '[]'::jsonb,
      ADD COLUMN IF NOT EXISTS quote_total_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
      ADD COLUMN IF NOT EXISTS quote_status TEXT NOT NULL DEFAULT 'NONE';
    ALTER TABLE consultations DROP CONSTRAINT IF EXISTS consultations_consultation_type_check;
    ALTER TABLE consultations ADD CONSTRAINT consultations_consultation_type_check
      CHECK (consultation_type IN ('DOCTOR_FOLLOWUP', 'DOCTOR_LAB_REVIEW', 'DOCTOR_NEW_DIAGNOSIS', 'PHARMACIST_RX_REVIEW'));
    ALTER TABLE consultations DROP CONSTRAINT IF EXISTS consultations_status_check;
    ALTER TABLE consultations ADD CONSTRAINT consultations_status_check
      CHECK (status IN ('PENDING', 'PENDING_PAYMENT_VERIFICATION', 'SCHEDULED', 'ACCEPTED', 'IN_PROGRESS', 'RESCHEDULED', 'REJECTED', 'COMPLETED', 'CANCELLED', 'REFUNDED'));
    ALTER TABLE wallet_transactions DROP CONSTRAINT IF EXISTS wallet_transactions_type_check;
    ALTER TABLE wallet_transactions ADD CONSTRAINT wallet_transactions_type_check
      CHECK (type IN ('TOPUP', 'ESCROW_HOLD', 'ESCROW_RELEASE', 'ESCROW_REFUND', 'ORDER_PAYMENT', 'CONSULTATION_EARNING', 'PLATFORM_COMMISSION'));
  `);
  console.log('[Tiryak DB] Schema initialized cleanly.');
}

if (require.main === module) {
  initDb()
    .then(() => process.exit(0))
    .catch((err) => {
      console.error('[Tiryak DB] Schema init failed:', err);
      process.exit(1);
    });
}

module.exports = { initDb };
