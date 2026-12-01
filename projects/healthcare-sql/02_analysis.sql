BEGIN;
SET LOCAL search_path TO healthcare_lab, public;
-- One row per invoice: aggregate payments before joining to prevent fanout.
CREATE VIEW invoice_fact AS
WITH p AS (
 SELECT invoice_id, SUM(amount) AS collected, COUNT(*) AS payment_count,
 MIN(paid_on) AS first_payment_on
 FROM payments WHERE paid_on < DATE '2026-01-01' GROUP BY invoice_id
)
SELECT i.invoice_id,a.patient_id,a.department_id,d.department_name,i.payer_type,
 i.issued_on,i.due_on,i.amount AS billed,COALESCE(p.collected,0) AS collected,
 GREATEST(i.amount-COALESCE(p.collected,0),0) AS outstanding,
 GREATEST(COALESCE(p.collected,0)-i.amount,0) AS excess,
 COALESCE(p.payment_count,0) AS payment_count,p.first_payment_on,
 CASE WHEN i.amount <= COALESCE(p.collected,0) THEN 'settled'
 WHEN i.due_on >= DATE '2026-01-01' THEN 'not_due'
 WHEN DATE '2026-01-01'-i.due_on <= 30 THEN '1-30'
 WHEN DATE '2026-01-01'-i.due_on <= 60 THEN '31-60'
 WHEN DATE '2026-01-01'-i.due_on <= 90 THEN '61-90'
 ELSE '90+' END AS aging_bucket
FROM invoices i JOIN appointments a USING(appointment_id)
JOIN departments d USING(department_id) LEFT JOIN p USING(invoice_id)
WHERE i.issued_on < DATE '2026-01-01';

-- Month spine retains departments even when there are no appointments or invoices.
CREATE MATERIALIZED VIEW monthly_department_kpi AS
WITH spine AS (
 SELECT m::date AS month,d.department_id,d.department_name
 FROM generate_series(DATE '2024-01-01',DATE '2025-12-01',INTERVAL '1 month') m
 CROSS JOIN departments d
), a AS (
 SELECT date_trunc('month',visit_date)::date AS month,department_id,
 COUNT(*) AS booked,COUNT(*) FILTER(WHERE status='attended') AS attended,
 COUNT(*) FILTER(WHERE status='no_show') AS no_show,
 COUNT(*) FILTER(WHERE status='cancelled') AS cancelled
 FROM appointments GROUP BY 1,2
), f AS (
 SELECT date_trunc('month',issued_on)::date AS month,department_id,
 SUM(billed) AS billed,SUM(collected) AS collected,SUM(outstanding) AS outstanding
 FROM invoice_fact GROUP BY 1,2
)
SELECT s.*,COALESCE(a.booked,0) AS booked,COALESCE(a.attended,0) AS attended,
 COALESCE(a.no_show,0) AS no_show,COALESCE(a.cancelled,0) AS cancelled,
 COALESCE(f.billed,0) AS billed,COALESCE(f.collected,0) AS collected,
 COALESCE(f.outstanding,0) AS outstanding,
 ROUND(100.0*a.no_show/NULLIF(a.booked-a.cancelled,0),2) AS no_show_pct,
 ROUND(100.0*f.collected/NULLIF(f.billed,0),2) AS collection_pct
FROM spine s LEFT JOIN a USING(month,department_id) LEFT JOIN f USING(month,department_id);
CREATE UNIQUE INDEX ix_monthly_kpi ON monthly_department_kpi(month,department_id);

