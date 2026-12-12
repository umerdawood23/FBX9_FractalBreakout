#!/usr/bin/env python3
"""
FBX9 trade-CSV analyzer (Stage 0b / Stage 5 helper).

Input : the CSV written by FBX9_FractalBreakout.mq5 when InpExportCSV=true in a
        SINGLE Strategy Tester run (MetaTrader Common\\Files\\FBX9_<symbol>_S<id>_tester.csv).
Output: console tables + CSV files in --out (default ./fbx9_report).

Usage : python fbx9_analyze.py FBX9_XAUUSD_QDM_S101_tester.csv
        python fbx9_analyze.py trades.csv --since 2025-01-01 --until 2026-11-06
        python fbx9_analyze.py trades.csv --contract 100 --block 5 --paths 10000
        python fbx9_analyze.py FBX9_US500_QDM_S101_tester.csv --market US500   (contract + cost-stress steps from tools\\markets.json)

Needs : pip install pandas numpy
"""
import argparse
import json
import os
import pathlib
import numpy as np
import pandas as pd


def stats(g, contract):
    n = len(g)
    if n == 0:
        return pd.Series(dtype=float)
    wins = g[g.net_profit > 0]
    loss = g[g.net_profit <= 0]
    gp, gl = wins.net_profit.sum(), -loss.net_profit.sum()
    avg_w = wins.net_profit.mean() if len(wins) else 0.0
    avg_l = -loss.net_profit.mean() if len(loss) else 0.0
    return pd.Series({
        "trades": n,
        "win_pct": 100.0 * len(wins) / n,
        "net_usd": g.net_profit.sum(),
        "avg_win": avg_w,
        "avg_loss": avg_l,
        "payoff": avg_w / avg_l if avg_l > 0 else np.nan,
        "PF": gp / gl if gl > 0 else np.nan,
        "exp_usd": g.net_profit.mean(),
        "net_pct_sum": g.pnl_pct.sum(),
        "avg_pct": g.pnl_pct.mean(),
    })


def table(df, key, contract):
    return df.groupby(key).apply(lambda g: stats(g, contract)).round(3)


