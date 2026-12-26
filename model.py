"""Interpretable mismatch risk score: logistic regression on fields known before issuance.

It ranks the proposals the block rules cannot judge (insurer refusals, dropped renewal add-ons, moved dates, NCB
with no previous record) so ops re-confirms the riskiest first. Train Sep to Oct 2026, test Nov 2026.
Baseline: a hand rule that counts three warning signs. Writes data/risk_scores.csv, data/model_coefficients.csv
and data/model_metrics.csv. Run: .venv/bin/python model.py"""
import numpy as np
import pandas as pd
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score

import analysis

FEATURES = {  # name shown to ops: how it is computed
    "Zero-dep on a car over 5 years": lambda d: (d.zero_dep_promised == "Yes") & (d.vehicle_age > 5),
    "Health renewal paid within 1 day of expiry": lambda d: (d["product"] == "health_renewal") & (d.days_to_expiry <= 1),
    "Health add-ons on the renewal": lambda d: (d["product"] == "health_renewal") * d.addons_promised.fillna("").str.count(r"[^|]+"),
    "Car switching insurer, no NCB record": lambda d: (d["product"] == "motor_port") & (d.prior_record == 0),
    "Claim on the previous policy": lambda d: d.prev_claim == 1,
    "Advisor under 6 months": lambda d: (d.channel == "advisor_call") & (d.advisor_tenure_m < 6),
    "Paid within 2 hours of the quote": lambda d: d.hours_quote_to_pay < 2,
    **{f"Insurer {x}": (lambda x: lambda d: d.insurer == f"Insurer {x}")(x) for x in "BCDEF"},  # vs Insurer A
}


def features(df: pd.DataFrame) -> pd.DataFrame:
    return pd.DataFrame({k: f(df).astype(float) for k, f in FEATURES.items()}, index=df.index)


def baseline(X: pd.DataFrame) -> pd.Series:
    return X[["Zero-dep on a car over 5 years", "Health renewal paid within 1 day of expiry",
              "Car switching insurer, no NCB record"]].sum(axis=1)


def recall_at(score, y, ids, k: int) -> float:
    order = pd.DataFrame({"s": score, "y": y, "id": ids}).sort_values(["s", "id"], ascending=[False, True])
    return order["y"].head(k).sum() / max(y.sum(), 1)


def main():
    t = analysis.read()
    df = analysis.joined(t)
    df["rule"] = analysis.rule_flags(df)
    df["y"] = df["proposal_id"].isin(analysis.detect(t)["proposal_id"]).astype(int)
    df["split"] = np.where(df["proposal_date"].str.startswith(analysis.TEST_MONTH), "test", "train")
    X = features(df)
    fit = (df["split"] == "train") & ~df["rule"]  # the model only judges what the rules let through
    lr = LogisticRegression(max_iter=1000).fit(X[fit], df.loc[fit, "y"])
    df["risk_score"] = lr.predict_proba(X)[:, 1].round(4)

    test = (df["split"] == "test") & ~df["rule"]
    y, ids = df.loc[test, "y"], df.loc[test, "proposal_id"]
    n_month = int((df["split"] == "test").sum())
    top10 = n_month // 10  # 10% of the whole month, taken from the proposals the rules let through
    metrics = {
        "test_proposals": int(test.sum()), "test_mismatches": int(y.sum()),
        "auc_model": round(roc_auc_score(y, df.loc[test, "risk_score"]), 3),
        "auc_baseline": round(roc_auc_score(y, baseline(X[test])), 3),
        "recall_top10_model": round(float(recall_at(df.loc[test, "risk_score"], y, ids, top10)), 3),
        "recall_top10_baseline": round(float(recall_at(baseline(X[test]), y, ids, top10)), 3),
    }
    coefs = pd.DataFrame({"feature": list(FEATURES), "coef": lr.coef_[0].round(3),
                          "odds_ratio": np.exp(lr.coef_[0]).round(2)}).sort_values("coef", ascending=False)
    df[["proposal_id", "split", "risk_score"]].to_csv(analysis.DATA / "risk_scores.csv", index=False)
    coefs.to_csv(analysis.DATA / "model_coefficients.csv", index=False)
    pd.DataFrame(list(metrics.items()), columns=["metric", "value"]).to_csv(analysis.DATA / "model_metrics.csv", index=False)
    print(metrics)
    print(coefs.to_string(index=False))
    return metrics


if __name__ == "__main__":
    main()
