-- Every query starts with "-- name: <query_name>". helpers.py runs them by name.
-- Postgres (Neon). helpers.py sets the search_path to this project's schema, so use bare table names.
-- Each query is self-contained (the API runs one at a time), so the first three CTEs repeat:
--   a: the rupee assumptions, j: proposal joined to its issued policy and previous-policy record,
--   m: one row per material promised-vs-issued field mismatch with its rupee impact.

-- name: mismatch_cube
-- Month x product x insurer: issued policies, policies with a material mismatch, mismatches per field, rupees.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.issued_date, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, y.premium_issued,
         r.ncb_eligible, r.prior_record,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing,
         (p.ncb_entered IS DISTINCT FROM p.ncb_promised OR p.zero_dep_entered IS DISTINCT FROM p.zero_dep_promised
          OR p.addons_entered IS DISTINCT FROM p.addons_promised OR p.start_entered IS DISTINCT FROM p.start_promised
          OR COALESCE(r.prior_record = 1 AND p.ncb_entered > r.ncb_eligible, false)) AS rule_flag
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
), m AS (
  SELECT j.proposal_id, f.field, f.promised, f.issued, ROUND((f.rs + a.comp)::numeric) AS rupee_impact
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    ('ncb', CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
                 WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END,
     ncb_promised::int || '%', ncb_issued::int || '%'),
    ('zero_dep', CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END, 'Yes', 'No'),
    ('addons', CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
                    * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END,
     replace(addons_promised, '|', ', '), coalesce(replace(addons_issued, '|', ', '), 'none')),
    ('dates', CASE WHEN start_issued <> start_promised
                   THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END,
     start_promised, start_issued)
  ) AS f(field, rs, promised, issued)
  WHERE f.rs IS NOT NULL
), per_policy AS (
  SELECT proposal_id,
         COUNT(*) FILTER (WHERE field = 'ncb') AS ncb, COUNT(*) FILTER (WHERE field = 'zero_dep') AS zero_dep,
         COUNT(*) FILTER (WHERE field = 'addons') AS addons, COUNT(*) FILTER (WHERE field = 'dates') AS dates,
         SUM(rupee_impact) AS rupee_impact
  FROM m GROUP BY proposal_id
)
SELECT left(j.proposal_date, 7) AS month, j.product, j.insurer,
       COUNT(*) AS issued,
       COUNT(pp.proposal_id) AS policies_mismatched,
       COALESCE(SUM(pp.ncb), 0) AS ncb, COALESCE(SUM(pp.zero_dep), 0) AS zero_dep,
       COALESCE(SUM(pp.addons), 0) AS addons, COALESCE(SUM(pp.dates), 0) AS dates,
       COALESCE(SUM(pp.rupee_impact), 0) AS rupee_impact
FROM j LEFT JOIN per_policy pp USING (proposal_id)
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- name: insurer_field_heatmap
-- Insurer x field mismatches per 1,000 issued policies the field applies to (NCB and zero-dep: car policies only),
-- ranked within each field. The Tableau heatmap.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.issued_date, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, y.premium_issued,
         r.ncb_eligible, r.prior_record,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
), m AS (
  SELECT j.proposal_id, f.field, ROUND((f.rs + a.comp)::numeric) AS rupee_impact
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    ('ncb', CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
                 WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END),
    ('zero_dep', CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END),
    ('addons', CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
                    * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END),
    ('dates', CASE WHEN start_issued <> start_promised
                   THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END)
  ) AS f(field, rs)
  WHERE f.rs IS NOT NULL
), denom AS (
  SELECT j.insurer, f.field, COUNT(*) AS issued
  FROM j CROSS JOIN (VALUES ('ncb'), ('zero_dep'), ('addons'), ('dates')) AS f(field)
  WHERE f.field IN ('addons', 'dates') OR j.product <> 'health_renewal'
  GROUP BY 1, 2
), hits AS (
  SELECT j.insurer, m.field, COUNT(*) AS mismatches, SUM(m.rupee_impact) AS rupee_impact
  FROM m JOIN j USING (proposal_id) GROUP BY 1, 2
)
SELECT d.insurer, d.field, d.issued, COALESCE(h.mismatches, 0) AS mismatches,
       ROUND(1000.0 * COALESCE(h.mismatches, 0) / d.issued, 1) AS per_1000,
       COALESCE(h.rupee_impact, 0) AS rupee_impact,
       RANK() OVER (PARTITION BY d.field ORDER BY 1.0 * COALESCE(h.mismatches, 0) / d.issued DESC) AS rank_in_field
