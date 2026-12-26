# Tableau dashboard spec: promised vs issued scorecard

Aditya publishes this on Tableau Public from the extracts in `data/`. Until then the README shows
`report/chart.png`.

## Data source

Export three query results from Neon to CSV (`helpers.run(name).to_csv(...)`), or connect Tableau to Postgres
and use them as custom SQL:

- `mismatch_cube` (month x product x insurer: issued, policies_mismatched, ncb, zero_dep, addons, dates, rupee_impact)
- `insurer_field_heatmap` (insurer x field: issued, mismatches, per_1000, rupee_impact, rank_in_field)
- `capture_curve` (pct 0 to 20: reconfirms, by_rule, by_risk, left_per_1000, caught_share, rs_avoided, reconfirm_cost)

No joins between them: each sheet uses one source.

## Sheets

1. **Headline KPI** (`mismatch_cube`): text. Calculated field `Per 1000 = 1000 * SUM([policies_mismatched]) / SUM([issued])`. Filter month = 2026-11.
2. **Insurer x field heatmap** (`insurer_field_heatmap`): highlight table. Rows `insurer`, columns `field`, colour `per_1000` (single orange sequential palette), label `per_1000`. Sort fields NCB, zero-dep, add-ons, dates.
3. **Monthly trend** (`mismatch_cube`): line. Columns `month`, rows a calculated field per field (`1000 * SUM([ncb]) / SUM([issued])` and so on), colour by measure names.
4. **Capture curve** (`capture_curve`): line. Columns `pct`, rows `left_per_1000`, with a reference line at `per_1000` (today). Tooltip: reconfirms, caught_share, rs_avoided, reconfirm_cost.
5. **Rupees by product x field** (`mismatch_cube`): horizontal bar of `SUM(rupee_impact)` split by product, sorted descending.

## Dashboard layout

- Top: the headline number "Mismatches per 1,000 issued, November 2026" with the left-after-check value from
  `capture_curve` at pct = 10 next to it.
- Middle left: the heatmap (sheet 2). Middle right: the capture curve (sheet 4).
- Bottom: monthly trend (sheet 3) and rupees by product x field (sheet 5).
- Filters: product (applies to sheets 1, 3, 5), a `pct` parameter slider (0 to 20) that highlights the point on sheet 4.
- Label at the top: "Synthetic data, not Policybazaar's numbers".

## Click steps

1. Connect to Text file → `mismatch_cube.csv`; add `insurer_field_heatmap.csv` and `capture_curve.csv` as separate data sources.
2. Build sheets 1 to 5 as above. For the heatmap, Marks → Square, drag `per_1000` to Colour and Label.
3. Create parameter `Re-confirm %` (integer 0 to 20, step 1, default 10); on sheet 4 add calculated field `[pct] = [Re-confirm %]` to Colour.
4. New dashboard, 1200 x 900, place sheets per the layout, add the product filter to sheets 1, 3 and 5.
5. Publish to Tableau Public and paste the link below.

## Published link

Not yet published.
