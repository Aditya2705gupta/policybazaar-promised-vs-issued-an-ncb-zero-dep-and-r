"""Synthetic proposal-vs-issued policy data, Sep to Nov 2026. Fixed seed, so it reproduces exactly.

No real policy data exists in public, so every row is made up. The mismatch mechanisms copy the dated public
cases in RESEARCH.md (problem log rows 4 and 7):
- NCB declared above what was earned: Tribune 15 Dec 2026 (25% proposed vs 20% earned, Rs1 lakh compensation),
  Trustpilot 22 Nov 2026 (35% promised, 25% actual, recovery letter, own-damage cover forfeited).
- Zero-dep agreed, comprehensive issued: Trustpilot 28 Nov 2026.
- Health renewal add-on removed and renewal date moved 26 to 30 Oct: Trustpilot 26 Oct 2026; policy period
  changed without consent: LinkedIn 24 Oct 2026.
Insurers are "Insurer A" to "Insurer F"; all rates below are my assumptions.
"""
import csv
import random
from datetime import date, timedelta
from pathlib import Path

SEED = 42
DATA = Path(__file__).parent / "data"
START, DAYS = date(2026, 9, 1), 91  # 1 Sep to 30 Nov 2026
INSURERS = ["Insurer A", "Insurer B", "Insurer C", "Insurer D", "Insurer E", "Insurer F"]
SLABS = [0, 20, 25, 35, 45, 50]  # Indian motor NCB slabs
MOTOR_ADDONS = ["Roadside assistance", "Engine protect", "Consumables", "Key replacement"]
HEALTH_ADDONS = ["Accommodation benefit", "Room rent waiver", "OPD cover", "Daily cash", "Maternity cover"]
# insurer-side behaviour (made up): refusing zero-dep on cars over 5 years, dropping a renewal add-on, moving dates
ZD_REFUSE = {"Insurer A": .20, "Insurer B": .15}
ADDON_DROP = {"Insurer C": .035, "Insurer D": .02}
DATE_MOVE = {"Insurer C": .25, "Insurer E": .20}

PROPOSAL_COLS = ["proposal_id", "proposal_date", "product", "insurer", "channel", "advisor_tenure_m",
                 "hours_quote_to_pay", "days_to_expiry", "vehicle_age", "prev_claim", "od_premium", "premium_quoted",
                 "ncb_promised", "zero_dep_promised", "addons_promised", "start_promised",
                 "ncb_entered", "zero_dep_entered", "addons_entered", "start_entered"]
POLICY_COLS = ["policy_id", "proposal_id", "issued_date", "ncb_issued", "zero_dep_issued", "addons_issued",
               "start_issued", "premium_issued"]
PRIOR_COLS = ["proposal_id", "ncb_eligible", "prior_record"]
ASSUMPTIONS = [  # name, value, note: every rupee figure in the scorecard comes from these
    ("claim_prob_motor", 0.12, "share of car policies with an own-damage claim in the year"),
    ("avg_od_claim", 45000, "average own-damage claim, Rs; at risk when NCB was overstated"),
    ("avg_depreciation_cut", 18000, "average depreciation deducted on a claim without zero-dep, Rs"),
    ("claim_prob_health", 0.08, "share of health policies with a claim in the year"),
    ("avg_health_addon_benefit", 20000, "average payout an add-on would have made on a claim, Rs"),
    ("avg_motor_addon_benefit", 3000, "average payout a car add-on would have made on a claim, Rs"),
    ("compensation_prob", 0.02, "share of material mismatches that reach a consumer commission"),
    ("compensation_rs", 100000, "compensation ordered, Rs (Tribune, 15 Dec 2026)"),
    ("reconfirm_cost_rs", 30, "one re-confirmation: about 6 minutes of a service agent, Rs"),
]


def _ncb_up(n):
    return SLABS[min(SLABS.index(n) + 1, len(SLABS) - 1)]