FROM denom d LEFT JOIN hits h USING (insurer, field)
ORDER BY d.field, rank_in_field;

-- name: monthly_trend
-- Mismatches per 1,000 issued policies by field and month, and the change from the month before (LAG).
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, r.ncb_eligible,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
), m AS (
  SELECT j.proposal_id, f.field
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    ('ncb', CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
                 WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END),
    ('zero_dep', CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END),
    ('addons', CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
                    * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END),
    ('dates', CASE WHEN start_issued <> start_promised
                   THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END)
  ) AS f(field, rs)
  WHERE f.rs IS NOT NULL
), mo AS (
  SELECT left(proposal_date, 7) AS month, COUNT(*) AS issued FROM j GROUP BY 1
), c AS (
  SELECT left(j.proposal_date, 7) AS month, m.field, COUNT(*) AS mismatches
  FROM m JOIN j USING (proposal_id) GROUP BY 1, 2
)
SELECT c.month, c.field, mo.issued, c.mismatches,
       ROUND(1000.0 * c.mismatches / mo.issued, 1) AS per_1000,
       ROUND(1000.0 * c.mismatches / mo.issued, 1)
         - LAG(ROUND(1000.0 * c.mismatches / mo.issued, 1)) OVER (PARTITION BY c.field ORDER BY c.month) AS change_vs_last_month
FROM c JOIN mo USING (month)
ORDER BY c.field, c.month;

-- name: rupee_pareto
-- Which product x field mismatches carry the rupees: total and average impact, share and running share.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, r.ncb_eligible,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
), m AS (
  SELECT j.proposal_id, j.product, f.field, ROUND((f.rs + a.comp)::numeric) AS rupee_impact
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    ('ncb', CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
                 WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END),
    ('zero_dep', CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END),
    ('addons', CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
                    * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END),
    ('dates', CASE WHEN start_issued <> start_promised
                   THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END)
  ) AS f(field, rs)
  WHERE f.rs IS NOT NULL
), g AS (
  SELECT product, field, COUNT(*) AS mismatches, SUM(rupee_impact) AS rupee_impact, ROUND(AVG(rupee_impact)) AS avg_rupee
  FROM m GROUP BY 1, 2
)
SELECT product, field, mismatches, rupee_impact, avg_rupee,
       ROUND(100.0 * rupee_impact / SUM(rupee_impact) OVER (), 1) AS share_pct,
       ROUND(100.0 * SUM(rupee_impact) OVER (ORDER BY rupee_impact DESC, product, field) / SUM(rupee_impact) OVER (), 1) AS running_share_pct
FROM g
ORDER BY rupee_impact DESC, product, field;

