BEGIN;
CREATE SCHEMA healthcare_lab;
SET LOCAL search_path TO healthcare_lab, public;
CREATE TABLE patients (
 patient_id integer PRIMARY KEY,
 birth_date date NOT NULL,
 sex text NOT NULL CHECK (sex IN ('F','M','U')),
 region text NOT NULL
);
CREATE TABLE departments (
 department_id integer PRIMARY KEY,
 department_name text UNIQUE NOT NULL
);
CREATE TABLE appointments (
 appointment_id integer PRIMARY KEY,
 patient_id integer NOT NULL REFERENCES patients,
 department_id integer NOT NULL REFERENCES departments,
 visit_date date NOT NULL,
 status text NOT NULL CHECK (status IN ('attended','no_show','cancelled'))
);
CREATE TABLE invoices (
 invoice_id integer PRIMARY KEY,
 appointment_id integer UNIQUE NOT NULL REFERENCES appointments,
 issued_on date NOT NULL,
 due_on date NOT NULL CHECK (due_on >= issued_on),
 amount numeric(14,2) NOT NULL CHECK (amount > 0),
 payer_type text NOT NULL CHECK (payer_type IN ('self_pay','insurance'))
);
CREATE TABLE payments (
 payment_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 invoice_id integer NOT NULL REFERENCES invoices,
 paid_on date NOT NULL,
 amount numeric(14,2) NOT NULL CHECK (amount > 0),
 channel text NOT NULL CHECK (channel IN ('transfer','card','cash'))
);
INSERT INTO departments VALUES
 (1,'Physiotherapy'),(2,'General medicine'),(3,'Cardiology'),
 (4,'Orthopaedics'),(5,'Diagnostics'),(6,'Paediatrics');
INSERT INTO patients
SELECT g, DATE '1945-01-01' + ((g*197) % 27000),
 (ARRAY['F','M','U'])[1+((g*17)%3)],
 (ARRAY['Lagos','Ogun','Oyo','Other'])[1+((g*13)%4)]
FROM generate_series(1,5000) g;
-- Deterministic pseudo-random patient selection with intentionally uneven frequency.
WITH source AS (
 SELECT g, hashtextextended(g::text,42) & 2147483647::bigint AS h,
 hashtextextended(g::text,73) & 2147483647::bigint AS j,
 hashtextextended(g::text,91) & 2147483647::bigint AS k
 FROM generate_series(1,24000) g
)
INSERT INTO appointments
SELECT g, 1+(h%5000)::int, 1+(j%6)::int,
 DATE '2024-01-01'+(k%731)::int,
 CASE WHEN h%100 < 12 THEN 'no_show' WHEN h%100 < 17 THEN 'cancelled' ELSE 'attended' END
FROM source;
INSERT INTO invoices
SELECT appointment_id, appointment_id, visit_date,
 visit_date+CASE WHEN appointment_id%3=0 THEN 30 ELSE 7 END,
 (5000 + department_id*3500 + (appointment_id%41)*750)::numeric,
 CASE WHEN appointment_id%3=0 THEN 'insurance' ELSE 'self_pay' END
FROM appointments WHERE status='attended';
-- Partial payments, split payments, deliberately missing payments and occasional overpayments.
INSERT INTO payments(invoice_id,paid_on,amount,channel)
SELECT invoice_id,issued_on+(invoice_id%36),
 round(amount*CASE WHEN invoice_id%29=0 THEN 1.10 WHEN invoice_id%4=0 THEN 0.60 ELSE 1.00 END,2),
 (ARRAY['transfer','card','cash'])[1+(invoice_id%3)]
FROM invoices WHERE invoice_id%7<>0;
INSERT INTO payments(invoice_id,paid_on,amount,channel)
SELECT invoice_id,issued_on+45,round(amount*0.40,2),'transfer'
FROM invoices WHERE invoice_id%4=0 AND invoice_id%7<>0 AND invoice_id%29<>0;
CREATE INDEX ix_appointments_patient_date ON appointments(patient_id,visit_date,appointment_id) WHERE status='attended';
CREATE INDEX ix_appointments_department_date ON appointments(department_id,visit_date);
CREATE INDEX ix_payments_invoice_date ON payments(invoice_id,paid_on);
CREATE INDEX ix_invoices_due ON invoices(due_on);
ANALYZE;
COMMIT;
