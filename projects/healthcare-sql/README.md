# Healthcare Revenue Cycle & Clinical Operations Analytics

A PostgreSQL portfolio project investigating appointment utilization, repeat encounters, revenue collection, claims aging and payment anomalies. All records are deterministic synthetic data; no real patients, employers or clinical findings are represented.

## Run locally
Create an empty database in pgAdmin (PostgreSQL 14+). Open Query Tool and execute the files in order:
1. [01_setup.sql](01_setup.sql): schema, constraints, 5,000 patients, 24,000 appointments, invoices and payments.
2. [02_analysis.sql](02_analysis.sql): advanced analytical queries and reporting views.
3. [03_validation.sql](03_validation.sql): data quality assertions and execution plan review.

Each script is independent of Supabase. Setup deliberately refuses to overwrite an existing healthcare_lab schema. Use a fresh database for another run.

## Data model
```mermaid
erDiagram
 PATIENTS ||--o{ APPOINTMENTS : attends
 DEPARTMENTS ||--o{ APPOINTMENTS : handles
 APPOINTMENTS ||--o| INVOICES : billed
 INVOICES ||--o{ PAYMENTS : receives
```

## Business questions
- Which departments have the largest outstanding balances and lowest collection rates?
- How does revenue change month over month?
- Which patients return within 30 days of an attended encounter?
- Which departments have persistent no-show problems?
- Which invoices have overdue or excess collections?
- How can a reporting model avoid double counting when invoices have multiple payments?

## Skills demonstrated
Normalized relational modeling, constraints, deterministic generation, CTEs, FILTER aggregates, window functions (LAG, LEAD, DENSE_RANK, rolling sums), date spines, conditional aggregation, percentiles, anti-joins, materialized views, indexing, EXPLAIN ANALYZE, transactions and automated assertions.

## Reporting
Connect Power BI directly to PostgreSQL and import healthcare_lab.invoice_fact and healthcare_lab.monthly_department_kpi. Use invoice_id as the invoice grain and month/department as the KPI grain. Do not sum invoice amounts after joining raw payment rows. Collection rate = total collected / total billed, not the average of departmental percentages.

## Limitations
Synthetic currency amounts are illustrative NGN. Repeat encounters are not hospital readmissions; there are no admission/discharge or severity data. Anomaly flags are review signals, not proof of fraud. Aging and payment metrics use a fixed snapshot of 2026-01-01; payments on or after that date are excluded. No causal or clinical inference is supported. Scripts require execution in a PostgreSQL environment; no measured benchmark or clinical finding is claimed.
