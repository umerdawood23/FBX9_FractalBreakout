# FBX9 roadmap (v0.11)

## Set-file flow (per preset)
1. Load `PASS_n\Ranges\passN_P#_range.set` -> optimize -> pick the plateau centre (not the top row).
2. Put the chosen values into `tools\locked.json` -> `python tools\make_sets.py --mt5 "<MT5 Tester profile folder>"`.
3. That writes `PASS_n\Locked\P#_passN_locked.set` (values fixed) and the next pass's range set with those values baked in.
4. Repeat for Pass 2 and Pass 3. `P#_pass3_locked.set` is the final per-preset set.

## Stages
| # | Work | Gate |
|---|---|---|
| A | Hygiene: dates To=2026.08.11 (vault), 1-minute OHLC screening, validate v0.11 fast path | Same plateau as real ticks |
| B | Pass 1 for presets 2, 5, 6 (re-check 1 and 4) | Neighbours positive in-sample and forward |
| C | Pass 2 (SL/TP/BE/salvage multipliers), then Pass 3 (offset/expiry/session) | Same |
| D | Real-tick verify each locked preset + CSV + analyzer, cost stress $30/$60 | PF >= 1.15 at $30 extra per lot |
| E | v0.2: per-preset config + portfolio heat cap, combined test, block-bootstrap Monte Carlo, size for p95 DD <= 25% | MC passes |
| F | A/B add-ons one at a time: trend filter, regime filter, news filter | Beats baseline after costs |
| G | Demo forward 4-8 weeks (Exness Raw demo), then cent, then live | Realized PF >= 1.1, slippage within buffer |
| H | Python ML (only if raw edge passes), blueprint v2 | - |
