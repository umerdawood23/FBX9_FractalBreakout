# Changelog
## v0.10
- First build: 9 presets, BE / trail / salvage ladder, news/regime/health/ML hooks (all off by default).
- Baseline (all 9 presets, XAUUSD_QDM, 2020.01.01-2026.11.12, real ticks, fixed 0.10): net +59,076, PF 1.42, 4,948 trades, win 80.62%, equity DD 16.60%.

# Blueprint change log (for Blueprint v2, compiled at project end)
- Magic number FF = preset number 01-09 (amended from timeframe code).
- Stage 0 replication gate added before Stage 3.
- Last ~3 months held out as an untouched vault; costs stress ladder; block-bootstrap Monte Carlo (trades cluster).
- Portfolio heat cap, news CSV handling, regime filter, health throttle, prop-firm table.

## v0.11
- `InpFastTicks`: skip ticks inside the same M1 bar when management is bar-based and DD breakers are off (speed only; results must match v0.10 - validate before relying on it).

- tools: `import_locked.py` reads saved locked sets into locked.json; `make_sets.py --mt5` no longer overwrites existing Locked files (use `--overwrite-locked`).

## v0.12
- Portfolio mode: `InpCfgMode = CFG_PER_PRESET` gives P1, P2, P4, P5 their own locked config (side, Right/Left, SL/TP/BE/Salvage multipliers); CFG_GLOBAL is unchanged (the Pass 1-4 optimization workflow).
- Portfolio heat cap (`InpHeatCapPct`, open risk % of equity). Tested on gold: fails the acceptance rule, stays OFF (0).
- Gold locked portfolio at 0.10 lot / 10k, work window 2020.01.01-2026.08.11: net +40,723, PF 2.10, 1,336 trades, equity DD 10.9%, block-bootstrap MC p95 DD 21.9% (p99 29.5%).
- Gold holdout 2010-2019.12.31: net +18,795, PF 1.45, 2,107 trades, equity DD 6.74%.
- Gold vault 2026.08.12-2026.11.27: net +2,660, PF 2.07, 46 trades, equity DD 19.98% (balance DD 11.94%).

## Test protocol (every market)
- Holdout: 2010/2011 -> 2019.12.31, opened once after the final lock.
- Work: 2020.01.01 -> 2026.08.11 (in-sample to 2024.05.27, forward 1/3 after).
- Vault: 2026.08.12 -> 2026.11.27, opened once.
- After a holdout or vault has been seen: no tuning on it.
- Vault contamination note (gold): the first gold vault run was mis-scaled and discarded; the gold vault has now been seen, so it is spent for gold. Each new market keeps its own untouched vault.
- Rerun rule: summarised from the project state file, which says only "after a holdout/vault is seen: no tuning". Replace this line with the exact wording if it was defined more strictly.

## v0.13 (file: `mql5/FBX9_FractalBreakout_v0.13.mq5`, v0.12 file kept beside it)
- Per-preset locked slots for ALL nine presets: `InpP<n>_Side/Right/Left/SL/TP/BE/Salv/Off/Exp/Sess/Trail/Hold`. Defaults for P1, P2, P4, P5 = the locked gold values; P3, P6-P9 ship unlocked (Right = Left = 0 -> preset skipped). A slot runs only if its `InpUseP#` switch is on and Right and Left are > 0.
- Offset, expiry, session start, trailing and max-hold are now per preset in CFG_PER_PRESET (in CFG_GLOBAL they take the global inputs, so behaviour is unchanged). `InpSessionEndHour` is still global.
- The v0.12 `InpC1..InpC5` inputs are removed. An old v0.12 portfolio .set loaded on v0.13 ignores them and falls back to the same gold values in the new slots.
- New `LOT_RISK_EXIT` (InpLotMode = 3): lots = (BALANCE x `InpRiskExitPct`%) / loss per lot at the exit distance min(SL, salvage trigger), same distance convention as the heat cap. Default 1.0%. Min-lot policy: below the broker minimum, skip when min-lot risk > `InpMinLotRiskMult` (1.5) x target, otherwise place the min lot. OFF by default; LOT_PER_BALANCE stays the live compounding method. Gaps and slippage beyond the exit distance are not modelled.
- New `InpExpectedSymbol`: the EA refuses to start if the chart symbol does not contain the text (blank = off).
- tools: `markets.json` (asset id, symbol guard, lot, cost buffer, contract, stress steps, portfolio list); `locked.json` is keyed market -> preset -> pass; `make_sets.py` and `import_locked.py` take `--market`; sets live in `sets\<market>\PASS_n`; new `make_portfolio.py --market <m>` writes `<market>_portfolio.set` (optional `--risk-exit`, `--sss`, `--live`); the analyzer takes `--market` for contract and cost-stress steps.
- Regression gates still to run in MT5 (not run here): gold portfolio on v0.13 must equal v0.12 exactly (P1 162 / P2 128 / P4 339 / P5 705-707 trades, net +40,722.87 at 0.10 lot); one preset from its slot must equal the same preset in CFG_GLOBAL; then a separate %-risk sanity run.

## US500 Pass 1 log (US500_QDM, 0.14 lot, in-sample 2020.01.01-2024.05.27, forward 2024.05.28-2026.08.11)
- P2: plateau found (BOTH, Right 2-5, Left 12-21, PF 1.39-1.55). Candidate R3 L18 failed the forward bar: forward PF 1.18 (< 1.2), 48 trades, net +11.31 (the largest trade, +21.00, exceeds the net). No US500 lock for P2; other cells not tried (would use forward data to pick).
- P3: 45-cell grid. Short-only looked best in-sample (Right 1, PF 1.43-1.64) but is negative in forward. Long-only and BOTH at Right 3 are strong (PF 1.35-1.7) but Right 3 was the grid edge and Right 2 is much weaker, so the Right range was extended to 3-7 (Left 5-11) before any lock.
