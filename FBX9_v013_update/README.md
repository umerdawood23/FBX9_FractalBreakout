# FBX9 Fractal Breakout (MQL5)

Nine-preset swing-high/low pending-stop breakout EA for XAUUSD (Exness MT5), built to the Universal Quant Strategy Factory Blueprint.

## Layout
| Folder | Contents |
|---|---|
| `mql5/` | EA source: `FBX9_FractalBreakout_v0.13.mq5` (current), `FBX9_FractalBreakout.mq5` (v0.12, kept). The `.cpp` mirror is v0.11 reference only - do NOT compile or run it |
| `sets/<market>/` | Generated MT5 sets: `PASS_n\Ranges`, `PASS_n\Locked`, and `<market>_portfolio.set` |
| `tools/` | `markets.json` (per-market asset id, symbol guard, lot, costs), `locked.json` (market -> preset -> pass), `make_sets.py`, `import_locked.py`, `make_portfolio.py`, `fbx9_common.py` |
| `python/` | `fbx9_analyze.py` (trade-CSV analysis, cost stress, Monte Carlo; `--market` sets contract and cost steps) |
| `data/` | Trade CSVs (git-ignored) |
| `reports/`, `results/` | Analyzer output / optimization screenshots (git-ignored) |
| `docs/` | `ROADMAP.md`, `CHANGELOG.md` |

## Commands (PowerShell, repo root; MT5 profile = the S03_FBX9_FractalBreakout Tester profile folder)
```powershell
python tools\make_sets.py --market US500 --mt5 "C:\Users\RBTG V2\AppData\Roaming\MetaQuotes\Terminal\FED78DF8B446D48AE2B18D6F2CB285A6\MQL5\Profiles\Tester\S03_FBX9_FractalBreakout"
python tools\import_locked.py --market US500 --mt5 "C:\Users\RBTG V2\AppData\Roaming\MetaQuotes\Terminal\FED78DF8B446D48AE2B18D6F2CB285A6\MQL5\Profiles\Tester\S03_FBX9_FractalBreakout"
python tools\make_portfolio.py --market XAUUSD
python python\fbx9_analyze.py data\<trade_csv>.csv --market US500 --out reports\<name>
git add . ; git commit -m "message" ; git push
```
Use the terminal for these. The VS Code Run button on `.py` / `.cpp` files runs Linux or g++ commands that do not work here.

Order after each pass: save your locked sets in MT5 -> `import_locked.py --market <m>` (reads them into `tools\locked.json`) -> `make_sets.py --market <m> --mt5` (writes the next pass's range sets; your saved Locked files are kept). When a market's presets are locked, list them under `"portfolio"` in `tools\markets.json` and run `make_portfolio.py --market <m>`.
