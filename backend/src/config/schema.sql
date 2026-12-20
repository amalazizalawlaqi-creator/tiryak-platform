-- Tiryak (ترياق) Clean Relational PostgreSQL Schema
-- Covers: Users & RBAC, Comprehensive Patient Medical Profiles, Doctors & Time Slots,
-- Pharmacies & Cold-Chain Telemetry (MKT), FEFO Batches, Signed QR e-Prescriptions,
-- Escrow Consultations, Atomic Orders, Emergency SOS Broadcasts, Shipments,
-- Adherence Reminders, Notifications, and Hash-Chained Audit Logs.

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  email TEXT UNIQUE NOT NULL,
  phone TEXT,
  role TEXT NOT NULL CHECK (role IN ('PATIENT', 'DOCTOR', 'PHARMACIST', 'ADMIN')),
  password_hash TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS revoked_tokens (
  token_jti TEXT PRIMARY KEY,
  revoked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE IF NOT EXISTS patients (
  id TEXT PRIMARY KEY,
  user_id TEXT UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  date_of_birth DATE,
  gender TEXT,
  blood_type TEXT DEFAULT 'غير محدد',
  weight_kg DOUBLE PRECISION,
  governorate TEXT DEFAULT 'صنعاء',
  address TEXT DEFAULT '',
  emergency_contact_name TEXT DEFAULT '',
  emergency_contact_phone TEXT DEFAULT '',
  rare_diseases JSONB NOT NULL DEFAULT '[]'::jsonb,
  chronic_conditions JSONB NOT NULL DEFAULT '[]'::jsonb,
  drug_allergies JSONB NOT NULL DEFAULT '[]'::jsonb,
  previous_medications JSONB NOT NULL DEFAULT '[]'::jsonb,
  medical_documents JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS doctors (
  id TEXT PRIMARY KEY,
  user_id TEXT UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  license_number TEXT UNIQUE NOT NULL,
  license_image_url TEXT,
  practice_license_image_url TEXT,
  specialization TEXT NOT NULL,
  hospital_or_clinic TEXT NOT NULL,
  governorate TEXT NOT NULL DEFAULT 'صنعاء',
  years_of_experience INTEGER NOT NULL DEFAULT 0,
  consultation_fee_yer DOUBLE PRECISION NOT NULL DEFAULT 3000,
  follow_up_fee_yer DOUBLE PRECISION NOT NULL DEFAULT 1500,
  available_slots JSONB NOT NULL DEFAULT '["09:00","10:00","17:00","18:00","19:00","20:00"]'::jsonb,
  is_verified BOOLEAN NOT NULL DEFAULT FALSE,
  bio TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS pharmacies (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  license_no TEXT UNIQUE NOT NULL,
  license_image_url TEXT,
  governorate TEXT NOT NULL,
  address TEXT NOT NULL,
  phone TEXT NOT NULL,
  working_hours TEXT NOT NULL DEFAULT '24 ساعة',
  bank_account_name TEXT DEFAULT '',
  bank_name TEXT DEFAULT '',
  bank_account_number TEXT DEFAULT '',
  transfer_receiver_name TEXT DEFAULT '',
  transfer_receiver_phone TEXT DEFAULT '',
  cold_chain_equipped BOOLEAN NOT NULL DEFAULT TRUE,
  cold_chain_tier TEXT NOT NULL DEFAULT 'TIER_1_MANUAL' CHECK (cold_chain_tier IN ('TIER_1_MANUAL', 'TIER_2_IOT', 'TIER_3_API')),
  iot_device_key TEXT,
  latitude DOUBLE PRECISION NOT NULL,
  longitude DOUBLE PRECISION NOT NULL,
  rating DOUBLE PRECISION NOT NULL DEFAULT 4.8,
  is_verified BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS pharmacists (
  id TEXT PRIMARY KEY,
  user_id TEXT UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  pharmacy_id TEXT REFERENCES pharmacies(id) ON DELETE SET NULL,
  license_number TEXT UNIQUE NOT NULL,
  practice_license_image_url TEXT,
  is_verified BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS medicines (
  id TEXT PRIMARY KEY,
  name_ar TEXT NOT NULL,
  name_en TEXT NOT NULL,
  scientific_name TEXT NOT NULL,
  category TEXT NOT NULL,
  rare_disease_target TEXT DEFAULT '',
  dosage_form TEXT NOT NULL,
  strength TEXT NOT NULL,
  usage_instructions TEXT NOT NULL DEFAULT '',
  storage_condition TEXT NOT NULL DEFAULT 'يحفظ في درجة حرارة الغرفة (أقل من 25°م)',
  storage_min_c DOUBLE PRECISION NOT NULL DEFAULT 15.0,
  storage_max_c DOUBLE PRECISION NOT NULL DEFAULT 25.0,
  requires_cold_chain BOOLEAN NOT NULL DEFAULT FALSE,
  requires_prescription BOOLEAN NOT NULL DEFAULT TRUE,
  is_rare_medicine BOOLEAN NOT NULL DEFAULT FALSE,
  reference_price_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
  barcode TEXT,
  max_daily_dose_mg_per_kg DOUBLE PRECISION,
  min_age_years INTEGER NOT NULL DEFAULT 0,
  contraindications JSONB NOT NULL DEFAULT '[]'::jsonb,
  drug_interactions JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Per-pharmacy inventory item (catalog offer + accounting cost & expiry)
CREATE TABLE IF NOT EXISTS pharmacy_inventory (
  id TEXT PRIMARY KEY,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id) ON DELETE CASCADE,
  medicine_id TEXT NOT NULL REFERENCES medicines(id) ON DELETE CASCADE,
  cost_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  unit_price DOUBLE PRECISION NOT NULL,
  discount_percent DOUBLE PRECISION NOT NULL DEFAULT 0,
  stock_quantity INTEGER NOT NULL DEFAULT 0,
  expiry_date DATE DEFAULT '2027-12-31',
  is_available BOOLEAN NOT NULL DEFAULT TRUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (pharmacy_id, medicine_id)
);

-- Pharmacy POS Direct Sales & Accounting Ledger (Strictly Private to Pharmacy)
CREATE TABLE IF NOT EXISTS pos_sales (
  id TEXT PRIMARY KEY,
  invoice_number TEXT UNIQUE NOT NULL,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id) ON DELETE CASCADE,
  cashier_user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  customer_name TEXT DEFAULT 'عميل مباشر',
  payment_method TEXT NOT NULL DEFAULT 'CASH' CHECK (payment_method IN ('CASH', 'CARD', 'WALLET', 'CREDIT')),
  items JSONB NOT NULL DEFAULT '[]'::jsonb,
  subtotal DOUBLE PRECISION NOT NULL DEFAULT 0,
  discount_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_cost DOUBLE PRECISION NOT NULL DEFAULT 0,
  net_profit DOUBLE PRECISION NOT NULL DEFAULT 0,
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_pos_sales_pharm ON pos_sales(pharmacy_id, created_at DESC);

CREATE TABLE IF NOT EXISTS accounting_expenses (
  id TEXT PRIMARY KEY,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'PURCHASE_STOCK',
  amount DOUBLE PRECISION NOT NULL,
  notes TEXT DEFAULT '',
  recorded_by TEXT,
  expense_date TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_expenses_pharm ON accounting_expenses(pharmacy_id, expense_date DESC);

-- Granular Batch / Lot tracking (FEFO + Thermal Integrity + QR Verification)
CREATE TABLE IF NOT EXISTS pharmacy_batches (
  id TEXT PRIMARY KEY,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id) ON DELETE CASCADE,
  medicine_id TEXT NOT NULL REFERENCES medicines(id) ON DELETE CASCADE,
  batch_no TEXT NOT NULL,
  supplier_name TEXT DEFAULT 'الموزع الطبي المعتمد',
  quantity INTEGER NOT NULL DEFAULT 0,
  remaining_quantity INTEGER NOT NULL DEFAULT 0,
  expiry_date DATE NOT NULL,
  arrival_temp_c DOUBLE PRECISION NOT NULL DEFAULT 5.0,
  mkt_celsius DOUBLE PRECISION NOT NULL DEFAULT 5.0,
  thermal_status TEXT NOT NULL DEFAULT 'SAFE' CHECK (thermal_status IN ('SAFE', 'WARNING', 'COMPROMISED')),
  qr_code_token TEXT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_batches_fefo ON pharmacy_batches(pharmacy_id, medicine_id, thermal_status, expiry_date);

-- Cold-Chain IoT / Manual Telemetry Logs
CREATE TABLE IF NOT EXISTS cold_chain_logs (
  id TEXT PRIMARY KEY,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id) ON DELETE CASCADE,
  unit_name TEXT NOT NULL DEFAULT 'ثلاجة الأدوية البيولوجية الرئيسية',
  temperature_c DOUBLE PRECISION NOT NULL,
  humidity_percent DOUBLE PRECISION DEFAULT 45.0,
  solar_battery_percent INTEGER DEFAULT 100,
  source_tier TEXT NOT NULL DEFAULT 'TIER_2_IOT',
  is_excursion BOOLEAN NOT NULL DEFAULT FALSE,
  excursion_minutes INTEGER NOT NULL DEFAULT 0,
  photo_proof_url TEXT,
  recorded_by TEXT,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_cold_logs_pharm ON cold_chain_logs(pharmacy_id, recorded_at DESC);

-- Signed e-Prescriptions (HMAC-SHA256 QR + Single-Use Dispense Lock)
CREATE TABLE IF NOT EXISTS prescriptions (
  id TEXT PRIMARY KEY,
  rx_code TEXT UNIQUE NOT NULL,
  patient_id TEXT NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  doctor_id TEXT NOT NULL REFERENCES doctors(id) ON DELETE CASCADE,
  diagnosis TEXT NOT NULL,
  items JSONB NOT NULL, -- [{ medicineId, medicineName, dosage, frequency, durationDays, quantity }]
  is_urgent BOOLEAN NOT NULL DEFAULT FALSE,
  notes TEXT DEFAULT '',
  dispense_pin TEXT NOT NULL,
  hmac_signature TEXT NOT NULL,
  qr_payload JSONB NOT NULL,
  status TEXT NOT NULL DEFAULT 'ISSUED' CHECK (status IN ('ISSUED', 'DISPENSED', 'EXPIRED', 'CANCELLED')),
  dispensed_pharmacy_id TEXT REFERENCES pharmacies(id),
  dispensed_by_user_id TEXT REFERENCES users(id),
  dispensed_batch_no TEXT,
  dispensed_at TIMESTAMPTZ,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_rx_patient ON prescriptions(patient_id, created_at DESC);

-- Time-Boxed & Escrow-Protected Medical Consultations (Follow-up, New Diagnosis & Lab Review)
CREATE TABLE IF NOT EXISTS consultations (
  id TEXT PRIMARY KEY,
  patient_id TEXT NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  doctor_id TEXT REFERENCES doctors(id) ON DELETE SET NULL,
  pharmacy_id TEXT REFERENCES pharmacies(id) ON DELETE SET NULL,
  consultation_type TEXT NOT NULL CHECK (consultation_type IN ('DOCTOR_FOLLOWUP', 'DOCTOR_LAB_REVIEW', 'DOCTOR_NEW_DIAGNOSIS', 'PHARMACIST_RX_REVIEW')),
  patient_name_input TEXT DEFAULT '',
  patient_age INTEGER,
  disease_category TEXT DEFAULT '',
  subject TEXT NOT NULL,
  symptoms_or_notes TEXT DEFAULT '',
  attachment_url TEXT,
  scheduled_slot TEXT,
  fee_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
  platform_commission_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
  doctor_net_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
  payment_method TEXT NOT NULL DEFAULT 'WALLET',
  payment_reference TEXT DEFAULT '',
  payment_receipt_image_url TEXT DEFAULT '',
  escrow_status TEXT NOT NULL DEFAULT 'NONE' CHECK (escrow_status IN ('NONE', 'HELD', 'RELEASED', 'REFUNDED')),
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'PENDING_PAYMENT_VERIFICATION', 'SCHEDULED', 'ACCEPTED', 'IN_PROGRESS', 'RESCHEDULED', 'REJECTED', 'COMPLETED', 'CANCELLED', 'REFUNDED')),
  rejection_reason TEXT DEFAULT '',
  rescheduled_at TEXT DEFAULT '',
  max_messages INTEGER NOT NULL DEFAULT 10,
  used_messages INTEGER NOT NULL DEFAULT 0,
  messages JSONB NOT NULL DEFAULT '[]'::jsonb,
  quote_items JSONB NOT NULL DEFAULT '[]'::jsonb,
  quote_total_yer DOUBLE PRECISION NOT NULL DEFAULT 0,
  quote_status TEXT NOT NULL DEFAULT 'NONE' CHECK (quote_status IN ('NONE', 'QUOTED', 'ACCEPTED', 'REJECTED')),
  doctor_summary TEXT DEFAULT '',
  expires_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Orders (Private to Pharmacy & Patient; Admin sees governance summary without private retail profits)
CREATE TABLE IF NOT EXISTS orders (
  id TEXT PRIMARY KEY,
  order_number TEXT UNIQUE NOT NULL,
  patient_id TEXT NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id),
  prescription_id TEXT REFERENCES prescriptions(id),
  urgency_level TEXT NOT NULL DEFAULT 'NORMAL' CHECK (urgency_level IN ('NORMAL', 'URGENT', 'EMERGENCY')),
  service_type TEXT NOT NULL DEFAULT 'HOME_DELIVERY' CHECK (service_type IN ('HOME_DELIVERY', 'PICKUP')),
  payment_method TEXT NOT NULL DEFAULT 'CASH_ON_DELIVERY',
  payment_reference TEXT DEFAULT '',
  payment_receipt_image_url TEXT DEFAULT '',
  payment_status TEXT NOT NULL DEFAULT 'UNPAID' CHECK (payment_status IN ('UNPAID', 'PENDING_VERIFICATION', 'PAID', 'REFUNDED')),
  payment_confirmed_by TEXT,
  payment_confirmed_at TIMESTAMPTZ,
  fulfillment_message TEXT DEFAULT '',
  governorate TEXT NOT NULL,
  delivery_address TEXT NOT NULL,
  delivery_fee DOUBLE PRECISION NOT NULL DEFAULT 0,
  pickup_qr_token TEXT,
  total_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'CONFIRMED', 'PROCESSING', 'SHIPPED', 'DELIVERED', 'CANCELLED')),
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS order_items (
  id TEXT PRIMARY KEY,
  order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  medicine_id TEXT NOT NULL REFERENCES medicines(id),
  batch_id TEXT REFERENCES pharmacy_batches(id),
  batch_no TEXT,
  quantity INTEGER NOT NULL,
  unit_price DOUBLE PRECISION NOT NULL,
  cost_price DOUBLE PRECISION NOT NULL DEFAULT 0
);

-- Emergency SOS Broadcasts & Inter-Pharmacy Cold-Chain Transfers
CREATE TABLE IF NOT EXISTS sos_requests (
  id TEXT PRIMARY KEY,
  patient_id TEXT NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  medicine_id TEXT REFERENCES medicines(id),
  medicine_name TEXT NOT NULL,
  governorate TEXT NOT NULL,
  quantity INTEGER NOT NULL DEFAULT 1,
  notes TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'BROADCASTING' CHECK (status IN ('BROADCASTING', 'CLAIMED', 'FULFILLED', 'CANCELLED')),
  claimed_by_pharmacy_id TEXT REFERENCES pharmacies(id),
  claimed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Medicine Availability Inquiries (Non-purchase stock check with specific pharmacy)
CREATE TABLE IF NOT EXISTS availability_inquiries (
  id TEXT PRIMARY KEY,
  patient_id TEXT NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  pharmacy_id TEXT REFERENCES pharmacies(id) ON DELETE SET NULL,
  medicine_id TEXT REFERENCES medicines(id) ON DELETE SET NULL,
  medicine_name TEXT NOT NULL,
  governorate TEXT NOT NULL DEFAULT 'صنعاء',
  quantity INTEGER NOT NULL DEFAULT 1,
  notes TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'AVAILABLE', 'UNAVAILABLE')),
  unit_price_yer DOUBLE PRECISION,
  pharmacy_reply TEXT DEFAULT '',
  replied_by TEXT,
  replied_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_inquiries_patient ON availability_inquiries(patient_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_inquiries_pharm ON availability_inquiries(pharmacy_id, created_at DESC);

CREATE TABLE IF NOT EXISTS pharmacy_shipments (
  id TEXT PRIMARY KEY,
  tracking_no TEXT UNIQUE NOT NULL,
  from_pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id),
  to_pharmacy_id TEXT NOT NULL REFERENCES pharmacies(id),
  medicine_id TEXT NOT NULL REFERENCES medicines(id),
  batch_no TEXT NOT NULL,
  quantity INTEGER NOT NULL,
  cold_chain_required BOOLEAN NOT NULL DEFAULT TRUE,
  dispatch_temp_c DOUBLE PRECISION NOT NULL DEFAULT 4.5,
  arrival_temp_c DOUBLE PRECISION,
  status TEXT NOT NULL DEFAULT 'IN_TRANSIT' CHECK (status IN ('REQUESTED', 'IN_TRANSIT', 'RECEIVED_SAFE', 'REJECTED_THERMAL')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  received_at TIMESTAMPTZ
);

-- Patient Medication Reminders & Adherence Logs
CREATE TABLE IF NOT EXISTS reminders (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  medicine_name TEXT NOT NULL,
  dosage TEXT NOT NULL,
  time_of_day TEXT NOT NULL,
  food_relation TEXT DEFAULT 'بعد الأكل',
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  taken_dates JSONB NOT NULL DEFAULT '[]'::jsonb,
  missed_dates JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS notifications (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  type TEXT NOT NULL DEFAULT 'info',
  is_read BOOLEAN NOT NULL DEFAULT FALSE,
  meta JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Tamper-Evident Hash-Chained Audit Logs
CREATE TABLE IF NOT EXISTS audit_logs (
  seq BIGSERIAL PRIMARY KEY,
  id TEXT UNIQUE NOT NULL,
  user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  resource TEXT NOT NULL,
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  prev_hash TEXT NOT NULL,
  entry_hash TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Real Escrow & User Wallets Ledger
CREATE TABLE IF NOT EXISTS wallets (
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  available_balance DOUBLE PRECISION NOT NULL DEFAULT 0,
  held_balance DOUBLE PRECISION NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS wallet_transactions (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('TOPUP', 'ESCROW_HOLD', 'ESCROW_RELEASE', 'ESCROW_REFUND', 'ORDER_PAYMENT', 'CONSULTATION_EARNING', 'PLATFORM_COMMISSION')),
  amount DOUBLE PRECISION NOT NULL,
  reference_id TEXT,
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_wallet_tx_user ON wallet_transactions(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS wallet_topup_requests (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  amount_yer DOUBLE PRECISION NOT NULL,
  payment_method TEXT NOT NULL DEFAULT 'BANK_DEPOSIT' CHECK (payment_method IN ('BANK_DEPOSIT', 'MONEY_TRANSFER')),
  payment_reference TEXT DEFAULT '',
  receipt_image_url TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'PENDING_VERIFICATION' CHECK (status IN ('PENDING_VERIFICATION', 'APPROVED', 'REJECTED')),
  reviewed_by TEXT,
  rejection_reason TEXT DEFAULT '',
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_topup_user ON wallet_topup_requests(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS platform_commissions (
  id TEXT PRIMARY KEY,
  source_type TEXT NOT NULL CHECK (source_type IN ('CONSULTATION', 'ORDER')),
  source_id TEXT NOT NULL,
  doctor_id TEXT REFERENCES doctors(id) ON DELETE SET NULL,
  gross_amount_yer DOUBLE PRECISION NOT NULL,
  commission_rate DOUBLE PRECISION NOT NULL DEFAULT 0.15,
  commission_amount_yer DOUBLE PRECISION NOT NULL,
  provider_net_yer DOUBLE PRECISION NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
