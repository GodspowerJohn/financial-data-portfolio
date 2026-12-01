BEGIN;
SET LOCAL search_path TO healthcare_lab, public;
DO $$
BEGIN
 IF (SELECT COUNT(*) FROM patients) <> 5000 THEN RAISE EXCEPTION 'Patient count mismatch'; END IF;
 IF (SELECT COUNT(*) FROM appointments) <> 24000 THEN RAISE EXCEPTION 'Appointment count mismatch'; END IF;
 IF (SELECT COUNT(*) FROM monthly_department_kpi) <> 144 THEN RAISE EXCEPTION 'Month spine mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM invoices i JOIN appointments a USING(appointment_id)
 WHERE a.status <> 'attended' OR i.issued_on <> a.visit_date) THEN RAISE EXCEPTION 'Invalid invoice'; END IF;
 IF EXISTS(SELECT 1 FROM payments p JOIN invoices i USING(invoice_id)
 WHERE p.paid_on < i.issued_on) THEN RAISE EXCEPTION 'Payment predates invoice'; END IF;
 IF (SELECT COUNT(*) FROM invoice_fact) <> (SELECT COUNT(*) FROM invoices) THEN RAISE EXCEPTION 'Invoice grain mismatch'; END IF;
 IF EXISTS(SELECT invoice_id FROM invoice_fact GROUP BY invoice_id HAVING COUNT(*)<>1) THEN RAISE EXCEPTION 'Duplicate invoice facts'; END IF;
 IF EXISTS(SELECT 1 FROM invoice_fact WHERE billed-collected<>outstanding-excess) THEN RAISE EXCEPTION 'Reconciliation failure'; END IF;
 IF (SELECT SUM(collected) FROM invoice_fact) IS DISTINCT FROM
 (SELECT SUM(amount) FROM payments WHERE paid_on<DATE '2026-01-01') THEN RAISE EXCEPTION 'Cash tie-out failure'; END IF;
 IF (SELECT SUM(billed) FROM monthly_department_kpi) IS DISTINCT FROM
 (SELECT SUM(amount) FROM invoices) THEN RAISE EXCEPTION 'KPI billing mismatch'; END IF;
 IF EXISTS(SELECT 1 FROM monthly_department_kpi WHERE booked<>attended+no_show+cancelled) THEN RAISE EXCEPTION 'Appointment status mismatch'; END IF;
 RAISE NOTICE 'All 11 assertions passed';
END $$;
-- Inspect real execution statistics; do not assume an index is always faster.
EXPLAIN (ANALYZE, BUFFERS)
SELECT appointment_id,visit_date FROM appointments
WHERE patient_id=100 AND status='attended' ORDER BY visit_date,appointment_id;
EXPLAIN (ANALYZE, BUFFERS)
SELECT department_id,SUM(billed),SUM(collected) FROM invoice_fact GROUP BY department_id;
-- Refresh after approved source changes; fixed snapshot remains intentional.
REFRESH MATERIALIZED VIEW monthly_department_kpi;
COMMIT;