-- name: advisor_cohort
-- Proposal entry errors and issued mismatches per 1,000 by who typed the proposal and how fast it was paid.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, r.ncb_eligible,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing,
         (p.ncb_entered IS DISTINCT FROM p.ncb_promised OR p.zero_dep_entered IS DISTINCT FROM p.zero_dep_promised
          OR p.addons_entered IS DISTINCT FROM p.addons_promised OR p.start_entered IS DISTINCT FROM p.start_promised) AS entry_error
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
), m AS (
  SELECT DISTINCT j.proposal_id
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    (CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
          WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END),
    (CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END),
    (CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
          * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END),
    (CASE WHEN start_issued <> start_promised THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END)
  ) AS f(rs)
  WHERE f.rs IS NOT NULL
), cohort AS (
  SELECT j.*,
         CASE WHEN channel = 'self_serve' THEN '1 Self-serve'
              WHEN advisor_tenure_m < 6 THEN '2 Advisor, under 6 months'
              WHEN advisor_tenure_m < 12 THEN '3 Advisor, 6 to 11 months'
              WHEN advisor_tenure_m < 24 THEN '4 Advisor, 1 to 2 years'
              ELSE '5 Advisor, 2 years or more' END AS who,
         CASE WHEN hours_quote_to_pay < 2 THEN 'Under 2 hours' ELSE '2 hours or more' END AS pace
  FROM j
)
SELECT substr(who, 3) AS who, pace, COUNT(*) AS proposals,
       ROUND(1000.0 * COUNT(*) FILTER (WHERE entry_error) / COUNT(*), 1) AS entry_errors_per_1000,
       ROUND(1000.0 * COUNT(m.proposal_id) / COUNT(*), 1) AS mismatched_per_1000
FROM cohort c LEFT JOIN m USING (proposal_id)
GROUP BY who, pace
ORDER BY who, pace DESC;

-- name: capture_curve
-- November (the test month): what the pre-issuance check catches. Block rules first, then re-confirm the top
-- pct% of the month's proposals by risk score (from model.py), taken from the ones the rules let through.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp,
         MAX(value) FILTER (WHERE name = 'reconfirm_cost_rs') AS reconfirm_cost
  FROM assumptions
), j AS (
  SELECT p.*, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, r.ncb_eligible, r.prior_record,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing,
         (p.ncb_entered IS DISTINCT FROM p.ncb_promised OR p.zero_dep_entered IS DISTINCT FROM p.zero_dep_promised
          OR p.addons_entered IS DISTINCT FROM p.addons_promised OR p.start_entered IS DISTINCT FROM p.start_promised
          OR COALESCE(r.prior_record = 1 AND p.ncb_entered > r.ncb_eligible, false)) AS rule_flag
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
  WHERE p.proposal_date LIKE '2026-11%'
), m AS (
  SELECT j.proposal_id, SUM(ROUND((f.rs + a.comp)::numeric)) AS rupee_impact
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    (CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
          WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END),
    (CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END),
    (CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
          * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END),
    (CASE WHEN start_issued <> start_promised THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END)
  ) AS f(rs)
  WHERE f.rs IS NOT NULL
  GROUP BY j.proposal_id
), ranked AS (
  SELECT j.proposal_id, j.rule_flag, m.rupee_impact, m.proposal_id IS NOT NULL AS bad,
         CASE WHEN NOT j.rule_flag
              THEN ROW_NUMBER() OVER (PARTITION BY j.rule_flag ORDER BY s.risk_score DESC, j.proposal_id) END AS rk
  FROM j JOIN risk_scores s USING (proposal_id) LEFT JOIN m USING (proposal_id)
), tot AS (
  SELECT COUNT(*) AS issued, COUNT(*) FILTER (WHERE bad) AS mismatched,
         COUNT(*) FILTER (WHERE rule_flag) AS rule_flags, COUNT(*) FILTER (WHERE bad AND rule_flag) AS by_rule,
         COALESCE(SUM(rupee_impact), 0) AS rs_at_stake,
         COALESCE(SUM(rupee_impact) FILTER (WHERE rule_flag), 0) AS rs_by_rule
  FROM ranked
)
SELECT g.pct, t.issued, t.mismatched, t.rule_flags, floor(t.issued * g.pct / 100.0)::int AS reconfirms,
       t.by_rule, COUNT(r.proposal_id) FILTER (WHERE r.bad) AS by_risk,
       ROUND(1000.0 * t.mismatched / t.issued, 1) AS per_1000,
       ROUND(1000.0 * (t.mismatched - t.by_rule - COUNT(r.proposal_id) FILTER (WHERE r.bad)) / t.issued, 1) AS left_per_1000,
       ROUND(100.0 * (t.by_rule + COUNT(r.proposal_id) FILTER (WHERE r.bad)) / t.mismatched, 1) AS caught_share,
       t.rs_at_stake, t.rs_by_rule + COALESCE(SUM(r.rupee_impact), 0) AS rs_avoided,
       (t.rule_flags + floor(t.issued * g.pct / 100.0)) * MAX(a.reconfirm_cost) AS reconfirm_cost