-- 1. Month-on-month billed growth, rolling three-month billing and department rank.
WITH trend AS (
 SELECT *,LAG(billed) OVER(PARTITION BY department_id ORDER BY month) AS prior_billed,
 SUM(billed) OVER(PARTITION BY department_id ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS rolling_3m_billed,
 DENSE_RANK() OVER(PARTITION BY month ORDER BY billed DESC) AS revenue_rank
 FROM monthly_department_kpi
)
SELECT month,department_name,billed,prior_billed,
 ROUND(100*(billed-prior_billed)/NULLIF(prior_billed,0),2) AS mom_pct,
 rolling_3m_billed,revenue_rank FROM trend ORDER BY month,revenue_rank;

-- 2. Repeat attended encounter within 30 days; exclude right-censored index encounters.
WITH v AS (
 SELECT patient_id,appointment_id,department_id,visit_date,
 LEAD(visit_date) OVER(PARTITION BY patient_id ORDER BY visit_date,appointment_id) AS next_visit
 FROM appointments WHERE status='attended'
)
SELECT d.department_name,COUNT(*) AS eligible_encounters,
 COUNT(*) FILTER(WHERE next_visit-visit_date BETWEEN 0 AND 30) AS repeat_30d,
 ROUND(100.0*COUNT(*) FILTER(WHERE next_visit-visit_date BETWEEN 0 AND 30)/NULLIF(COUNT(*),0),2) AS repeat_pct
FROM v JOIN departments d USING(department_id)
WHERE visit_date <= DATE '2025-12-01' GROUP BY d.department_name;

-- 3. Aging and collection performance by payer.
SELECT payer_type,aging_bucket,COUNT(*) AS invoices,SUM(billed) AS billed,
 SUM(collected) AS collected,SUM(outstanding) AS outstanding
FROM invoice_fact GROUP BY payer_type,aging_bucket ORDER BY payer_type,aging_bucket;

-- 4. Cash flow by actual payment month (distinct from invoice cohort collection).
SELECT date_trunc('month',paid_on)::date AS cash_month,channel,SUM(amount) AS cash_received
FROM payments WHERE paid_on < DATE '2026-01-01' GROUP BY 1,2 ORDER BY 1,2;

-- 5. Exceptions: invoices without payments, overpayments and overdue balances.
SELECT invoice_id,department_name,billed,collected,outstanding,excess,
 CASE WHEN excess>0 THEN 'overpayment' WHEN payment_count=0 THEN 'no payment'
 ELSE 'overdue balance' END AS review_reason
FROM invoice_fact
WHERE excess>0 OR payment_count=0 OR (outstanding>0 AND due_on<DATE '2026-01-01')
ORDER BY GREATEST(excess,outstanding) DESC;

-- 6. Payment speed distribution among invoices with at least one payment.
SELECT department_name,COUNT(*) AS paid_invoices,
 percentile_cont(0.5) WITHIN GROUP(ORDER BY first_payment_on-issued_on) AS median_days,
 percentile_cont(0.9) WITHIN GROUP(ORDER BY first_payment_on-issued_on) AS p90_days
FROM invoice_fact WHERE first_payment_on IS NOT NULL GROUP BY department_name;

-- 7. Patients with appointments but no attended encounter (anti-join).
SELECT p.patient_id,p.region FROM patients p
WHERE EXISTS(SELECT 1 FROM appointments a WHERE a.patient_id=p.patient_id)
AND NOT EXISTS(SELECT 1 FROM appointments a WHERE a.patient_id=p.patient_id AND a.status='attended');

-- 8. Revenue concentration: top 10 patients per department, ties included.
WITH totals AS (
 SELECT department_id,patient_id,SUM(billed) AS billed FROM invoice_fact GROUP BY 1,2
), ranked AS (
 SELECT *,DENSE_RANK() OVER(PARTITION BY department_id ORDER BY billed DESC) AS rank,
 SUM(billed) OVER(PARTITION BY department_id) AS department_total FROM totals
)
SELECT *,ROUND(100*billed/NULLIF(department_total,0),2) AS contribution_pct
FROM ranked WHERE rank<=10 ORDER BY department_id,rank;

-- 9. Persistent no-show problem: three consecutive months over 15%.
WITH flags AS (
 SELECT *,COUNT(*) FILTER(WHERE no_show_pct>15) OVER(
 PARTITION BY department_id ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS breach_months
 FROM monthly_department_kpi
)
SELECT month,department_name,no_show_pct FROM flags WHERE breach_months=3;

-- 10. Reconciliation bridge: billed - collected = outstanding - excess.
SELECT department_name,SUM(billed) AS billed,SUM(collected) AS collected,
 SUM(outstanding) AS outstanding,SUM(excess) AS excess,
 SUM(billed-collected-outstanding+excess) AS reconciliation_difference
FROM invoice_fact GROUP BY department_name;
COMMIT;
