# Changelog
## v0.10
- First build: 9 presets, BE / trail / salvage ladder, news/regime/health/ML hooks (all off by default).
- Baseline (all 9 presets, XAUUSD_QDM, 2020.01.01-2026.11.12, real ticks, fixed 0.10): net +59,076, PF 1.42, 4,948 trades, win 80.62%, equity DD 16.60%.

# Blueprint change log (for Blueprint v2, compiled at project end)
- Magic number FF = preset number 01-09 (amended from timeframe code).
- Stage 0 replication gate added before Stage 3.
- Last ~3 months held out as an untouched vault; costs stress ladder; block-bootstrap Monte Carlo (trades cluster).
- Portfolio heat cap, news CSV handling, regime filter, health throttle, prop-firm table.
