#!/usr/bin/env python3
"""
Write the one-account portfolio set for a market: <market>_portfolio.set (InpCfgMode = CFG_PER_PRESET).

Each locked preset goes into its own InpP#_* slot (12 inputs) from tools/locked.json. Presets run only if they are
listed (--presets, default = "portfolio" in tools/markets.json) AND have Right/Left locked. Sizing stays fixed lots
unless you pass --risk-exit.

Usage (repo root):
    python tools\\make_portfolio.py --market XAUUSD
    python tools\\make_portfolio.py --market US500 --presets 2,4 --out sets\\US500
    python tools\\make_portfolio.py --market XAUUSD --risk-exit 1.0        # %-risk sanity set (LOT_RISK_EXIT)
    python tools\\make_portfolio.py --market XAUUSD --sss 103 --live        # live naming: SSS 103, panel on
"""
import argparse
import pathlib

import fbx9_common as c

root = c.root


def slot_values(p, cfg):
    """Merge pass1..pass4 locked values for preset p into InpP<p>_* input values (missing -> EA defaults)."""
    v = dict(c.DEFAULT)
    for k in (1, 2, 3, 4):
        for key, val in cfg.get(f"pass{k}", {}).items():
            v[key] = val
    if not (v["right"] > 0 and v["left"] > 0):
        raise SystemExit(f"ERROR: preset P{p} has no locked Right/Left (pass1) in tools/locked.json.")
    return {f"InpP{p}_{c.SLOT[key]}": v[key] for key in c.SLOT}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--market", required=True)
    ap.add_argument("--presets", default=None, help="comma list of preset numbers (default: markets.json 'portfolio')")
    ap.add_argument("--sss", type=int, default=101, help="strategy id (tests 101, live 103)")
    ap.add_argument("--risk-exit", type=float, default=None, help="use LOT_RISK_EXIT with this %% of balance per loss")
    ap.add_argument("--lot", type=float, default=None, help="fixed lot override")
    ap.add_argument("--live", action="store_true", help="chart panel on (default off, as for tests)")
    ap.add_argument("--out", default=None, help="output folder (default: sets\\<market>)")
    a = ap.parse_args()

    mk = c.get_market(a.market)
    presets = [int(x) for x in a.presets.split(",")] if a.presets else list(mk.get("portfolio", []))
    if not presets:
        raise SystemExit(f"ERROR: no presets selected for {a.market}. Lock presets first (locked.json) and list them in "
                         f'markets.json "portfolio", or pass --presets 2,4.')
    locked = c.load_locked(a.market)
    inputs = c.parse_source()
    vals = c.market_values(mk, a.sss)
    vals["InpCfgMode"] = 1
    vals["InpFreqMode"] = 0
    if a.lot is not None:
        vals["InpFixedLot"] = a.lot
    if a.risk_exit is not None:
        vals["InpLotMode"] = 3
        vals["InpRiskExitPct"] = a.risk_exit
    for p in presets:
        if str(p) not in locked:
            raise SystemExit(f"ERROR: P{p} is not in tools/locked.json for {a.market}.")
        vals.update(slot_values(p, locked[str(p)]))

    outdir = pathlib.Path(a.out) if a.out else root / "sets" / a.market
    suffix = "_riskexit" if a.risk_exit is not None else ""
    path = outdir / f"{a.market}_portfolio{suffix}.set"
    c.write_set(path, inputs, vals, {}, enabled=set(presets))
    if a.live:
        # panel on: rewrite with InpShowPanel=true
        txt = path.read_bytes().decode("utf-16").replace("InpShowPanel=false", "InpShowPanel=true")
        path.write_bytes(txt.encode("utf-16"))
    print(f"wrote {path}  (market {a.market}, presets {presets}, SSS {a.sss}, "
          f"lots {'RISK_EXIT %.2f%%' % a.risk_exit if a.risk_exit is not None else vals['InpFixedLot']})")


if __name__ == "__main__":
    main()
