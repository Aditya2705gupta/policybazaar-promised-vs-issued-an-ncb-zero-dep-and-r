# Plan: Promised vs issued mismatch scorecard

## Who uses it at the company

- **Motor and health renewal operations / quality assurance** at an insurance marketplace (Policybazaar first,
  any broker that types the customer's choices into an insurer proposal later). They run the scorecard each week
  and work the pre-issuance flag queue.
- **Insurer partnerships**: the insurer x field heatmap shows which insurer issues something different from
  what was proposed (zero-dep refused on older cars, renewal add-ons dropped, start dates moved).
- **The customer** (motor or health policyholder) sees the result as a "Confirm your cover" step before paying.

## The one question

Per 1,000 issued policies, how many are issued with a material difference from what the customer agreed
(NCB, zero-dep, add-ons, policy dates), where does it happen (insurer x product x field), and how many could a
pre-issuance check catch before the customer pays?

## Data model (synthetic, fixed seed, Sep to Nov 2026)

| Table | Grain | Key columns |
|---|---|---|
| `proposals` | one proposal | product (motor_renewal, motor_port, health_renewal), insurer (A to F, made up), channel (advisor_call, self_serve), advisor_tenure_m, hours_quote_to_pay, days_to_expiry, vehicle_age, prev_claim, prior_record, promised values (ncb, zero_dep, addons, start date), entered values (what went into the insurer proposal), od_premium, premium_quoted |
| `policies` | one issued policy | proposal_id, issued values (ncb, zero_dep, addons, start date), premium_issued |
| `prior_policies` | one per motor proposal | ncb_eligible (earned NCB, the truth), whether the check can see it before issuance |
| `assumptions` | one rupee or rate assumption | name, value, note |
| `risk_scores` | one proposal | model score and the month split (written by `model.py`) |

Mismatch mechanisms, each from a dated public case in RESEARCH.md:
- NCB declared above what was earned (Tribune 15 Dec 2026: 25% proposed vs 20%; Trustpilot 22 Nov 2026: 35% promised, 25% actual) and
  NCB slab typed wrong by an advisor.
- Zero-dep agreed but comprehensive issued (Trustpilot 28 Nov 2026): advisor omission, or insurer refusing zero-dep on an older car.
- Renewal add-on removed (Trustpilot 26 Oct 2026, Accommodation Benefits) and start date moved (26 to 30 Oct; LinkedIn 24 Oct 2026).

## Analysis

- **SQL** (`sql/queries.sql`, 8 queries): proposal-to-policy joins unpivoted to one row per field with UNION ALL,
  material flags, rupee impact joined from `assumptions`, per-1,000 rates, insurer x field heatmap with RANK,
  month trend with LAG, advisor tenure cohort, rupee Pareto with a running total, the risk-capture curve
  (NTILE / cumulative sums), and the flag queue.
- **Python** (`analysis.py`): the same mismatch detection in pandas (tested to agree with SQL), rupee impact,
  the headline numbers and the report chart.
- **Model** (`model.py`): logistic regression on fields known before issuance, predicting a mismatch the rules
  cannot see. Train Sep to Oct, test Nov. Baseline: a three-condition hand rule. Report AUC and recall at the
  top 10% re-confirmed, plus odds ratios so ops can read why a proposal scored high.
- **Pre-issuance check** = block rules (entered value differs from promised; entered NCB above the NCB on
  record) + warn (re-confirm the top X% by risk score). Only high-impact fields block.

## Prototype screen

One page. Stage band: headline + the per-1,000 number + Today/Fix flowchart. Switch:
- **Customer view**: a Policybazaar-style web checkout in a browser window. Three real cases from the queue
  (car NCB, car zero-dep, health add-on). "Today" pays straight through and shows the claim-time surprise;
  "With the cover check" shows promised vs will-be-issued rows, one tap to accept or restore, then pay.
- **Team view**: KPIs, an insurer x field heatmap (product filter), a re-confirm slider (top X% by risk) that
  recomputes caught share, calls and rupees, the flag queue, and "Check the numbers".

## Three test scenarios (differ from the main data)

1. **All clean**: 20 proposals where promised = entered = issued and NCB = earned: 0 mismatches, 0 rule flags.
2. **Claim-year NCB**: a car with a claim last year (earned NCB 0) declared at 25%. With the prior record
   visible the rule blocks it; without it the rules miss it and only the risk score can catch it.
3. **Health renewal, two drifts**: the insurer drops an add-on and moves the start date 4 days. The policy
   counts once in the per-policy rate and twice in the field rates.

## Headline number

Material promised-vs-issued mismatches per 1,000 issued policies in the November test month: today, and
left over after the rules plus re-confirming the top 10% by risk score (both from `analysis.py`).
