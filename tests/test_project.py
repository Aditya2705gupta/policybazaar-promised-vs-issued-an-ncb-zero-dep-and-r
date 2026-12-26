import os
import sys
from pathlib import Path

import pandas as pd
import pytest

ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(ROOT))
import analysis  # noqa: E402
import model  # noqa: E402
from generate_dataset import ASSUMPTIONS, generate  # noqa: E402
from helpers import load, queries, run  # noqa: E402

needs_db = pytest.mark.skipif(not os.environ.get("DATABASE_URL") and not (ROOT / ".env").exists(),
                              reason="needs DATABASE_URL (Neon)")


def test_data_reproduces():
    assert generate().read_text() == generate().read_text()


def test_queries_are_named():
    assert len(queries()) >= 6, "sql/queries.sql needs 6 to 10 named queries"


@needs_db
def test_every_query_runs_on_neon():
    generate()
    load()
    for name in queries():
        assert len(run(name)), f"{name} returned no rows"


@needs_db
def test_sql_and_pandas_agree():
    t, scores = analysis.read(), pd.read_csv(analysis.DATA / "risk_scores.csv")
    py = analysis.detect(t)
    cube = run("mismatch_cube")
    for f in analysis.FIELDS:
        assert cube[f].sum() == (py["field"] == f).sum(), f
    assert cube["policies_mismatched"].sum() == py["proposal_id"].nunique()
    assert abs(cube["rupee_impact"].sum() - py["rupee_impact"].sum()) <= len(py)  # rounding only
    curve = run("capture_curve").set_index("pct")
    for pct in [0, 10, 20]:
        c = analysis.caught(t, scores, pct)
        assert (curve.loc[pct, "by_rule"], curve.loc[pct, "by_risk"], curve.loc[pct, "reconfirms"]) == \
               (c["by_rule"], c["by_risk"], c["reconfirms"])


def test_model_beats_the_hand_rule():
    m = dict(pd.read_csv(analysis.DATA / "model_metrics.csv").values)
    assert m["auc_model"] > m["auc_baseline"] and m["recall_top10_model"] > m["recall_top10_baseline"]


# ---- Three scenarios that differ from the main data (PLAN.md) ----

def _case(i, product="motor_renewal", **kw):
    motor = product != "health_renewal"
    row = dict(proposal_id=f"T{i:03d}", proposal_date="2026-11-10", product=product, insurer="Insurer A",
               channel="advisor_call", advisor_tenure_m=24, hours_quote_to_pay=8.0, days_to_expiry=10,
               vehicle_age=3 if motor else 0, prev_claim=0, od_premium=10000.0 if motor else 0.0, premium_quoted=13500.0,
               ncb_promised=20.0 if motor else None, zero_dep_promised="Yes" if motor else None,
               addons_promised="Consumables" if motor else "Accommodation benefit|Room rent waiver",
               start_promised="2026-11-21", ncb_eligible=20.0 if motor else None, prior_record=1 if motor else None)
    row.update(kw)
    for f in ["ncb", "zero_dep", "addons", "start"]:
        row.setdefault(f"{f}_entered", row[f"{f}_promised"])
        row.setdefault(f"{f}_issued", row[f"{f}_entered"])
    return row


def _tables(rows):
    df = pd.DataFrame(rows)
    t = {"proposals": df, "policies": df[["proposal_id", "ncb_issued", "zero_dep_issued", "addons_issued", "start_issued"]],
         "prior_policies": df[df["product"] != "health_renewal"][["proposal_id", "ncb_eligible", "prior_record"]]}
    t["proposals"] = df.drop(columns=["ncb_issued", "zero_dep_issued", "addons_issued", "start_issued", "ncb_eligible", "prior_record"])
    t["A"] = {n: float(v) for n, v, _ in ASSUMPTIONS}
    return t


def test_scenario_all_clean():
    rows = [_case(i, "health_renewal" if i % 3 == 0 else "motor_renewal") for i in range(20)]
    t = _tables(rows)
    assert analysis.detect(t).empty
    assert not analysis.rule_flags(analysis.joined(t)).any()


def test_scenario_claim_year_ncb():
    seen = _case(1, prev_claim=1, ncb_promised=25.0, ncb_eligible=0.0, prior_record=1)
    unseen = _case(2, product="motor_port", prev_claim=1, ncb_promised=25.0, ncb_eligible=0.0, prior_record=0)
    clean = _case(3)
    t = _tables([seen, unseen, clean])
    m = analysis.detect(t)
    assert set(m["proposal_id"]) == {"T001", "T002"} and set(m["field"]) == {"ncb"}
    # 25% overstated on Rs10,000 own damage = Rs2,500 recovery, plus the expected own-damage claim and compensation
    assert m["rupee_impact"].iloc[0] == round(2500 + .12 * 45000 + .02 * 100000)
    assert analysis.rule_flags(analysis.joined(t)).tolist() == [True, False, False]  # blocked only when the record is visible
    coef = dict(pd.read_csv(analysis.DATA / "model_coefficients.csv")[["feature", "coef"]].values)
    X = model.features(analysis.joined(t))
    score = X.mul(pd.Series(coef)).sum(axis=1)
    assert score.iloc[1] > score.iloc[2]  # the risk score ranks the unseen one above a clean renewal


def test_scenario_health_renewal_two_drifts():
    r = _case(1, "health_renewal", days_to_expiry=0, addons_issued="Room rent waiver", start_issued="2026-11-25")
    t = _tables([r, _case(2, "health_renewal")])
    m = analysis.detect(t)
    assert sorted(m["field"]) == ["addons", "dates"]
    assert m["proposal_id"].nunique() == 1  # one policy in the per-1,000 rate, two field mismatches
    assert not analysis.rule_flags(analysis.joined(t)).any()  # insurer-side drift: only the risk score can see it
