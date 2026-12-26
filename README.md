# Catch NCB, zero-dep and add-on mismatches before the customer pays

An independent project on **Policybazaar**, built with public information by Aditya Gupta, B.Tech, NSUT.
It is not affiliated with or endorsed by Policybazaar.

**Live prototype:** https://policybazaar-promised-vs-issued-an.vercel.app  |  **Report:** [report/report.pdf](report/report.pdf)

> Synthetic data, generated to match public facts. Findings are illustrative, not the company's real numbers.

**Headline:** car and health renewal policies issued with a different NCB, zero-dep, add-on or start date
than the customer agreed: **54.3 → 22.1 per 1,000** (synthetic November, 3,074 proposals), with block rules
plus re-confirming the riskiest 10% of proposals.

![Mismatches per 1,000 issued against the share of proposals re-confirmed](report/chart.png)

## Problem

In the car flow the NCB percentage and add-ons are typed by an advisor or a form, and nothing checks them
before the customer pays. Health renewal (mobile, OTP, plan and add-ons, pay) shows no comparison of the old
policy with the new one. The customer finds the difference after paying, often at claim time. Public cases
logged in Muse's research (RESEARCH.md, problem log rows 4 and 7, checked 26 Dec 2026):

- Trustpilot, 28 Nov 2026: zero-dep agreed, comprehensive issued.
- Trustpilot, 22 Nov 2026: NCB promised 35%, actual 25%; a recovery letter, an extra payment, own-damage cover forfeited.
- [Tribune, 15 Dec 2026](https://www.tribuneindia.com/news/ludhiana/policybazaar-in-soup-over-misleading-offer-while-issuing-motor-insurance-to-ludhiana-man/):
  a consumer commission ordered Rs1 lakh compensation after an enhanced 25% NCB was proposed against 20%,
  with a wrong previous-policy expiry in the proposal summary (an older policy, a recent order).
- Trustpilot, 26 Oct 2026: a health renewal where the Accommodation Benefits add-on was removed without
  consent and the renewal date moved from 26 to 30 Oct; correction refused.
- LinkedIn, 24 Oct 2026: policy period changed without consent, with extra premium.

The research found no NCB verification, cover confirmation or renewal diff feature as of 26 Dec 2026.

## The customer

A car or health policyholder renewing through an advisor call or the website.

1. Gets a quote, often on a call: NCB, zero-dep, add-ons, the price.
2. The advisor types those choices into the insurer's proposal.
3. Pays on a summary page.
4. The insurer issues the policy, sometimes with a different NCB, without zero-dep on an older car, without an
   add-on, or from a later date.
5. Finds out at claim time: a recovery letter for the NCB gap, depreciation cut from the claim, an add-on that
   is not there.

It hurts at step 5, when the customer has the least leverage and the most at stake. The cases above, in the
research's words: "NCB promised 35%, actual 25%, recovery letter + extra payment, OD forfeited" and
"Accommodation Benefits add-on removed without consent, renewal date 26->30 Oct, rep stopped answering,
correction refused". RESEARCH.md logs the reviews by date and site; it does not carry their full text or links,
so I quote its summary, not the reviewers.

## Product thinking

- **Why this first:** every mismatch is measurable from fields the platform already holds (quoted or proposed
  vs issued) and each one has a rupee value: extra premium, cover lost at claim time, compensation, a lost
  renewal. Fixing it before payment is cheaper than fixing it through a grievance.
- **Success metric:** mismatches per 1,000 issued policies, by field, and the share caught before issuance.
- **Guardrail:** payment completion and time to issue on renewals. A score only flags a proposal for a person to
  re-confirm; it never cancels or reprices a policy on its own.
- **Smallest version worth shipping:** the block rules and a "Confirm your cover" step for car renewals, then
  the risk score at 10% re-confirmed.
- **Trade-off:** strict checks slow issuance. Only the four high-impact fields (NCB, zero-dep, add-ons,
  dates) block; the rest warn, and re-confirmation is capped at 10% of proposals. In this sample that is 370
  re-confirmations a month (12.0% of proposals), about Rs11,100 of agent time at Rs30 each (assumed).
- **What to test next:** shadow mode (run the check, show nothing) for 4 weeks, compared with complaints and
  claim-time recoveries; then an A/B test of the review step on renewals.

## Business questions

- How many issued policies per 1,000 differ from what the customer agreed, and in which field?
- Which insurer x field cells are worst, and are they advisor errors or insurer-side changes?
- How many mismatches can rules catch before issuance, and how many more does a risk score add per
  re-confirmation?
- What does a mismatch cost the customer, and what does the check cost the team?

## Findings

1. **54.3 of every 1,000 November policies differ from what was agreed** (167 of 3,074): NCB 18.9, zero-dep
   14.0, dates 12.4, add-ons 9.8 per 1,000.
2. **Block rules alone catch 63 of the 167 (37.7%)** with 63 re-confirmations. Every rule hit in this sample
   was a real mismatch: a typed difference from the quote or the NCB on record goes straight into the policy.
3. **The risk score finds what the proposal cannot show.** Re-confirming the riskiest 10% of the month (307)
   catches 36 more, leaving 22.1 per 1,000 (59.3% caught). At 15% it leaves 14.0, at 20% 12.0.
4. **The logistic regression beats a hand rule**: AUC 0.802 against 0.742 on November, and 34.6% of the hidden
   mismatches in the 307 re-confirmed, against 24.0%. The strongest signs: zero-dep agreed on a car over 5
   years (odds ratio 10.35) and a health renewal paid on or within a day of expiry (8.34).
5. **NCB carries the money**: 35% of mismatches but 59.5% of the expected cost (Rs16.1 lakh of Rs27.0 lakh,
   Sep to Nov). In November the check keeps Rs6.2 lakh of Rs9.1 lakh expected cost off customers.
6. **Two insurers drive two fields** (Sep to Nov): Insurer A and B issue without zero-dep on 49.2 and 41.9 per
   1,000 car policies (next 7.7); Insurer C drops a health add-on on 27.3 per 1,000 (next 13.4).
7. **New advisors who close fast type the most errors**: 73.3 entry errors per 1,000 for advisors under 6
   months on proposals paid within 2 hours, against 2.1 for self-serve proposals paid later.

## Recommendations

1. **Add a "Confirm your cover" step before payment on car and health renewals.** What the customer agreed
   next to what will be issued, one line per change, a button to accept or restore it. Owner: motor and
   health renewal product. Expected impact in this sample: 54.3 to 22.1 mismatches per 1,000. Test: 4 weeks
   in shadow mode, then an A/B test with complaints per 1,000 and payment completion as the metrics.
2. **Check the typed NCB against the previous-policy record before the proposal goes to the insurer.** Owner:
   motor operations. In this sample it alone catches 37.7% of mismatches with no false alarms. Test: replay
   last quarter's proposals and count the NCB recovery letters it would have stopped.
3. **Share the insurer x field heatmap with insurers monthly.** Ask Insurer A and B for a "zero-dep not
   available" answer at quote time on cars over 5 years, and Insurer C to list add-on changes in the renewal
   notice. Owner: insurer partnerships. Test: that cell's rate per 1,000, month on month.

## SQL queries

| Query | Purpose | Rows |
|---|---|---|
| `mismatch_cube` | proposal-to-policy join, one row per field (LATERAL VALUES), material flags and rupee impact, rolled up by month x product x insurer | 54 |
| `insurer_field_heatmap` | mismatches per 1,000 by insurer x field, RANK within each field | 24 |
| `monthly_trend` | per-field rate by month with the change from last month (LAG) | 12 |
| `rupee_pareto` | expected rupee cost by product x field, share and running share | 10 |
| `advisor_cohort` | entry errors and mismatches per 1,000 by advisor tenure x time to pay | 10 |
| `capture_curve` | November: block rules, then the top 0 to 20% by risk score re-confirmed (ROW_NUMBER) | 21 |
| `flag_queue` | November pre-issuance queue: block and warn flags, reason, answer key, rupees | 677 |
| `assumptions` | the rupee and rate assumptions | 9 |

Python: `analysis.py` (the same detection in pandas, the headline, the chart) and `model.py` (logistic
regression, train Sep to Oct, test Nov, against a hand-rule baseline). Tableau: `tableau/dashboard_spec.md`.

## Walkthrough

1. **Customer view**, "Car, NCB", "With the cover check": the review page shows "You agreed 25%" next to
   "Will be issued 20% (your last policy)" in yellow. Tap "Use 20% from my last policy": the premium goes up
   by the NCB gap. Tap "Confirm cover and pay".
2. Tap **"Today"**: the same case is a plain summary and a pay button; after paying, a red card shows the
   claim-time recovery.
3. Try **"Car, zero-dep"** (insurer will not issue zero-dep on an 11-year-old car) and **"Health, add-on"**
   (OPD cover dropped from the renewal).
4. Flip to the **team view**: four KPIs, the insurer x field heatmap, and the flag queue. Drag the re-confirm
   slider (0 to 20%) or pick a product: the rate, the share caught, the re-confirmations and the rupees
   recompute. "Re-confirm" on a flag shows what the answer key says it would have found.
5. **Check the numbers** links each number to its SQL lines and CSV files.

## Tested with

`tests/test_project.py` (pytest, runs on Neon):

1. **All clean**: 20 car and health proposals where promised = entered = issued: 0 mismatches, 0 rule flags. Passes.
2. **Claim-year NCB**: a car with a claim last year (earned NCB 0) declared at 25%. With the record visible the
   block rule fires; switching insurer without a record it does not, and the risk score ranks it above a clean
   renewal. Impact Rs9,900 (Rs2,500 NCB gap + Rs5,400 expected claim + Rs2,000 compensation risk). Passes.
3. **Health renewal, two drifts**: the insurer drops an add-on and moves the start date 4 days. Two field
   mismatches, one policy in the per-1,000 rate, no rule flag. Passes.

Also: the data reproduces from the seed, every query returns rows on Neon, SQL and pandas agree field by field
and on the capture curve at 0, 10 and 20%, and the model beats the hand rule on AUC and recall.

## How I used AI

Claude wrote the first versions of the generator, the SQL, the model, the page and this README. I checked
the logic with the three scenarios above and a test that pandas and SQL agree. One correction: the SQL block
rule came out NULL for health proposals (a NULL NCB compared with NULL), so health renewals were never ranked
by the risk score and SQL caught 42 mismatches at 20% where pandas caught 67. I wrapped the NCB condition in
`COALESCE(..., false)`. I also cut the first error rates, which gave an unrealistic 167 mismatches per 1,000.

## Decisions

- **Synthetic data, six made-up insurers.** No public source has promised and issued fields; real insurer
  names would suggest real rates.
- **"Promised" means the quote or call summary is recorded as structured fields.** The check needs it; if a
  call summary is free text today, capturing it is step zero.
- **November is the test month** for the model and every page number; the heatmap in the report uses Sep to Nov.
- **A flagged proposal counts as caught**: I assume the re-confirmation finds the mismatch (see Limitations).
- **"Days to issue" instead of "days open"** in the queue: the data is history, so the honest figure is the
  window between proposal and issue (0 to 2 days) in which the check has to run.
- **Website mock, not a phone**: renewals in the research run on the website (mobile, OTP, pay), so the
  customer view is a browser window. There was no `app/logo.png`, so the bar shows the name as text.
- **Figtree type and a generic blue accent**: I could not open policybazaar.com's CSS in this build, so I kept
  the design master's font instead of guessing the site's.
- **Rupee values are expected costs** built from assumed claim rates (`data/assumptions.csv`), with the Rs1 lakh
  compensation from the Tribune order as the one sourced figure.

## Limitations

- Synthetic data: the mismatches were planted with my rates, so real numbers will differ.
- A re-confirmation is assumed to always find the mismatch; some customers will not answer.
- Rupee values are expected costs from assumptions, not measured losses.
- One test month with 104 hidden mismatches: too few for a stable precision.
- The AI variant (reading the issued policy PDF against the proposal summary) is not built; this compares
  structured fields only.

## Reproduce

Needs a Postgres connection string in `.env` as `DATABASE_URL` (a free Neon database works).

```bash
pip install -r requirements.txt
python generate_dataset.py      # writes data/*.csv (fixed seed) and runs model.py for the risk scores
python helpers.py               # loads the CSVs into Postgres and runs every query in sql/queries.sql
python -m pytest -q
```

`python analysis.py` prints the headline numbers and redraws `report/chart.png`.