FROM generate_series(0, 20) AS g(pct) CROSS JOIN tot t CROSS JOIN a
LEFT JOIN ranked r ON r.rk <= floor(t.issued * g.pct / 100.0)
GROUP BY g.pct, t.issued, t.mismatched, t.rule_flags, t.by_rule, t.rs_at_stake, t.rs_by_rule
ORDER BY g.pct;

-- name: flag_queue
-- November pre-issuance flag queue: every proposal a block rule stops, plus the top 20% of the month by risk
-- score (rk is the risk rank among the proposals the rules let through). The "issued" columns are what the
-- insurer issued without the check: the answer key for each flag.
WITH a AS (
  SELECT MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_od_claim') AS od_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_depreciation_cut') AS zd_risk,
         MAX(value) FILTER (WHERE name = 'claim_prob_motor') * MAX(value) FILTER (WHERE name = 'avg_motor_addon_benefit') AS motor_addon,
         MAX(value) FILTER (WHERE name = 'claim_prob_health') * MAX(value) FILTER (WHERE name = 'avg_health_addon_benefit') AS health_addon,
         MAX(value) FILTER (WHERE name = 'compensation_prob') * MAX(value) FILTER (WHERE name = 'compensation_rs') AS comp
  FROM assumptions
), j AS (
  SELECT p.*, y.issued_date, y.ncb_issued, y.zero_dep_issued, y.addons_issued, y.start_issued, y.premium_issued,
         r.ncb_eligible, r.prior_record,
         ARRAY(SELECT unnest(string_to_array(p.addons_promised, '|'))
               EXCEPT SELECT unnest(string_to_array(y.addons_issued, '|'))) AS missing,
         (p.ncb_entered IS DISTINCT FROM p.ncb_promised OR p.zero_dep_entered IS DISTINCT FROM p.zero_dep_promised
          OR p.addons_entered IS DISTINCT FROM p.addons_promised OR p.start_entered IS DISTINCT FROM p.start_promised
          OR COALESCE(r.prior_record = 1 AND p.ncb_entered > r.ncb_eligible, false)) AS rule_flag
  FROM proposals p JOIN policies y USING (proposal_id) LEFT JOIN prior_policies r USING (proposal_id)
  WHERE p.proposal_date LIKE '2026-11%'
), m AS (
  SELECT j.proposal_id, f.field, f.promised, f.issued, ROUND((f.rs + a.comp)::numeric) AS rupee_impact
  FROM j CROSS JOIN a CROSS JOIN LATERAL (VALUES
    ('ncb', CASE WHEN ncb_issued > ncb_eligible THEN od_premium * (ncb_issued - ncb_eligible) / 100 + a.od_risk
                 WHEN ncb_issued < ncb_promised THEN od_premium * (ncb_promised - ncb_issued) / 100 END,
     ncb_promised::int || '%', ncb_issued::int || '%'),
    ('zero_dep', CASE WHEN zero_dep_promised = 'Yes' AND zero_dep_issued = 'No' THEN a.zd_risk END, 'Yes', 'No'),
    ('addons', CASE WHEN cardinality(missing) > 0 THEN cardinality(missing)
                    * CASE WHEN product = 'health_renewal' THEN a.health_addon ELSE a.motor_addon END END,
     replace(addons_promised, '|', ', '), coalesce(replace(addons_issued, '|', ', '), 'none')),
    ('dates', CASE WHEN start_issued <> start_promised
                   THEN premium_quoted / 365 * abs(start_issued::date - start_promised::date) END,
     start_promised, start_issued)
  ) AS f(field, rs, promised, issued)
  WHERE f.rs IS NOT NULL
), top_field AS (  -- the costliest mismatch on each policy, and how many fields drifted
  SELECT DISTINCT ON (proposal_id) proposal_id, field, promised, issued,
         SUM(rupee_impact) OVER (PARTITION BY proposal_id) AS rupee_impact,
         COUNT(*) OVER (PARTITION BY proposal_id) AS fields
  FROM m ORDER BY proposal_id, rupee_impact DESC, field
), ranked AS (
  SELECT j.*, s.risk_score,
         CASE WHEN NOT j.rule_flag
              THEN ROW_NUMBER() OVER (PARTITION BY j.rule_flag ORDER BY s.risk_score DESC, j.proposal_id) END AS rk,
         COUNT(*) OVER () AS month_issued
  FROM j JOIN risk_scores s USING (proposal_id)
)
SELECT r.proposal_id, r.proposal_date, r.issued_date::date - r.proposal_date::date AS days_to_issue,
       r.product, r.insurer, r.channel, r.vehicle_age, r.days_to_expiry,
       CASE WHEN r.rule_flag THEN 'block' ELSE 'warn' END AS action, r.rk, r.risk_score,
       CASE WHEN r.rule_flag THEN
         CASE WHEN r.prior_record = 1 AND r.ncb_entered > r.ncb_eligible
                THEN 'Entered NCB ' || r.ncb_entered::int || '% is above ' || r.ncb_eligible::int || '% on the last policy'
              WHEN r.ncb_entered IS DISTINCT FROM r.ncb_promised
                THEN 'NCB in the proposal (' || r.ncb_entered::int || '%) differs from the quote (' || r.ncb_promised::int || '%)'
              WHEN r.zero_dep_entered IS DISTINCT FROM r.zero_dep_promised THEN 'Zero-dep agreed but left out of the proposal'
              WHEN r.addons_entered IS DISTINCT FROM r.addons_promised THEN 'Add-on agreed but left out of the proposal'
              ELSE 'Start date in the proposal differs from the quote' END
       ELSE
         CASE WHEN r.zero_dep_promised = 'Yes' AND r.vehicle_age > 5 THEN 'Zero-dep on a car ' || r.vehicle_age || ' years old'
              WHEN r.product = 'health_renewal' AND r.days_to_expiry < 0 THEN 'Renewal paid ' || -r.days_to_expiry || ' days after expiry'
              WHEN r.product = 'health_renewal' AND r.days_to_expiry <= 1 THEN 'Renewal paid on or a day before expiry'
              WHEN r.product = 'motor_port' AND r.prior_record = 0 THEN 'Switching insurer, NCB not on record'
              WHEN r.prev_claim = 1 THEN 'Claim on the previous policy'
              WHEN r.product = 'health_renewal' AND r.addons_promised IS NOT NULL
                THEN cardinality(string_to_array(r.addons_promised, '|')) || ' add-ons on the renewal'
              ELSE 'Several smaller risk signs' END
       END AS reason,
       t.proposal_id IS NOT NULL AS mismatch, t.field, t.promised, t.issued, COALESCE(t.fields, 0) AS fields,
       COALESCE(t.rupee_impact, 0) AS rupee_impact,
       r.ncb_promised, r.ncb_entered, r.ncb_issued, r.ncb_eligible, r.zero_dep_promised, r.zero_dep_issued,
       r.addons_promised, r.addons_issued, r.start_promised, r.start_issued,
       r.od_premium, r.premium_quoted, r.premium_issued, r.month_issued
FROM ranked r LEFT JOIN top_field t USING (proposal_id)
WHERE r.rule_flag OR r.rk <= floor(r.month_issued * 0.2)
ORDER BY (r.rule_flag) DESC, COALESCE(t.rupee_impact, 0) DESC, r.proposal_id;

-- name: assumptions
-- The rupee and rate assumptions behind every impact figure (data/assumptions.csv).
SELECT name, value, note FROM assumptions ORDER BY name;
