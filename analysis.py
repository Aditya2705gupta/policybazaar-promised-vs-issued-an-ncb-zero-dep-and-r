"""Promised-vs-issued mismatch detection in pandas (the same logic as field_mismatches in sql/queries.sql,
and tests/test_project.py checks they agree), rupee impact, the headline numbers and the report chart.
Run: .venv/bin/python analysis.py"""
from pathlib import Path

import pandas as pd

DATA = Path(__file__).parent / "data"
FIELDS = ["ncb", "zero_dep", "addons", "dates"]
TEST_MONTH = "2026-11"


def read(data: Path = DATA) -> dict[str, pd.DataFrame]:
    t = {n: pd.read_csv(data / f"{n}.csv", keep_default_na=False, na_values=[""])
         for n in ["proposals", "policies", "prior_policies", "assumptions"]}
    t["A"] = dict(zip(t["assumptions"]["name"], t["assumptions"]["value"].astype(float)))
    return t


def _set(s) -> set:
    return set(s.split("|")) if isinstance(s, str) and s else set()


def joined(t) -> pd.DataFrame:
    return t["proposals"].merge(t["policies"], on="proposal_id").merge(t["prior_policies"], on="proposal_id", how="left")


def rule_flags(df: pd.DataFrame) -> pd.Series:
    """Block rules, known before issuance: an entered field differs from what was promised, or the entered NCB
    is above the NCB on the previous policy record."""
    same = lambda a, b: (df[a] == df[b]) | (df[a].isna() & df[b].isna())  # noqa: E731
    differs = ~(same("ncb_entered", "ncb_promised") & same("zero_dep_entered", "zero_dep_promised")
                & same("addons_entered", "addons_promised") & same("start_entered", "start_promised"))
    ncb_on_record = (df["prior_record"] == 1) & (df["ncb_entered"] > df["ncb_eligible"])
    return differs | ncb_on_record


def detect(t) -> pd.DataFrame:
    """One row per material field mismatch: proposal_id, field, promised, issued, rupee_impact."""
    A, df, rows = t["A"], joined(t), []
    comp = A["compensation_prob"] * A["compensation_rs"]
    for r in df.itertuples():
        if r.product != "health_renewal":
            if r.ncb_issued > r.ncb_eligible:  # overstated: recovered at claim time, own-damage claim at risk
                rows.append((r.proposal_id, "ncb", f"{r.ncb_promised:.0f}%", f"{r.ncb_issued:.0f}% (earned {r.ncb_eligible:.0f}%)",
                             r.od_premium * (r.ncb_issued - r.ncb_eligible) / 100 + A["claim_prob_motor"] * A["avg_od_claim"]))
            elif r.ncb_issued < r.ncb_promised:  # customer pays more than agreed
                rows.append((r.proposal_id, "ncb", f"{r.ncb_promised:.0f}%", f"{r.ncb_issued:.0f}%",
                             r.od_premium * (r.ncb_promised - r.ncb_issued) / 100))
            if r.zero_dep_promised == "Yes" and r.zero_dep_issued == "No":
                rows.append((r.proposal_id, "zero_dep", "Yes", "No", A["claim_prob_motor"] * A["avg_depreciation_cut"]))
        missing = _set(r.addons_promised) - _set(r.addons_issued)
        if missing:
            each = A["claim_prob_motor"] * A["avg_motor_addon_benefit"] if r.product != "health_renewal" \
                else A["claim_prob_health"] * A["avg_health_addon_benefit"]
            rows.append((r.proposal_id, "addons", r.addons_promised, r.addons_issued if isinstance(r.addons_issued, str) else "",
                         each * len(missing)))
        if r.start_issued != r.start_promised:
            shift = abs((pd.Timestamp(r.start_issued) - pd.Timestamp(r.start_promised)).days)
            rows.append((r.proposal_id, "dates", r.start_promised, r.start_issued, r.premium_quoted / 365 * shift))
    out = pd.DataFrame(rows, columns=["proposal_id", "field", "promised", "issued", "rupee_impact"])
    out["rupee_impact"] = (out["rupee_impact"] + comp).round(0)
    return out


def caught(t, scores: pd.DataFrame, top_pct: float = 10, month: str = TEST_MONTH) -> dict:
    """What the pre-issuance check catches in one month: block rules, then re-confirm the top_pct% of the
    remaining proposals by risk score."""
    df = joined(t)
    df = df[df["proposal_date"].str.startswith(month)].merge(scores[["proposal_id", "risk_score"]], on="proposal_id")
    df["rule"] = rule_flags(df)
    rest = df[~df["rule"]].sort_values(["risk_score", "proposal_id"], ascending=[False, True])
    picked = set(rest["proposal_id"].head(int(len(df) * top_pct / 100)))  # floor, as in SQL
    m = detect(t)
    m = m[m["proposal_id"].isin(df["proposal_id"])]
    bad = set(m["proposal_id"])
    by_rule, by_risk = bad & set(df.loc[df["rule"], "proposal_id"]), bad & picked
    left = bad - by_rule - by_risk
    n = len(df)
    return {"issued": n, "mismatched": len(bad), "per_1000": round(1000 * len(bad) / n, 1),
            "by_rule": len(by_rule), "by_risk": len(by_risk), "left": len(left),
            "left_per_1000": round(1000 * len(left) / n, 1),
            "caught_share": round(100 * (len(by_rule) + len(by_risk)) / len(bad), 1),
            "rule_flags": int(df["rule"].sum()), "reconfirms": len(picked),
            "rs_at_stake": int(m["rupee_impact"].sum()),
            "rs_avoided": int(m.loc[~m["proposal_id"].isin(left), "rupee_impact"].sum()),
            "reconfirm_cost": int((df["rule"].sum() + len(picked)) * t["A"]["reconfirm_cost_rs"])}


def chart(t, scores, path: Path) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    pcts = list(range(0, 31, 2))
    left = [caught(t, scores, p)["left_per_1000"] for p in pcts]
    base = caught(t, scores, 0)
    fig, ax = plt.subplots(figsize=(7, 3.2), dpi=150)
    ax.axhline(base["per_1000"], color="#a4b0bc", lw=1.5)
    ax.text(30, base["per_1000"] + 1, f"Today: {base['per_1000']}", ha="right", fontsize=9, color="#445564")
    ax.plot(pcts, left, color="#0b5cd5", lw=2, marker="o", ms=3)
    ax.set_xlabel("Proposals re-confirmed by risk score, % of the month (after the block rules)")
    ax.set_ylabel("Mismatches per 1,000 issued")
    ax.set_ylim(0, base["per_1000"] * 1.15)
    for s in ["top", "right"]:
        ax.spines[s].set_visible(False)
    ax.grid(axis="y", color="#e1e6eb")
    fig.tight_layout()
    fig.savefig(path)


def main():
    t = read()
    scores = pd.read_csv(DATA / "risk_scores.csv")
    m = detect(t)
    df = joined(t)
    print("issued policies:", len(df), "with a material mismatch:", m["proposal_id"].nunique(),
          f"({1000 * m['proposal_id'].nunique() / len(df):.1f} per 1,000)")
    print(m.groupby("field")["rupee_impact"].agg(["count", "sum", "mean"]).round(0))
    for p in [0, 10, 20]:
        print(f"Nov, rules + top {p}%:", caught(t, scores, p))
    chart(t, scores, Path(__file__).parent / "report" / "chart.png")


if __name__ == "__main__":
    main()