def make(rng: random.Random, i: int) -> tuple[dict, dict, dict | None]:
    pid = f"P{i:05d}"
    d = START + timedelta(days=rng.randrange(DAYS))
    product = rng.choices(["motor_renewal", "motor_port", "health_renewal"], [45, 20, 35])[0]
    motor = product != "health_renewal"
    insurer = rng.choices(INSURERS, [22, 18, 18, 16, 14, 12])[0]
    advisor = rng.random() < .62
    tenure = rng.choice([1, 2, 3, 4, 5] * 2 + list(range(6, 49))) if advisor else 0
    hours = round(min(72, rng.expovariate(1 / 10)), 1)
    to_expiry = rng.choice(list(range(-6, 31)) + [1, 2, 3, 5, 7, 10, 14] * 2)
    age = rng.randint(1, 12) if motor else 0
    prev_claim = int(motor and rng.random() < .12)
    od = round(rng.uniform(6000, 22000), -1) if motor else 0
    premium = round((od * 1.35 if motor else rng.uniform(9000, 42000)), -1)
    expiry = d + timedelta(days=to_expiry)
    start = expiry + timedelta(days=1)
    if start < d + timedelta(days=1):  # already lapsed: cover starts the day after payment
        start = d + timedelta(days=1)

    # promised: what the customer agreed on the quote or the advisor call
    eligible = None
    if motor:
        eligible = 0 if prev_claim else rng.choices(SLABS, [8, 18, 22, 22, 15, 15])[0]
        over = .004 + .008 * advisor + .03 * (product == "motor_port") + .10 * prev_claim
        ncb_p = (25 if prev_claim else _ncb_up(eligible)) if rng.random() < over and eligible < 50 else eligible
        zd_p = "Yes" if rng.random() < (.72 if age <= 5 else .38) else "No"
        pool = MOTOR_ADDONS
    else:
        ncb_p = zd_p = None
        pool = HEALTH_ADDONS
    addons_p = sorted(rng.sample(pool, rng.choices([0, 1, 2, 3], [20, 35, 30, 15])[0]))

    # entered: what went into the insurer proposal (advisor typing errors; rushed and new advisors err more)
    err = (.003 + .012 * (tenure and tenure < 6) + .006 * (hours < 2)) if advisor else .0015
    ncb_e, zd_e, addons_e, start_e = ncb_p, zd_p, list(addons_p), start
    if motor and rng.random() < err:
        ncb_e = _ncb_up(ncb_p) if ncb_p < 50 and rng.random() < .7 else SLABS[max(SLABS.index(ncb_p) - 1, 0)]
    if motor and zd_p == "Yes" and rng.random() < err * 1.2:
        zd_e = "No"
    if addons_p and rng.random() < err:
        addons_e.remove(rng.choice(addons_p))
    if rng.random() < err * .5:
        start_e = start + timedelta(days=rng.choice([-30, -1, 1, 2, 30]))
    if product == "motor_port" and rng.random() < .008 + .012 * advisor:  # wrong previous-policy expiry (Tribune)
        start_e = start + timedelta(days=rng.choice([-15, -7, 7, 15]))

    # issued: the insurer issues what was entered, except where it refuses or changes something
    ncb_i, zd_i, addons_i, start_i = ncb_e, zd_e, list(addons_e), start_e
    if zd_e == "Yes" and rng.random() < (ZD_REFUSE.get(insurer, .02) if age > 5 else .003):
        zd_i = "No"
    if addons_i and rng.random() < (ADDON_DROP.get(insurer, .004) * len(addons_i) if not motor else .002):
        addons_i.remove(rng.choice(addons_i))
    if not motor and to_expiry <= 1 and rng.random() < DATE_MOVE.get(insurer, .03):
        start_i = start_e + timedelta(days=rng.randint(2, 5))

    premium_i = round(premium - (od * .15 if zd_i != zd_e else 0), -1)  # zero-dep costs about 15% of own damage
    proposal = dict(zip(PROPOSAL_COLS, [pid, d, product, insurer, "advisor_call" if advisor else "self_serve", tenure,
                                        hours, to_expiry, age, prev_claim, od, premium,
                                        ncb_p, zd_p, "|".join(addons_p), start,
                                        ncb_e, zd_e, "|".join(sorted(addons_e)), start_e]))
    issued = d + timedelta(days=rng.choice([0, 0, 1, 1, 2]))
    policy = dict(zip(POLICY_COLS, [f"Y{i:05d}", pid, issued, ncb_i, zd_i, "|".join(sorted(addons_i)), start_i, premium_i]))
    # the check sees the earned NCB for same-insurer renewals, and for 40% of ports (prior insurer lookup)
    prior = dict(zip(PRIOR_COLS, [pid, eligible, int(product == "motor_renewal" or rng.random() < .4)])) if motor else None
    return proposal, policy, prior


def _write(name, cols, rows):
    with (DATA / f"{name}.csv").open("w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols)
        w.writeheader()
        w.writerows(rows)


def generate(rows: int = 9000) -> Path:
    rng = random.Random(SEED)
    DATA.mkdir(exist_ok=True)
    made = [make(rng, i) for i in range(1, rows + 1)]
    made.sort(key=lambda m: (m[0]["proposal_date"], m[0]["proposal_id"]))
    _write("proposals", PROPOSAL_COLS, [m[0] for m in made])
    _write("policies", POLICY_COLS, [m[1] for m in made])
    _write("prior_policies", PRIOR_COLS, [m[2] for m in made if m[2]])
    _write("assumptions", ["name", "value", "note"], [dict(zip(["name", "value", "note"], a)) for a in ASSUMPTIONS])
    return DATA / "proposals.csv"


if __name__ == "__main__":
    print(f"wrote {generate()}")
    import model  # the risk score depends on the data, so it is refreshed with it
    model.main()