def mc_block_bootstrap(daily, initial, paths, block, seed=7):
    """Block bootstrap of daily net P&L (fixed-lot dollars). Returns dict of percentiles."""
    rng = np.random.default_rng(seed)
    d = len(daily)
    block = max(1, min(block, d))
    nblk = int(np.ceil(d / block))
    dd_all, fin_all = [], []
    done = 0
    while done < paths:
        m = min(2000, paths - done)
        starts = rng.integers(0, d - block + 1, size=(m, nblk))
        idx = (starts[:, :, None] + np.arange(block)[None, None, :]).reshape(m, -1)[:, :d]
        eq = initial + np.cumsum(daily[idx], axis=1)
        peak = np.maximum.accumulate(np.concatenate([np.full((m, 1), initial), eq], axis=1), axis=1)[:, 1:]
        dd = (peak - eq) / np.maximum(peak, 1e-9) * 100.0
        dd_all.append(dd.max(axis=1))
        fin_all.append(eq[:, -1])
        done += m
    dd_all, fin_all = np.concatenate(dd_all), np.concatenate(fin_all)
    return {
        "maxDD%_median": np.percentile(dd_all, 50),
        "maxDD%_p95": np.percentile(dd_all, 95),
        "maxDD%_p99": np.percentile(dd_all, 99),
        "final_p05": np.percentile(fin_all, 5),
        "final_median": np.percentile(fin_all, 50),
        "P(final<initial)": float((fin_all < initial).mean()),
        "P(DD>50%)": float((dd_all > 50).mean()),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--market", default=None, help="market key in tools/markets.json: sets contract and cost-stress steps")
    ap.add_argument("--contract", type=float, default=None, help="contract size per lot (default 100 = gold, or from --market)")
    ap.add_argument("--initial", type=float, default=10000.0)
    ap.add_argument("--since", default=None)
    ap.add_argument("--until", default=None)
    ap.add_argument("--stress", default=None, help="extra USD cost per lot (round turn); default 0,10,20,40,80 (gold) or from --market")
    ap.add_argument("--paths", type=int, default=10000)
    ap.add_argument("--block", type=int, default=5, help="block length in days for the bootstrap")
    ap.add_argument("--out", default="fbx9_report")
    a = ap.parse_args()
    if a.market:
        mfile = pathlib.Path(__file__).resolve().parents[1] / "tools" / "markets.json"
        mk = json.loads(mfile.read_text()).get(a.market)
        if mk is None:
            raise SystemExit(f"ERROR: market '{a.market}' not in {mfile}")
        if a.contract is None:
            a.contract = float(mk["contract"])
        if a.stress is None:
            a.stress = mk["stress"]
    if a.contract is None:
        a.contract = 100.0
    if a.stress is None:
        a.stress = "0,10,20,40,80"

    df = pd.read_csv(a.csv)
    df["entry_time"] = pd.to_datetime(df["entry_time"], format="%Y.%m.%d %H:%M:%S", errors="coerce")
    df["exit_time"] = pd.to_datetime(df["exit_time"], format="%Y.%m.%d %H:%M:%S", errors="coerce")
    df = df.dropna(subset=["entry_time", "exit_time"]).sort_values("exit_time")
    if a.since:
        df = df[df.entry_time >= pd.Timestamp(a.since)]
    if a.until:
        df = df[df.entry_time <= pd.Timestamp(a.until) + pd.Timedelta(days=1)]
    if df.empty:
        raise SystemExit("No trades in the selected window.")

    # price-normalised P&L: fixed-lot dollars scale with the gold price, so also look at % of notional
    df["pnl_pct"] = df.net_profit / (df.entry_price * df.volume * a.contract) * 100.0
    df["year"] = df.entry_time.dt.year
    df["hour"] = df.entry_time.dt.hour
    df["weekday"] = df.entry_time.dt.day_name()

    os.makedirs(a.out, exist_ok=True)
    pd.set_option("display.width", 200)
    pd.set_option("display.max_columns", 30)

    print("\n=== OVERALL ===")
    overall = stats(df, a.contract)
    print(overall.round(3).to_string())
    w, W, L = overall.win_pct / 100.0, overall.avg_win, overall.avg_loss
    if L > 0:
        be = L / (W + L) * 100.0
        print(f"\nBreak-even win rate at this payoff: {be:.1f}%  (actual {overall.win_pct:.1f}%, margin {overall.win_pct - be:.1f} pts)")
        for wr in (0.78, 0.75, 0.72):
            pf = (wr * W) / ((1 - wr) * L)
            print(f"  PF if win rate fell to {wr*100:.0f}%: {pf:.2f}")

    for name, key in [("YEAR", "year"), ("PRESET", "preset"), ("SIDE", "direction"),
                      ("ENTRY HOUR (server)", "hour"), ("WEEKDAY", "weekday"), ("EXIT REASON", "exit_reason")]:
        t = table(df, key, a.contract)
        print(f"\n=== BY {name} ===")
        print(t.to_string())
        t.to_csv(os.path.join(a.out, f"by_{key}.csv"))

    # concentration
    wins = df[df.net_profit > 0].net_profit.sort_values(ascending=False)
    tot = df.net_profit.sum()
    if tot > 0 and len(wins):
        k1, k5 = max(1, int(len(wins) * 0.01)), max(1, int(len(wins) * 0.05))
        print(f"\n=== CONCENTRATION ===\nTop 1% of winners = {100*wins.iloc[:k1].sum()/tot:.1f}% of net; top 5% = {100*wins.iloc[:k5].sum()/tot:.1f}% of net")
        yr = df.groupby("year").pnl_pct.sum()
        if yr.sum() > 0:
            print(f"Best year share of normalised profit: {100*yr.max()/yr.sum():.1f}% ({int(yr.idxmax())}); years negative: {(yr<0).sum()} of {len(yr)}")

    # preset correlation of daily P&L (redundancy check)
    daily_p = df.pivot_table(index=df.exit_time.dt.date, columns="preset", values="net_profit", aggfunc="sum").fillna(0.0)
    if daily_p.shape[1] > 1:
        c = daily_p.corr().round(2)
        print("\n=== PRESET DAILY-P&L CORRELATION ===")
        print(c.to_string())
        c.to_csv(os.path.join(a.out, "preset_corr.csv"))

    # cost stress: extra USD per lot, round turn
    print("\n=== COST STRESS (extra USD per lot, round turn) ===")
    rows = []
    for x in [float(v) for v in a.stress.split(",")]:
        adj = df.net_profit - x * df.volume
        gp, gl = adj[adj > 0].sum(), -adj[adj <= 0].sum()
        rows.append({"extra_per_lot": x, "net_usd": adj.sum(), "PF": gp / gl if gl > 0 else np.nan,
                     "win_pct": 100 * (adj > 0).mean(), "exp_usd": adj.mean()})
    st = pd.DataFrame(rows).round(3)
    print(st.to_string(index=False))
    st.to_csv(os.path.join(a.out, "cost_stress.csv"), index=False)
    print(f"Break-even extra cost: ${df.net_profit.sum()/df.volume.sum():.1f} per lot round turn "
          f"(~${df.net_profit.sum()/df.volume.sum()/a.contract:.2f} per oz)")

    # Monte Carlo on daily P&L: iid (block=1) vs block bootstrap
    daily = df.groupby(df.exit_time.dt.date).net_profit.sum().values
    print(f"\n=== MONTE CARLO ({a.paths} paths, fixed-lot dollars, initial {a.initial:.0f}) ===")
    res = {"iid_days": mc_block_bootstrap(daily, a.initial, a.paths, 1),
           f"block_{a.block}d": mc_block_bootstrap(daily, a.initial, a.paths, a.block)}
    mc = pd.DataFrame(res).round(3)
    print(mc.to_string())
    mc.to_csv(os.path.join(a.out, "monte_carlo.csv"))
    print("\nIf block DD is clearly worse than iid DD, profits/losses cluster: size from the BLOCK number.")
    print(f"\nFiles written to {os.path.abspath(a.out)}")


if __name__ == "__main__":
    main()
