//+------------------------------------------------------------------+
//|                                        FBX9_FractalBreakout.mq5  |
//|  Nine-preset swing-fractal pending-stop breakout system          |
//|  Built to the Universal Quant Strategy Factory Blueprint         |
//|  (7-block MQL5 EA standard)                                      |
//|                                                                  |
//|  MODE 0 = faithful replica of the described source strategy.     |
//|  Every improvement (vol scaling, trend/regime filter, news,      |
//|  ML gate, health throttle, DD breakers) is a switch that         |
//|  defaults to OFF so it can be A/B tested against the baseline.   |
//|                                                                  |
//|  Magic number = SSS AA FF  (SSS strategy id, AA asset id,        |
//|  FF preset number 01..09 - amended from timeframe code because   |
//|  the preset already implies the fractal timeframe).              |
//|                                                                  |
//|  BLOCKS: (a) inputs  (b) IsNewBar engine  (c) CTrade execution   |
//|  + sizing  (d) multi-condition exits  (e) OnTester criterion     |
//|  (f) MQL_TESTER-guarded CSV logger  (g) ML meta-label gate       |
//+------------------------------------------------------------------+
#property copyright "Quant Marketing Agency - QuantForge"
#property version   "0.13"
#property description "FBX9: swing high/low pending-stop breakout, 9 presets, BE / trail / salvage ladder. v0.13: 9 per-preset locked slots (12 inputs each), %-risk exit-distance sizing, expected-symbol guard."

#include <Trade\Trade.mqh>

//+------------------------------------------------------------------+
//| BLOCK (a): enums and standardized input groups                   |
//+------------------------------------------------------------------+
enum ENUM_FREQ_MODE
{
   FREQ_MANUAL    = 0,   // Manual (use the per-preset switches)
   FREQ_VERY_LOW  = 1,   // Presets 1-3
   FREQ_LOW       = 2,   // Presets 1-5
   FREQ_MODERATE  = 3,   // Presets 1-7
   FREQ_HIGH      = 4,   // Presets 1-8
   FREQ_VERY_HIGH = 5    // Presets 1-9
};

enum ENUM_LOT_MODE
{
   LOT_FIXED       = 0,  // Fixed lots (use for ALL optimization)
   LOT_RISK_PCT    = 1,  // % equity risk to stop-loss distance
   LOT_PER_BALANCE = 2,  // Lots per balance step
   LOT_RISK_EXIT   = 3   // v0.13: % of BALANCE risked per loss, sized to the live exit distance min(SL, salvage)
};

enum ENUM_TF_OVERRIDE
{
   TFO_PRESET = 0,       // Use each preset's own fractal timeframe
   TFO_H1     = 1,
   TFO_H4     = 2,
   TFO_D1     = 3
};

enum ENUM_SIDE_MODE
{
   SIDE_BOTH       = 0,
   SIDE_LONG_ONLY  = 1,
   SIDE_SHORT_ONLY = 2
};

enum ENUM_TREND_FILTER
{
   TREND_OFF    = 0,
   TREND_EMA_D1 = 1      // longs only above D1 EMA, shorts only below
};

enum ENUM_REGIME_MODE
{
   REGIME_OFF        = 0,
   REGIME_VOL_PCTL   = 1, // ATR percentile band
   REGIME_EFFICIENCY = 2, // D1 Kaufman efficiency ratio floor
   REGIME_BOTH       = 3
};

enum ENUM_VOLSCALE
{
   VS_OFF       = 0,
   VS_ROLLING   = 1,     // scale = ATR now / rolling mean ATR
   VS_FIXED_REF = 2      // scale = ATR% now / fixed reference ATR%
};

enum ENUM_MGMT_MODE
{
   MGMT_PRESET_BAR  = 0, // manage on each preset's own management timeframe
   MGMT_EVERY_TICK  = 1
};

enum ENUM_NEWS_ACTION
{
   NEWS_OFF               = 0,
   NEWS_BLOCK_ONLY        = 1, // cancel pendings + block new ones in window
   NEWS_BLOCK_AND_PROTECT = 2  // as above + move profitable trades to BE-lock
};

enum ENUM_CFG_MODE
{
   CFG_GLOBAL     = 0,   // Global overrides (v0.11 behaviour - optimize ONE preset at a time)
   CFG_PER_PRESET = 1    // Portfolio: locked per-preset configs for P1, P2, P4, P5 (others disabled)
};

enum ENUM_ML_GATE
{
   ML_GATE_OFF            = 0,
   ML_GATE_LINEAR_WEIGHTS = 1
};

input group "=== 01 IDENTITY (Magic = SSS AA FF) ==="
input int    InpStrategyID          = 101;     // SSS: permanent strategy ID (your registry number)
input int    InpAssetID             = 1;       // AA: asset ID 01..10 (01 = XAUUSD)
input string InpTradeComment        = "FBX9";  // Order comment prefix
input int    InpSlippagePts         = 30;      // Max deviation for market operations (points)

input group "=== 02 PRESET SELECTION ==="
input ENUM_FREQ_MODE InpFreqMode    = FREQ_MANUAL; // Trading-frequency profile
input bool   InpUseP1               = true;    // Manual: run preset 1 (D1 3/25)
input bool   InpUseP2               = true;    // Manual: run preset 2 (D1 3/15)
input bool   InpUseP3               = true;    // Manual: run preset 3 (D1 2/7)
input bool   InpUseP4               = true;    // Manual: run preset 4 (H4 8/12)
input bool   InpUseP5               = true;    // Manual: run preset 5 (H1 19/30)
input bool   InpUseP6               = true;    // Manual: run preset 6 (H1 25/25)
input bool   InpUseP7               = true;    // Manual: run preset 7 (H1 23/25)
input bool   InpUseP8               = true;    // Manual: run preset 8 (H1 20/25)
input bool   InpUseP9               = true;    // Manual: run preset 9 (H1 5/5, highest frequency)

input group "=== 03 DIRECTION ==="
input ENUM_SIDE_MODE InpSideMode    = SIDE_BOTH; // Long / short / both (test all three)

input group "=== 04 PASS 1: CORE SIGNAL (overrides hit every enabled preset) ==="
input ENUM_TF_OVERRIDE InpTFOverride = TFO_PRESET; // Fractal timeframe override
input int    InpOvrRight            = 0;       // Fractal right bars override (0 = preset)
input int    InpOvrLeft             = 0;       // Fractal left bars override (0 = preset)
input bool   InpRequireUnbroken     = true;    // Swing must not have been exceeded since it formed
input ENUM_TREND_FILTER InpTrendFilter = TREND_OFF; // Optional D1 trend filter
input int    InpTrendEMAPeriod      = 200;     // D1 EMA period for trend filter / slope feature

input group "=== 05 PASS 2: EXIT LADDER MULTIPLIERS (1.0 = source preset) ==="
input double InpMulSL               = 1.0;     // Stop-loss multiplier
input double InpMulTP               = 1.0;     // Take-profit multiplier
input double InpMulBE               = 1.0;     // Break-even trigger + lock multiplier
input double InpMulSalvage          = 1.0;     // Salvage trigger + exit-distance multiplier
input double InpMulTrail            = 1.0;     // Trailing distance / min-profit / max multiplier
input int    InpMaxHoldHours        = 0;       // Vertical time barrier in hours (0 = off)

input group "=== 06 PASS 3: ENTRY MICROSTRUCTURE ==="
input double InpMulOffset           = 1.0;     // Entry offset multiplier
input double InpMulExpiry           = 1.0;     // Pending expiry multiplier
input int    InpSessionStartHour    = 0;       // New-order window start (server hour)
input int    InpSessionEndHour      = 24;      // New-order window end (server hour, 24 = midnight)
input int    InpMaxSpreadPoints     = 500;     // Block new pendings above this spread (0 = off)
input int    InpMaxPendOvr          = 0;       // Max pending orders override (0 = preset)
input int    InpMaxPosOvr           = 0;       // Max open positions override (0 = preset)
input ENUM_MGMT_MODE InpMgmtMode    = MGMT_PRESET_BAR; // Position management cadence
input double InpMaxEntryOvershootPct = 0.0;    // Close at once if fill slips beyond this % (0 = off)

input group "=== 07 VOLATILITY SCALING (scales every % distance) ==="
input ENUM_TIMEFRAMES InpFeatureTF  = PERIOD_H1; // Timeframe for ATR features / scaling / regime
input int    InpATRPeriod           = 14;      // ATR period
input ENUM_VOLSCALE InpVolScaleMode = VS_OFF;  // Volatility scaling mode
input int    InpVolRollBars         = 500;     // Rolling-mean window (bars)
input double InpVolRefAtrPct        = 0.15;    // Fixed reference ATR% (VS_FIXED_REF)
input double InpVolScaleMin         = 0.5;     // Scale floor
input double InpVolScaleMax         = 2.0;     // Scale cap

input group "=== 08 REGIME FILTER ==="
input ENUM_REGIME_MODE InpRegimeMode = REGIME_OFF; // Regime gate for NEW orders
input int    InpRegimeLookback      = 500;     // ATR percentile lookback (bars)
input double InpRegimeMinPctl       = 10.0;    // Block if ATR percentile below this
input double InpRegimeMaxPctl       = 95.0;    // Block if ATR percentile above this
input int    InpEffPeriod           = 20;      // D1 efficiency-ratio period
input double InpRegimeMinER         = 0.10;    // Block if efficiency ratio below this

input group "=== 09 PRESET HEALTH THROTTLE ==="
input bool   InpUseHealthThrottle   = false;   // Cut size when a preset's rolling PF degrades
input int    InpHealthTrades        = 30;      // Rolling window (closed trades, max 100)
input double InpHealthMinPF         = 1.0;     // Throttle when rolling PF below this
input double InpHealthRiskMult      = 0.5;     // Size multiplier while throttled (0.1 .. 1.0)

input group "=== 10 MONEY MANAGEMENT (Fixed lots first; risk modes only after forward test) ==="
input ENUM_LOT_MODE InpLotMode      = LOT_FIXED; // Sizing mode
input double InpFixedLot            = 0.10;    // Fixed lot (0.10 on XAUUSD per blueprint)
input bool   InpSeparateLots        = false;   // Fixed mode: use per-preset lots below
input double InpLot1                = 0.10;    // Preset 1 lot
input double InpLot2                = 0.10;    // Preset 2 lot
input double InpLot3                = 0.10;    // Preset 3 lot
input double InpLot4                = 0.10;    // Preset 4 lot
input double InpLot5                = 0.10;    // Preset 5 lot
input double InpLot6                = 0.10;    // Preset 6 lot
input double InpLot7                = 0.10;    // Preset 7 lot
input double InpLot8                = 0.10;    // Preset 8 lot
input double InpLot9                = 0.10;    // Preset 9 lot
input double InpRiskPct             = 0.5;     // % equity risk per trade (average preset)
input double InpLotsPerStep         = 0.01;    // LOT_PER_BALANCE: lots per balance step
input double InpBalanceStep         = 1000.0;  // LOT_PER_BALANCE: balance step
input bool   InpAllowMinLotFloor    = false;   // Risk modes: round tiny size UP to min lot
input double InpExtraCommissionPerLot = 0.0;   // Stress buffer per lot (sizing + OnTester)

input group "=== 11 PROTECTION & SCHEDULE ==="
input double InpDailyDDPct          = 0.0;     // Pause new orders for the day at this daily DD % (0 = off)
input double InpMaxDDPct            = 0.0;     // Pause at this DD % from equity peak (0 = off)
input bool   InpDDCloseAll          = false;   // On breaker: also close all positions
input int    InpFridayCutoffHour    = 0;       // Friday: cancel pendings from this hour (0 = off)
input bool   InpFridayCloseAll      = false;   // Friday cutoff also closes open positions
input bool   InpTradeMon            = true;
input bool   InpTradeTue            = true;
input bool   InpTradeWed            = true;
input bool   InpTradeThu            = true;
input bool   InpTradeFri            = true;

input group "=== 12 NEWS FILTER (CSV: datetime,impact,tag,title - server time, no commas in title) ==="
input ENUM_NEWS_ACTION InpNewsAction = NEWS_OFF; // News handling
input string InpNewsFile            = "FBX9_news.csv"; // File in the common Files folder
input int    InpNewsPreMin          = 30;      // Minutes before event
input int    InpNewsPostMin         = 15;      // Minutes after event
input int    InpNewsMinImpact       = 3;       // Minimum impact (1..3) to load
input double InpNewsProtectMinPct   = 0.05;    // Protect mode: BE-lock trades in profit by this %
input bool   InpAvoidNFPDay         = false;   // Skip whole day when an event tagged NFP exists
input bool   InpAvoidFOMCDay        = false;   // Skip whole day when an event tagged FOMC exists
input bool   InpAvoidHolidayDay     = false;   // Skip whole day when an event tagged HOLIDAY exists

input group "=== 13 ML META-LABELING GATE (Stage 4 - keep OFF until validated) ==="
input ENUM_ML_GATE InpMLGate        = ML_GATE_OFF; // Gate mode
input double InpMLThreshold         = 0.55;    // Minimum probability p* to accept a setup
input double InpMLIntercept         = 0.0;
input double InpMean1 = 0.0; input double InpMean2 = 0.0; input double InpMean3 = 0.0;
input double InpMean4 = 0.0; input double InpMean5 = 0.0; input double InpMean6 = 0.0;
input double InpStd1  = 1.0; input double InpStd2  = 1.0; input double InpStd3  = 1.0;
input double InpStd4  = 1.0; input double InpStd5  = 1.0; input double InpStd6  = 1.0;
input double InpWeight1 = 0.0; input double InpWeight2 = 0.0; input double InpWeight3 = 0.0;
input double InpWeight4 = 0.0; input double InpWeight5 = 0.0; input double InpWeight6 = 0.0;

input group "=== 14 TELEMETRY ==="
input bool   InpExportCSV           = false;   // Triple-barrier CSV (Strategy Tester single runs ONLY)
input bool   InpShowPanel           = true;    // On-chart panel (turn off for fast backtests)
input bool   InpFastTicks           = true;    // Skip ticks inside the same M1 bar (faster tests, same results)

input group "=== 15 PORTFOLIO MODE (InpCfgMode = CFG_PER_PRESET runs each preset from its own slot below) ==="
input ENUM_CFG_MODE InpCfgMode      = CFG_GLOBAL; // Config mode (CFG_GLOBAL = v0.11 behaviour, optimization workflow)
input double InpHeatCapPct          = 0.0;     // Portfolio heat cap: open risk % of equity (0 = off)
// Slot rules (CFG_PER_PRESET only): a preset runs only if its InpUseP# switch is on AND its slot has Right > 0 and Left > 0.
// Slot defaults: P1, P2, P4, P5 = locked XAUUSD values; P3, P6-P9 = unlocked (Right = Left = 0 -> preset is skipped).
// Right and Left MUST be > 0 for a slot to run (0 = slot unlocked, preset skipped). Session = new-order window start hour (end hour = InpSessionEndHour, global).
// P1 (D1 3/25) slot - locked XAUUSD
input ENUM_SIDE_MODE InpP1_Side  = SIDE_BOTH; // P1 side
input int    InpP1_Right = 3;  // P1 fractal right bars (must be > 0)
input int    InpP1_Left  = 29;  // P1 fractal left bars (must be > 0)
input double InpP1_SL    = 1.0;  // P1 stop-loss multiplier
input double InpP1_TP    = 1.4;  // P1 take-profit multiplier
input double InpP1_BE    = 1.0;  // P1 break-even multiplier
input double InpP1_Salv  = 1.0;  // P1 salvage multiplier
input double InpP1_Off   = 1.0;  // P1 entry offset multiplier
input double InpP1_Exp   = 1.0;  // P1 pending expiry multiplier
input int    InpP1_Sess  = 0;  // P1 new-order window start (server hour)
input double InpP1_Trail = 1.0;  // P1 trailing multiplier
input int    InpP1_Hold  = 0;  // P1 max hold hours (0 = off)
// P2 (D1 3/15) slot - locked XAUUSD
input ENUM_SIDE_MODE InpP2_Side  = SIDE_BOTH; // P2 side
input int    InpP2_Right = 2;  // P2 fractal right bars (must be > 0)
input int    InpP2_Left  = 15;  // P2 fractal left bars (must be > 0)
input double InpP2_SL    = 1.2;  // P2 stop-loss multiplier
input double InpP2_TP    = 1.0;  // P2 take-profit multiplier
input double InpP2_BE    = 1.4;  // P2 break-even multiplier
input double InpP2_Salv  = 1.0;  // P2 salvage multiplier
input double InpP2_Off   = 1.0;  // P2 entry offset multiplier
input double InpP2_Exp   = 1.0;  // P2 pending expiry multiplier
input int    InpP2_Sess  = 0;  // P2 new-order window start (server hour)
input double InpP2_Trail = 1.0;  // P2 trailing multiplier
input int    InpP2_Hold  = 0;  // P2 max hold hours (0 = off)
// P3 (D1 2/7) slot - unlocked
input ENUM_SIDE_MODE InpP3_Side  = SIDE_BOTH; // P3 side
input int    InpP3_Right = 0;  // P3 fractal right bars (must be > 0)
input int    InpP3_Left  = 0;  // P3 fractal left bars (must be > 0)
input double InpP3_SL    = 1.0;  // P3 stop-loss multiplier
input double InpP3_TP    = 1.0;  // P3 take-profit multiplier
input double InpP3_BE    = 1.0;  // P3 break-even multiplier
input double InpP3_Salv  = 1.0;  // P3 salvage multiplier
input double InpP3_Off   = 1.0;  // P3 entry offset multiplier
input double InpP3_Exp   = 1.0;  // P3 pending expiry multiplier
input int    InpP3_Sess  = 0;  // P3 new-order window start (server hour)
input double InpP3_Trail = 1.0;  // P3 trailing multiplier
input int    InpP3_Hold  = 0;  // P3 max hold hours (0 = off)
// P4 (H4 8/12) slot - locked XAUUSD
input ENUM_SIDE_MODE InpP4_Side  = SIDE_BOTH; // P4 side
input int    InpP4_Right = 8;  // P4 fractal right bars (must be > 0)
input int    InpP4_Left  = 15;  // P4 fractal left bars (must be > 0)
input double InpP4_SL    = 1.0;  // P4 stop-loss multiplier
input double InpP4_TP    = 1.4;  // P4 take-profit multiplier
input double InpP4_BE    = 1.4;  // P4 break-even multiplier
input double InpP4_Salv  = 1.0;  // P4 salvage multiplier
input double InpP4_Off   = 1.0;  // P4 entry offset multiplier
input double InpP4_Exp   = 1.0;  // P4 pending expiry multiplier
input int    InpP4_Sess  = 0;  // P4 new-order window start (server hour)
input double InpP4_Trail = 1.0;  // P4 trailing multiplier
input int    InpP4_Hold  = 0;  // P4 max hold hours (0 = off)
// P5 (H1 19/30) slot - locked XAUUSD
input ENUM_SIDE_MODE InpP5_Side  = SIDE_BOTH; // P5 side
input int    InpP5_Right = 19;  // P5 fractal right bars (must be > 0)
input int    InpP5_Left  = 26;  // P5 fractal left bars (must be > 0)
input double InpP5_SL    = 1.0;  // P5 stop-loss multiplier
input double InpP5_TP    = 1.0;  // P5 take-profit multiplier
input double InpP5_BE    = 0.6;  // P5 break-even multiplier
input double InpP5_Salv  = 1.0;  // P5 salvage multiplier
input double InpP5_Off   = 1.0;  // P5 entry offset multiplier
input double InpP5_Exp   = 1.0;  // P5 pending expiry multiplier
input int    InpP5_Sess  = 0;  // P5 new-order window start (server hour)
input double InpP5_Trail = 1.0;  // P5 trailing multiplier
input int    InpP5_Hold  = 0;  // P5 max hold hours (0 = off)
// P6 (H1 25/25) slot - unlocked
input ENUM_SIDE_MODE InpP6_Side  = SIDE_BOTH; // P6 side
input int    InpP6_Right = 0;  // P6 fractal right bars (must be > 0)
input int    InpP6_Left  = 0;  // P6 fractal left bars (must be > 0)
input double InpP6_SL    = 1.0;  // P6 stop-loss multiplier
input double InpP6_TP    = 1.0;  // P6 take-profit multiplier
input double InpP6_BE    = 1.0;  // P6 break-even multiplier
input double InpP6_Salv  = 1.0;  // P6 salvage multiplier
input double InpP6_Off   = 1.0;  // P6 entry offset multiplier
input double InpP6_Exp   = 1.0;  // P6 pending expiry multiplier
input int    InpP6_Sess  = 0;  // P6 new-order window start (server hour)
input double InpP6_Trail = 1.0;  // P6 trailing multiplier
input int    InpP6_Hold  = 0;  // P6 max hold hours (0 = off)
// P7 (H1 23/25) slot - unlocked
input ENUM_SIDE_MODE InpP7_Side  = SIDE_BOTH; // P7 side
input int    InpP7_Right = 0;  // P7 fractal right bars (must be > 0)
input int    InpP7_Left  = 0;  // P7 fractal left bars (must be > 0)
input double InpP7_SL    = 1.0;  // P7 stop-loss multiplier
input double InpP7_TP    = 1.0;  // P7 take-profit multiplier
input double InpP7_BE    = 1.0;  // P7 break-even multiplier
input double InpP7_Salv  = 1.0;  // P7 salvage multiplier
input double InpP7_Off   = 1.0;  // P7 entry offset multiplier
input double InpP7_Exp   = 1.0;  // P7 pending expiry multiplier
input int    InpP7_Sess  = 0;  // P7 new-order window start (server hour)
input double InpP7_Trail = 1.0;  // P7 trailing multiplier
input int    InpP7_Hold  = 0;  // P7 max hold hours (0 = off)
// P8 (H1 20/25) slot - unlocked
input ENUM_SIDE_MODE InpP8_Side  = SIDE_BOTH; // P8 side
input int    InpP8_Right = 0;  // P8 fractal right bars (must be > 0)
input int    InpP8_Left  = 0;  // P8 fractal left bars (must be > 0)
input double InpP8_SL    = 1.0;  // P8 stop-loss multiplier
input double InpP8_TP    = 1.0;  // P8 take-profit multiplier
input double InpP8_BE    = 1.0;  // P8 break-even multiplier
input double InpP8_Salv  = 1.0;  // P8 salvage multiplier
input double InpP8_Off   = 1.0;  // P8 entry offset multiplier
input double InpP8_Exp   = 1.0;  // P8 pending expiry multiplier
input int    InpP8_Sess  = 0;  // P8 new-order window start (server hour)
input double InpP8_Trail = 1.0;  // P8 trailing multiplier
input int    InpP8_Hold  = 0;  // P8 max hold hours (0 = off)
// P9 (H1 5/5) slot - unlocked
input ENUM_SIDE_MODE InpP9_Side  = SIDE_BOTH; // P9 side
input int    InpP9_Right = 0;  // P9 fractal right bars (must be > 0)
input int    InpP9_Left  = 0;  // P9 fractal left bars (must be > 0)
input double InpP9_SL    = 1.0;  // P9 stop-loss multiplier
input double InpP9_TP    = 1.0;  // P9 take-profit multiplier
input double InpP9_BE    = 1.0;  // P9 break-even multiplier
input double InpP9_Salv  = 1.0;  // P9 salvage multiplier
input double InpP9_Off   = 1.0;  // P9 entry offset multiplier
input double InpP9_Exp   = 1.0;  // P9 pending expiry multiplier
input int    InpP9_Sess  = 0;  // P9 new-order window start (server hour)
input double InpP9_Trail = 1.0;  // P9 trailing multiplier
input int    InpP9_Hold  = 0;  // P9 max hold hours (0 = off)

input group "=== 16 v0.13: %-RISK SIZING + SYMBOL GUARD ==="
input double InpRiskExitPct         = 1.0;     // LOT_RISK_EXIT: % of BALANCE risked per loss (exit distance = min(SL, salvage trigger))
input double InpMinLotRiskMult     = 1.5;     // LOT_RISK_EXIT: below broker min lot, skip the order if min-lot risk > this x target, else place min lot
input string InpExpectedSymbol      = "";      // EA refuses to start if the chart symbol does not contain this text (blank = off)

//+------------------------------------------------------------------+
//| Types and globals                                                |
//+------------------------------------------------------------------+
struct SPreset
{
   ENUM_TIMEFRAMES fracTF;
   ENUM_TIMEFRAMES rescanTF;
   ENUM_TIMEFRAMES mgmtTF;
   int    right;
   int    left;
   int    maxSearch;
   int    maxPending;
   int    maxPos;
   double expiryHrs;
   double clearPct;
   double dedupPts;
   double buyOff;
   double sellOff;
   double slPct;
   double tpPct;
   double trailDist;
   double trailMinProfit;
   double trailMax;
   double salvTrig;
   double salvExit;
   double beTrig;
   double beLock;
   double weight;
};

struct SSwing
{
   double level;
   double prom;
};

struct SCand
{
   double price;
   double level;
   double prom;
};

struct STradeRec
{
   ulong    ticket;
   int      idx;
   bool     isBuy;
   double   planned;
   double   openPrice;
   double   vscale;
   double   f[6];
   double   mfe;
   double   mae;
   bool     checked;
   bool     salvOn;
   bool     done;
   datetime seen;
};

struct SNews
{
   datetime t;
   int      impact;
   string   tag;
};

// v0.12: per-preset configuration (filled once in OnInit by BuildCfg)
struct SCfg
{
   bool           dedicated;   // slot is locked (Right>0 and Left>0): only these run in CFG_PER_PRESET
   ENUM_SIDE_MODE side;
   int            right;       // 0 = preset default
   int            left;        // 0 = preset default
   double         mSL;
   double         mTP;
   double         mBE;
   double         mSalv;
   double         mOff;        // v0.13: entry offset multiplier
   double         mExp;        // v0.13: pending expiry multiplier
   int            sess;        // v0.13: new-order window start hour
   double         mTrail;      // v0.13: trailing multiplier
   int            hold;        // v0.13: max hold hours (0 = off)
};

CTrade    g_trade;
int       g_hATR        = INVALID_HANDLE;
int       g_hEMA        = INVALID_HANDLE;
bool      g_ready       = false;
bool      g_enabled[9];
SPreset   g_pre[9];
datetime  g_lastRescan[9];
datetime  g_lastMgmt[9];

// cached features (refreshed once per InpFeatureTF bar)
datetime  g_lastFeatBar = 0;
bool      g_cacheOK     = false;
double    g_atrNow      = 0.0;
double    g_volScale    = 1.0;
double    g_atrPctl     = 50.0;
double    g_ER          = 0.5;
double    g_dClose      = 0.0;
double    g_dEMA        = 0.0;
double    g_emaSlope    = 0.0;

// gates
bool      g_canPlace    = true;
int       g_hourNow     = 0;     // v0.13: server hour, used by the per-preset session window
bool      g_mustFlat    = false;
bool      g_inNews      = false;
bool      g_newsDayBlk  = false;
bool      g_ddPaused    = false;
bool      g_forceRescan = false;
bool      g_forceRescanP[9];     // v0.12: per-preset forced rescan (only the preset whose deal closed)
SCfg      g_cfg[9];
double    g_heatPct     = 0.0;   // v0.12: open risk % of equity
bool      g_heatBlock   = false;
int       g_heatBlocks  = 0;
int       g_dayId       = -1;
double    g_dayStartEq  = 0.0;
double    g_peakEq      = 0.0;

// news
SNews     g_news[];
int       g_newsN       = 0;
int       g_newsIdx     = 0;

// ML arrays
double    g_mlMean[6];
double    g_mlStd[6];
double    g_mlW[6];

// per-preset stats and rolling health ring
int       g_trades[9];
double    g_net[9];
double    g_ring[9][100];
int       g_ringCnt[9];
int       g_ringPos[9];

// trade records
STradeRec g_rec[];
int       g_recN        = 0;

string    g_csvName     = "";

//+------------------------------------------------------------------+
//| Small helpers                                                    |
//+------------------------------------------------------------------+
ulong MagicOf(const int idx)
{
   return (ulong)InpStrategyID * 10000 + (ulong)InpAssetID * 100 + (ulong)(idx + 1);
}

int PresetFromMagic(const ulong magic)
{
   ulong prefix = (ulong)InpStrategyID * 100 + (ulong)InpAssetID;
   if(magic / 100 != prefix)
      return -1;
   int ff = (int)(magic % 100);
   if(ff < 1 || ff > 9)
      return -1;
   return ff - 1;
}

double NormalizePrice(const double price)
{
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0.0)
      ts = _Point;
   return NormalizeDouble(MathRound(price / ts) * ts, _Digits);
}

double MinStopDist()
{
   long st = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long fr = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   long m  = (st > fr) ? st : fr;
   return (double)m * _Point;
}

// BLOCK (b): non-repainting new-bar engine (keyed by caller-owned timestamp)
bool IsNewBar(const ENUM_TIMEFRAMES tf, datetime &lastBar)
{
   datetime t = iTime(_Symbol, tf, 0);
   if(t == 0)
      return false;
   if(t != lastBar)
   {
      lastBar = t;
      return true;
   }
   return false;
}

double SepLot(const int idx)
{
   switch(idx)
   {
      case 0: return InpLot1;
      case 1: return InpLot2;
      case 2: return InpLot3;
      case 3: return InpLot4;
      case 4: return InpLot5;
      case 5: return InpLot6;
      case 6: return InpLot7;
      case 7: return InpLot8;
      default: return InpLot9;
   }
}

void SetCfg(const int i, const bool ded, const ENUM_SIDE_MODE sd, const int r, const int l,
            const double sl, const double tp, const double be, const double sv,
            const double off, const double ex, const int sess, const double trail, const int hold)
{
   g_cfg[i].dedicated = ded;
   g_cfg[i].side      = sd;
   g_cfg[i].right     = r;
   g_cfg[i].left      = l;
   g_cfg[i].mSL       = sl;
   g_cfg[i].mTP       = tp;
   g_cfg[i].mBE       = be;
   g_cfg[i].mSalv     = sv;
   g_cfg[i].mOff      = off;
   g_cfg[i].mExp      = ex;
   g_cfg[i].sess      = sess;
   g_cfg[i].mTrail    = trail;
   g_cfg[i].hold      = hold;
}

// Slot helper: a slot is locked (dedicated) only when Right > 0 and Left > 0.
void SetSlot(const int i, const ENUM_SIDE_MODE sd, const int r, const int l,
             const double sl, const double tp, const double be, const double sv,
             const double off, const double ex, const int sess, const double trail, const int hold)
{
   SetCfg(i, (r > 0 && l > 0), sd, r, l, sl, tp, be, sv, off, ex, sess, trail, hold);
}

// CFG_GLOBAL reproduces v0.11/v0.12 exactly (the global inputs hit every enabled preset).
// CFG_PER_PRESET: each preset reads its own InpP#_* slot; only locked slots (Right>0, Left>0) can run.
void BuildCfg()
{
   for(int i = 0; i < 9; i++)
      SetCfg(i, true, InpSideMode, InpOvrRight, InpOvrLeft, InpMulSL, InpMulTP, InpMulBE, InpMulSalvage,
             InpMulOffset, InpMulExpiry, InpSessionStartHour, InpMulTrail, InpMaxHoldHours);
   if(InpCfgMode != CFG_PER_PRESET)
      return;
   SetSlot(0, InpP1_Side, InpP1_Right, InpP1_Left, InpP1_SL, InpP1_TP, InpP1_BE, InpP1_Salv, InpP1_Off, InpP1_Exp, InpP1_Sess, InpP1_Trail, InpP1_Hold);
   SetSlot(1, InpP2_Side, InpP2_Right, InpP2_Left, InpP2_SL, InpP2_TP, InpP2_BE, InpP2_Salv, InpP2_Off, InpP2_Exp, InpP2_Sess, InpP2_Trail, InpP2_Hold);
   SetSlot(2, InpP3_Side, InpP3_Right, InpP3_Left, InpP3_SL, InpP3_TP, InpP3_BE, InpP3_Salv, InpP3_Off, InpP3_Exp, InpP3_Sess, InpP3_Trail, InpP3_Hold);
   SetSlot(3, InpP4_Side, InpP4_Right, InpP4_Left, InpP4_SL, InpP4_TP, InpP4_BE, InpP4_Salv, InpP4_Off, InpP4_Exp, InpP4_Sess, InpP4_Trail, InpP4_Hold);
   SetSlot(4, InpP5_Side, InpP5_Right, InpP5_Left, InpP5_SL, InpP5_TP, InpP5_BE, InpP5_Salv, InpP5_Off, InpP5_Exp, InpP5_Sess, InpP5_Trail, InpP5_Hold);
   SetSlot(5, InpP6_Side, InpP6_Right, InpP6_Left, InpP6_SL, InpP6_TP, InpP6_BE, InpP6_Salv, InpP6_Off, InpP6_Exp, InpP6_Sess, InpP6_Trail, InpP6_Hold);
   SetSlot(6, InpP7_Side, InpP7_Right, InpP7_Left, InpP7_SL, InpP7_TP, InpP7_BE, InpP7_Salv, InpP7_Off, InpP7_Exp, InpP7_Sess, InpP7_Trail, InpP7_Hold);
   SetSlot(7, InpP8_Side, InpP8_Right, InpP8_Left, InpP8_SL, InpP8_TP, InpP8_BE, InpP8_Salv, InpP8_Off, InpP8_Exp, InpP8_Sess, InpP8_Trail, InpP8_Hold);
   SetSlot(8, InpP9_Side, InpP9_Right, InpP9_Left, InpP9_SL, InpP9_TP, InpP9_BE, InpP9_Salv, InpP9_Off, InpP9_Exp, InpP9_Sess, InpP9_Trail, InpP9_Hold);
}

bool WeekdayAllowed(const int dow)
{
   switch(dow)
   {
      case 1: return InpTradeMon;
      case 2: return InpTradeTue;
      case 3: return InpTradeWed;
      case 4: return InpTradeThu;
      case 5: return InpTradeFri;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Preset table                                                     |
//| Preset 1-9 columns FRACTAL TF, RIGHT/LEFT, BUY OFFSET, SL, TP,   |
//| BE TRIGGER, SALVAGE TRIGGER come from the source table.          |
//| Preset 9 trail/salvage-exit/BE-lock come from the source screen. |
//| Everything else for presets 1-8 is ASSUMED (derived from the     |
//| preset-9 ratios) and is to be found by optimization.             |
//+------------------------------------------------------------------+
void SetP(const int i, const ENUM_TIMEFRAMES ftf, const ENUM_TIMEFRAMES rtf, const ENUM_TIMEFRAMES mtf,
          const int right, const int left, const int maxSearch, const int maxPend, const int maxPos,
          const double expiryH, const double buyOff, const double sl, const double tp,
          const double be, const double salv, const double weight)
{
   g_pre[i].fracTF         = ftf;
   g_pre[i].rescanTF       = rtf;
   g_pre[i].mgmtTF         = mtf;
   g_pre[i].right          = right;
   g_pre[i].left           = left;
   g_pre[i].maxSearch      = maxSearch;
   g_pre[i].maxPending     = maxPend;
   g_pre[i].maxPos         = maxPos;
   g_pre[i].expiryHrs      = expiryH;
   g_pre[i].clearPct       = 0.02;
   g_pre[i].dedupPts       = 5.0;
   g_pre[i].buyOff         = buyOff;
   g_pre[i].sellOff        = buyOff;           // mirrored (assumed)
   g_pre[i].slPct          = sl;
   g_pre[i].tpPct          = tp;
   g_pre[i].beTrig         = be;
   g_pre[i].beLock         = 0.25 * be;        // preset-9 ratio
   g_pre[i].trailDist      = 2.0 * be;         // preset-9 ratio
   g_pre[i].trailMinProfit = 2.0 * be;         // preset-9 ratio
   g_pre[i].trailMax       = 10.0 * be;        // preset-9 ratio
   g_pre[i].salvTrig       = salv;
   g_pre[i].salvExit       = 0.15 * salv;      // preset-9 ratio
   g_pre[i].weight         = weight;
}

void LoadPresets()
{
   //    idx  fracTF       rescanTF      mgmtTF       R   L  srch pend pos expH   buyOff    SL    TP    BE    salv  weight
   SetP(0, PERIOD_D1, PERIOD_M15, PERIOD_M1,  3, 25, 100, 5, 5, 35.0, -0.140, 3.00, 0.75, 0.45, 0.80, 0.600);
   SetP(1, PERIOD_D1, PERIOD_M15, PERIOD_M1,  3, 15, 100, 1, 1, 15.0, -0.085, 0.50, 2.00, 0.25, 0.80, 0.330);
   SetP(2, PERIOD_D1, PERIOD_H1,  PERIOD_M1,  2,  7,  20, 1, 1, 15.0, -0.065, 0.30, 1.65, 0.20, 0.50, 0.330);
   SetP(3, PERIOD_H4, PERIOD_M15, PERIOD_M5,  8, 12, 100, 1, 1, 15.0, -0.025, 0.44, 3.10, 0.33, 0.90, 0.250);
   SetP(4, PERIOD_H1, PERIOD_M15, PERIOD_M1, 19, 30, 200, 1, 1, 15.0, -0.045, 2.00, 0.35, 0.10, 0.70, 0.200);
   SetP(5, PERIOD_H1, PERIOD_M5,  PERIOD_M1, 25, 25, 200, 1, 1, 15.0, -0.060, 4.20, 0.33, 0.15, 0.80, 0.200);
   SetP(6, PERIOD_H1, PERIOD_M5,  PERIOD_M5, 23, 25, 200, 1, 1, 15.0, -0.055, 0.87, 0.56, 0.13, 1.10, 0.200);
   SetP(7, PERIOD_H1, PERIOD_M15, PERIOD_M1, 20, 25, 200, 1, 1, 15.0, -0.060, 0.68, 0.43, 0.10, 0.70, 0.200);
   SetP(8, PERIOD_H1, PERIOD_M15, PERIOD_M1,  5,  5, 200, 1, 1, 15.0, -0.080, 2.00, 0.70, 0.10, 1.00, 0.055);

   // preset 9: exact values from the source parameter screen
   g_pre[8].clearPct       = 0.02;
   g_pre[8].dedupPts       = 5.0;
   g_pre[8].sellOff        = -0.08;
   g_pre[8].trailDist      = 0.2;
   g_pre[8].trailMinProfit = 0.2;
   g_pre[8].trailMax       = 1.0;
   g_pre[8].salvExit       = 0.15;
   g_pre[8].beLock         = 0.025;
}

// Effective preset = source values x optimization overrides x multipliers x volatility scale
SPreset Effective(const int idx, const double vs)
{
   SPreset p = g_pre[idx];

   if(InpTFOverride == TFO_H1)      p.fracTF = PERIOD_H1;
   else if(InpTFOverride == TFO_H4) p.fracTF = PERIOD_H4;
   else if(InpTFOverride == TFO_D1) p.fracTF = PERIOD_D1;

   if(g_cfg[idx].right > 0) p.right   = g_cfg[idx].right;
   if(g_cfg[idx].left > 0)  p.left    = g_cfg[idx].left;
   if(InpMaxPendOvr > 0) p.maxPending = InpMaxPendOvr;
   if(InpMaxPosOvr > 0)  p.maxPos     = InpMaxPosOvr;

   p.buyOff         *= g_cfg[idx].mOff;
   p.sellOff        *= g_cfg[idx].mOff;
   p.slPct          *= g_cfg[idx].mSL;
   p.tpPct          *= g_cfg[idx].mTP;
   p.beTrig         *= g_cfg[idx].mBE;
   p.beLock         *= g_cfg[idx].mBE;
   p.salvTrig       *= g_cfg[idx].mSalv;
   p.salvExit       *= g_cfg[idx].mSalv;
   p.trailDist      *= g_cfg[idx].mTrail;
   p.trailMinProfit *= g_cfg[idx].mTrail;
   p.trailMax       *= g_cfg[idx].mTrail;
   p.expiryHrs      *= g_cfg[idx].mExp;

   p.buyOff         *= vs;
   p.sellOff        *= vs;
   p.slPct          *= vs;
   p.tpPct          *= vs;
   p.beTrig         *= vs;
   p.beLock         *= vs;
   p.salvTrig       *= vs;
   p.salvExit       *= vs;
   p.trailDist      *= vs;
   p.trailMinProfit *= vs;
   p.trailMax       *= vs;

   if(p.beLock >= p.beTrig)
      p.beLock = 0.5 * p.beTrig;      // lock must sit inside the trigger
   if(p.right < 1) p.right = 1;
   if(p.left  < 1) p.left  = 1;
   return p;
}

//+------------------------------------------------------------------+
//| Feature cache: ATR scale, ATR percentile, efficiency ratio, EMA  |
//+------------------------------------------------------------------+
void UpdateCaches()
{
   datetime t = iTime(_Symbol, InpFeatureTF, 0);
   if(t == 0)
      return;
   if(t == g_lastFeatBar && g_cacheOK)
      return;

   int need = MathMax(InpVolRollBars, InpRegimeLookback) + 2;
   if(need < 52)
      need = 52;
   double a[];
   ArraySetAsSeries(a, true);
   int got = CopyBuffer(g_hATR, 0, 1, need, a);
   if(got < 20)
   {
      g_cacheOK = false;
      return;
   }

   g_atrNow = a[0];

   // rolling mean ATR and percentile rank of current ATR
   int nm = MathMin(InpVolRollBars, got);
   double sum = 0.0;
   for(int k = 0; k < nm; k++)
      sum += a[k];
   double meanAtr = (nm > 0) ? sum / nm : g_atrNow;

   int np = MathMin(InpRegimeLookback, got);
   int below = 0;
   for(int k = 0; k < np; k++)
      if(a[k] <= g_atrNow)
         below++;
   g_atrPctl = (np > 0) ? 100.0 * below / np : 50.0;

   double vs = 1.0;
   double c1 = iClose(_Symbol, InpFeatureTF, 1);
   if(InpVolScaleMode == VS_ROLLING && meanAtr > 0.0)
      vs = g_atrNow / meanAtr;
   else if(InpVolScaleMode == VS_FIXED_REF && c1 > 0.0 && InpVolRefAtrPct > 0.0)
      vs = (g_atrNow / c1 * 100.0) / InpVolRefAtrPct;
   if(vs < InpVolScaleMin) vs = InpVolScaleMin;
   if(vs > InpVolScaleMax) vs = InpVolScaleMax;
   g_volScale = vs;

   // D1 efficiency ratio (Kaufman)
   double c[];
   ArraySetAsSeries(c, true);
   int n = InpEffPeriod;
   if(n >= 2 && CopyClose(_Symbol, PERIOD_D1, 1, n + 1, c) == n + 1)
   {
      double change = MathAbs(c[0] - c[n]);
      double path = 0.0;
      for(int k = 0; k < n; k++)
         path += MathAbs(c[k] - c[k + 1]);
      g_ER = (path > 0.0) ? change / path : 0.0;
   }

   // D1 EMA trend and slope
   if(g_hEMA != INVALID_HANDLE)
   {
      double e[];
      ArraySetAsSeries(e, true);
      if(CopyBuffer(g_hEMA, 0, 1, 6, e) == 6 && e[5] != 0.0)
      {
         g_dEMA     = e[0];
         g_emaSlope = (e[0] - e[5]) / e[5] * 100.0;
         g_dClose   = iClose(_Symbol, PERIOD_D1, 1);
      }
   }

   g_lastFeatBar = t;
   g_cacheOK     = true;
}

bool RegimeAllows()
{
   if(InpRegimeMode == REGIME_OFF)
      return true;
   if(InpRegimeMode == REGIME_VOL_PCTL || InpRegimeMode == REGIME_BOTH)
      if(g_atrPctl < InpRegimeMinPctl || g_atrPctl > InpRegimeMaxPctl)
         return false;
   if(InpRegimeMode == REGIME_EFFICIENCY || InpRegimeMode == REGIME_BOTH)
      if(g_ER < InpRegimeMinER)
         return false;
   return true;
}

bool FiltersAllow(const bool isBuy)
{
   if(!RegimeAllows())
      return false;
   if(InpTrendFilter == TREND_EMA_D1 && g_dEMA > 0.0)
   {
      if(isBuy && g_dClose <= g_dEMA)
         return false;
      if(!isBuy && g_dClose >= g_dEMA)
         return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| BLOCK (g): features and linear-weight ML gate                    |
//| f[0] ATR%  f[1] level distance in ATR  f[2] D1 EMA slope (signed |
//| to trade direction)  f[3] efficiency ratio  f[4] swing prominence|
//| in ATR  f[5] spread in ATR                                       |
//+------------------------------------------------------------------+
void ComputeFeatures(const bool isBuy, const SCand &c, double &f[])
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double price = isBuy ? ask : bid;
   double atr = g_atrNow;
   double spr = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) * _Point;

   f[0] = (price > 0.0) ? atr / price * 100.0 : 0.0;
   f[1] = (atr > 0.0) ? MathAbs(c.price - price) / atr : 0.0;
   f[2] = isBuy ? g_emaSlope : -g_emaSlope;
   f[3] = g_ER;
   f[4] = (atr > 0.0) ? c.prom / atr : 0.0;
   f[5] = (atr > 0.0) ? spr / atr : 0.0;
}

bool MLGatePass(const double &f[])
{
   if(InpMLGate == ML_GATE_OFF)
      return true;
   double z = InpMLIntercept;
   for(int k = 0; k < 6; k++)
   {
      double sd = g_mlStd[k];
      if(sd <= 0.0)
         sd = 1.0;
      z += g_mlW[k] * (f[k] - g_mlMean[k]) / sd;
   }
   double p = 1.0 / (1.0 + MathExp(-z));
   return (p >= InpMLThreshold);
}

//+------------------------------------------------------------------+
//| Trade records (planned price, features, MFE/MAE per ticket)      |
//+------------------------------------------------------------------+
int FindRec(const ulong ticket)
{
   for(int i = 0; i < g_recN; i++)
      if(g_rec[i].ticket == ticket)
         return i;
   return -1;
}

int AddRec(const ulong ticket, const int idx, const bool isBuy, const double planned, const double &f[])
{
   if(ArraySize(g_rec) < g_recN + 1)
      ArrayResize(g_rec, g_recN + 1, 64);
   int i = g_recN;
   g_rec[i].ticket    = ticket;
   g_rec[i].idx       = idx;
   g_rec[i].isBuy     = isBuy;
   g_rec[i].planned   = planned;
   g_rec[i].openPrice = 0.0;
   g_rec[i].vscale    = g_volScale;
   for(int k = 0; k < 6; k++)
      g_rec[i].f[k] = f[k];
   g_rec[i].mfe       = 0.0;
   g_rec[i].mae       = 0.0;
   g_rec[i].checked   = false;
   g_rec[i].salvOn    = false;
   g_rec[i].done      = false;
   g_rec[i].seen      = TimeCurrent();
   g_recN++;
   return i;
}

int GetRec(const ulong ticket, const int idx, const bool isBuy, const double openPrice)
{
   int i = FindRec(ticket);
   if(i >= 0)
   {
      g_rec[i].seen = TimeCurrent();
      return i;
   }
   double z[6] = {0, 0, 0, 0, 0, 0};
   i = AddRec(ticket, idx, isBuy, 0.0, z);
   g_rec[i].openPrice = openPrice;
   g_rec[i].vscale    = 1.0;
   g_rec[i].checked   = true;   // no planned price known (EA restarted): skip overshoot guard
   return i;
}

void PurgeRecs()
{
   datetime now = TimeCurrent();
   for(int i = g_recN - 1; i >= 0; i--)
   {
      bool remove = g_rec[i].done;
      if(!remove)
      {
         if(OrderSelect(g_rec[i].ticket) || PositionSelectByTicket(g_rec[i].ticket))
            g_rec[i].seen = now;
         else if(now - g_rec[i].seen > 300)
            remove = true;
      }
      if(remove)
      {
         g_rec[i] = g_rec[g_recN - 1];
         g_recN--;
      }
   }
}

//+------------------------------------------------------------------+
//| Counting and listing orders / positions                          |
//+------------------------------------------------------------------+
int CountPositions(const int idx)
{
   ulong mg = MagicOf(idx);
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) == mg)
         n++;
   }
   return n;
}

int ListPendings(const int idx, const bool isBuy, ulong &tk[], double &pr[])
{
   ArrayResize(tk, 0);
   ArrayResize(pr, 0);
   ulong mg = MagicOf(idx);
   ENUM_ORDER_TYPE want = isBuy ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != mg)
         continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != want)
         continue;
      ArrayResize(tk, n + 1);
      ArrayResize(pr, n + 1);
      tk[n] = t;
      pr[n] = OrderGetDouble(ORDER_PRICE_OPEN);
      n++;
   }
   return n;
}

void DeletePendings(const int idx)
{
   ulong mg = MagicOf(idx);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != mg)
         continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_SELL_STOP)
         g_trade.OrderDelete(t);
   }
}

void CancelAllPendings()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if(PresetFromMagic((ulong)OrderGetInteger(ORDER_MAGIC)) < 0)
         continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_SELL_STOP)
         g_trade.OrderDelete(t);
   }
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if(PresetFromMagic((ulong)PositionGetInteger(POSITION_MAGIC)) < 0)
         continue;
      g_trade.PositionClose(t);
   }
}

void SweepExpiry(const int idx, const double expiryHrs)
{
   if(expiryHrs <= 0.0)
      return;
   long secs = (long)(expiryHrs * 3600.0);
   datetime now = TimeCurrent();
   ulong mg = MagicOf(idx);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong t = OrderGetTicket(i);
      if(t == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != mg)
         continue;
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if((long)(now - setup) >= secs)
         g_trade.OrderDelete(t);
   }
}

//+------------------------------------------------------------------+
//| BLOCK (c): sizing                                                |
//+------------------------------------------------------------------+
double NormalizeVolume(const double lotsIn, const bool allowFloor)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0.0)
      step = 0.01;
   double lots = MathFloor(lotsIn / step + 1e-9) * step;
   if(lots < vmin)
   {
      if(allowFloor)
         lots = vmin;
      else
         return 0.0;
   }
   if(lots > vmax)
      lots = vmax;
   int digs = (int)MathMax(0.0, MathCeil(-MathLog10(step) - 1e-9));
   return NormalizeDouble(lots, digs);
}

double WeightShare(const int idx)
{
   double sum = 0.0;
   int n = 0;
   for(int i = 0; i < 9; i++)
      if(g_enabled[i])
      {
         sum += g_pre[i].weight;
         n++;
      }
   if(sum <= 0.0 || n == 0)
      return 1.0;
   return g_pre[idx].weight * n / sum;   // mean share = 1.0
}

double HealthMult(const int idx)
{
   if(!InpUseHealthThrottle)
      return 1.0;
   int need = MathMin(InpHealthTrades, 100);
   if(need < 5 || g_ringCnt[idx] < need)
      return 1.0;
   double gp = 0.0, gl = 0.0;
   for(int k = 0; k < need; k++)
   {
      int pos = (g_ringPos[idx] - 1 - k + 100) % 100;
      double v = g_ring[idx][pos];
      if(v > 0.0) gp += v;
      else        gl += -v;
   }
   double pf = (gl > 0.0) ? gp / gl : (gp > 0.0 ? 99.0 : 1.0);
   if(pf < InpHealthMinPF)
      return MathMax(0.1, MathMin(1.0, InpHealthRiskMult));
   return 1.0;
}

double CalcLots(const int idx, const double entryPrice, const SPreset &p)
{
   double lots = 0.0;
   bool floorOK = false;
   bool riskExit = false;
   double lossPerLotX = 0.0;     // LOT_RISK_EXIT: loss in account currency per 1.0 lot at the exit distance
   double riskUsdX = 0.0;        // LOT_RISK_EXIT: target risk per loss in account currency

   if(InpLotMode == LOT_FIXED)
   {
      lots = InpSeparateLots ? SepLot(idx) : InpFixedLot;
      floorOK = true;
   }
   else if(InpLotMode == LOT_RISK_PCT)
   {
      double slDist = entryPrice * p.slPct / 100.0;
      double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tv <= 0.0)
         tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      if(slDist <= 0.0 || ts <= 0.0 || tv <= 0.0)
         return 0.0;
      double lossPerLot = slDist / ts * tv + InpExtraCommissionPerLot;
      double risk = AccountInfoDouble(ACCOUNT_EQUITY) * InpRiskPct / 100.0 * WeightShare(idx);
      lots = risk / lossPerLot;
      floorOK = InpAllowMinLotFloor;
   }
   else if(InpLotMode == LOT_PER_BALANCE)
   {
      lots = AccountInfoDouble(ACCOUNT_BALANCE) / MathMax(InpBalanceStep, 1.0) * InpLotsPerStep * WeightShare(idx);
      floorOK = InpAllowMinLotFloor;
   }
   else
   {
      // v0.13 LOT_RISK_EXIT: the loss is capped by whichever exit comes first, the stop-loss or the salvage
      // trigger (same convention as PortfolioHeatPct). Basis = BALANCE. No preset weighting: every preset
      // risks the same % per loss. Gaps and slippage beyond the exit distance are not modelled.
      double distPct = MathMin(p.slPct, p.salvTrig);
      double dist = entryPrice * distPct / 100.0;
      double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tv <= 0.0)
         tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      if(dist <= 0.0 || ts <= 0.0 || tv <= 0.0)
         return 0.0;
      lossPerLotX = dist / ts * tv + InpExtraCommissionPerLot;
      riskUsdX = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskExitPct / 100.0;
      if(lossPerLotX <= 0.0 || riskUsdX <= 0.0)
         return 0.0;
      lots = riskUsdX / lossPerLotX;
      riskExit = true;
   }

   double hm = HealthMult(idx);
   lots *= hm;

   if(riskExit)
   {
      // min-lot policy: below the broker minimum, skip when the real risk at min lot is more than
      // InpMinLotRiskMult x the (health-scaled) target, otherwise place the minimum lot.
      double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
      if(lots < vmin)
      {
         if(vmin * lossPerLotX > InpMinLotRiskMult * riskUsdX * hm)
            return 0.0;
         return NormalizeVolume(vmin, true);
      }
      return NormalizeVolume(lots, false);
   }
   return NormalizeVolume(lots, floorOK);
}

bool PlaceStop(const int idx, const bool isBuy, const double price, const double sl, const double tp,
               const double lots, ulong &ticket)
{
   g_trade.SetExpertMagicNumber(MagicOf(idx));
   string cmt = InpTradeComment + "_P" + IntegerToString(idx + 1);
   bool ok;
   if(isBuy)
      ok = g_trade.BuyStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt);
   else
      ok = g_trade.SellStop(lots, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt);
   uint rc = g_trade.ResultRetcode();
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
   {
      ticket = g_trade.ResultOrder();
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Swing detection (confirmed fractals only; bar 0 never used as    |
//| the swing, right bars must be CLOSED: swing shift >= right + 1)  |
//+------------------------------------------------------------------+
int ScanSwings(const SPreset &p, const bool highs, SSwing &out[])
{
   ArrayResize(out, 0);
   int need = p.maxSearch + p.right + p.left + 3;

   double arr[], opp[];
   ArraySetAsSeries(arr, true);
   ArraySetAsSeries(opp, true);
   int g1 = highs ? CopyHigh(_Symbol, p.fracTF, 0, need, arr) : CopyLow(_Symbol, p.fracTF, 0, need, arr);
   int g2 = highs ? CopyLow(_Symbol, p.fracTF, 0, need, opp)  : CopyHigh(_Symbol, p.fracTF, 0, need, opp);
   int got = MathMin(g1, g2);
   if(got < p.right + p.left + 3)
      return 0;

   int last = MathMin(p.right + p.maxSearch, got - p.left - 1);
   double runExt = highs ? -DBL_MAX : DBL_MAX;   // extreme of bars 0 .. i-1
   int n = 0;

   for(int i = 1; i <= last; i++)
   {
      if(highs) runExt = MathMax(runExt, arr[i - 1]);
      else      runExt = MathMin(runExt, arr[i - 1]);
      if(i < p.right + 1)
         continue;

      double v = arr[i];
      bool ok = true;
      if(InpRequireUnbroken)
         ok = highs ? (v > runExt) : (v < runExt);
      else
      {
         for(int k = 1; k <= p.right && ok; k++)
            ok = highs ? (v > arr[i - k]) : (v < arr[i - k]);
      }
      if(!ok)
         continue;
      for(int k = 1; k <= p.left && ok; k++)
         ok = highs ? (v > arr[i + k]) : (v < arr[i + k]);
      if(!ok)
         continue;

      double ext = opp[i];
      for(int k = 0; k <= p.left; k++)
         ext = highs ? MathMin(ext, opp[i + k]) : MathMax(ext, opp[i + k]);

      ArrayResize(out, n + 1);
      out[n].level = v;
      out[n].prom  = MathAbs(v - ext);
      n++;
   }
   return n;
}

int BuildCandidates(const SPreset &p, const bool isBuy, SCand &cand[])
{
   ArrayResize(cand, 0);
   SSwing sw[];
   int ns = ScanSwings(p, isBuy, sw);
   if(ns <= 0)
      return 0;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double minDist = MinStopDist();
   double dedup = MathMax(p.dedupPts * _Point, SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE));
   int n = 0;

   for(int s = 0; s < ns; s++)
   {
      double price = isBuy ? sw[s].level * (1.0 + p.buyOff / 100.0)
                           : sw[s].level * (1.0 - p.sellOff / 100.0);
      price = NormalizePrice(price);
      if(isBuy)
      {
         if(price < ask * (1.0 + p.clearPct / 100.0) || price < ask + minDist)
            continue;
      }
      else
      {
         if(price > bid * (1.0 - p.clearPct / 100.0) || price > bid - minDist)
            continue;
      }
      bool dup = false;
      for(int j = 0; j < n; j++)
         if(MathAbs(cand[j].price - price) <= dedup)
         {
            dup = true;
            break;
         }
      if(dup)
         continue;
      ArrayResize(cand, n + 1);
      cand[n].price = price;
      cand[n].level = sw[s].level;
      cand[n].prom  = sw[s].prom;
      n++;
   }

   // nearest to market first: buys ascending, sells descending
   for(int a = 1; a < n; a++)
   {
      SCand key = cand[a];
      int b = a - 1;
      while(b >= 0 && (isBuy ? (cand[b].price > key.price) : (cand[b].price < key.price)))
      {
         cand[b + 1] = cand[b];
         b--;
      }
      cand[b + 1] = key;
   }
   return n;
}

//+------------------------------------------------------------------+
//| Rescan: keep the desired set of pending stops for one side       |
//+------------------------------------------------------------------+
void RescanSide(const int idx, const bool isBuy, const SPreset &p, const int limitIn)
{
   int limit = limitIn;
   if(limit > 0 && !FiltersAllow(isBuy))
      limit = 0;

   ulong tk[];
   double pr[];
   int ne = ListPendings(idx, isBuy, tk, pr);

   SCand cand[];
   int nc = 0;
   if(limit > 0)
      nc = BuildCandidates(p, isBuy, cand);
   if(nc > limit)
      nc = limit;

   bool matched[];
   ArrayResize(matched, nc);
   for(int j = 0; j < nc; j++)
      matched[j] = false;

   double tol = MathMax(p.dedupPts * _Point, SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE));
   for(int e = 0; e < ne; e++)
   {
      bool keep = false;
      for(int j = 0; j < nc; j++)
         if(!matched[j] && MathAbs(pr[e] - cand[j].price) <= tol)
         {
            matched[j] = true;
            keep = true;
            break;
         }
      if(!keep)
         g_trade.OrderDelete(tk[e]);
   }

   for(int j = 0; j < nc; j++)
   {
      if(matched[j])
         continue;
      double price = cand[j].price;
      double slD = price * p.slPct / 100.0;
      double tpD = price * p.tpPct / 100.0;
      double sl = NormalizePrice(isBuy ? price - slD : price + slD);
      double tp = NormalizePrice(isBuy ? price + tpD : price - tpD);

      double f[6];
      ComputeFeatures(isBuy, cand[j], f);
      if(!MLGatePass(f))
         continue;
      double lots = CalcLots(idx, price, p);
      if(lots <= 0.0)
         continue;

      ulong ticket = 0;
      if(PlaceStop(idx, isBuy, price, sl, tp, lots, ticket))
         AddRec(ticket, idx, isBuy, price, f);
   }
}

void RescanPreset(const int idx, const bool canPlace)
{
   SPreset p = Effective(idx, g_volScale);
   SweepExpiry(idx, p.expiryHrs);
   if(!canPlace)
      return;

   int open = CountPositions(idx);
   int cap = p.maxPos - open;
   if(cap <= 0)
   {
      DeletePendings(idx);
      return;
   }
   int lim = MathMin(p.maxPending, cap);
   RescanSide(idx, true,  p, (g_cfg[idx].side != SIDE_SHORT_ONLY) ? lim : 0);
   RescanSide(idx, false, p, (g_cfg[idx].side != SIDE_LONG_ONLY)  ? lim : 0);
}

//+------------------------------------------------------------------+
//| BLOCK (d): multi-condition exits and the protection ladder       |
//| Break-even lock -> trailing stop -> salvage TP trail, plus the   |
//| vertical time barrier, Friday cutoff and entry-overshoot guard.  |
//+------------------------------------------------------------------+
bool ImproveSL(const bool isBuy, const double current, const double targetIn, const double bid,
               const double ask, const double minDist, double &outSL)
{
   double target = NormalizePrice(targetIn);
   if(isBuy)
   {
      if(target > current && target <= bid - minDist)
      {
         outSL = target;
         return true;
      }
   }
   else
   {
      if((current <= 0.0 || target < current) && target >= ask + minDist)
      {
         outSL = target;
         return true;
      }
   }
   return false;
}

void ManageOne(const ulong ticket, const int idx)
{
   if(!PositionSelectByTicket(ticket))
      return;
   bool isBuy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   double open = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl   = PositionGetDouble(POSITION_SL);
   double tp   = PositionGetDouble(POSITION_TP);
   datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(open <= 0.0 || bid <= 0.0 || ask <= 0.0)
      return;

   int ri = GetRec(ticket, idx, isBuy, open);
   SPreset p = Effective(idx, g_rec[ri].vscale);

   double profitPct = isBuy ? (bid - open) / open * 100.0 : (open - ask) / open * 100.0;
   if(profitPct > g_rec[ri].mfe) g_rec[ri].mfe = profitPct;
   if(-profitPct > g_rec[ri].mae) g_rec[ri].mae = -profitPct;

   // entry overshoot guard (slippage on a pending fill)
   if(!g_rec[ri].checked)
   {
      g_rec[ri].checked   = true;
      g_rec[ri].openPrice = open;
      double pl = g_rec[ri].planned;
      if(InpMaxEntryOvershootPct > 0.0 && pl > 0.0)
      {
         double os = isBuy ? (open - pl) / pl * 100.0 : (pl - open) / pl * 100.0;
         if(os > InpMaxEntryOvershootPct)
         {
            g_trade.PositionClose(ticket);
            return;
         }
      }
   }

   // vertical time barrier
   if(g_cfg[idx].hold > 0 && (long)(TimeCurrent() - openTime) >= (long)g_cfg[idx].hold * 3600)
   {
      g_trade.PositionClose(ticket);
      return;
   }

   // Friday cutoff
   if(InpFridayCloseAll && InpFridayCutoffHour > 0)
   {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      if(dt.day_of_week == 5 && dt.hour >= InpFridayCutoffHour)
      {
         g_trade.PositionClose(ticket);
         return;
      }
   }

   double minDist = MinStopDist();
   double newSL = sl;
   double newTP = tp;
   bool   changed = false;
   double tmp = 0.0;

   bool beDone = isBuy ? (sl > 0.0 && sl >= open - 0.5 * _Point)
                       : (sl > 0.0 && sl <= open + 0.5 * _Point);

   double lockPrice = isBuy ? open * (1.0 + p.beLock / 100.0) : open * (1.0 - p.beLock / 100.0);

   // 1) break-even lock
   if(!beDone && profitPct >= p.beTrig)
   {
      if(ImproveSL(isBuy, newSL, lockPrice, bid, ask, minDist, tmp))
      {
         newSL = tmp;
         changed = true;
      }
   }
   // 1b) news protection: BE-lock trades already in profit
   else if(!beDone && InpNewsAction == NEWS_BLOCK_AND_PROTECT && g_inNews && profitPct >= InpNewsProtectMinPct)
   {
      if(ImproveSL(isBuy, newSL, lockPrice, bid, ask, minDist, tmp))
      {
         newSL = tmp;
         changed = true;
      }
   }

   // 2) trailing stop
   if(profitPct >= p.trailMinProfit)
   {
      double dist = MathMin(p.trailDist, p.trailMax);
      double target = isBuy ? bid * (1.0 - dist / 100.0) : ask * (1.0 + dist / 100.0);
      if(ImproveSL(isBuy, newSL, target, bid, ask, minDist, tmp))
      {
         newSL = tmp;
         changed = true;
      }
   }

   // 3) salvage: trail the TP toward price once adverse excursion reaches the trigger
   bool beNow = isBuy ? (newSL > 0.0 && newSL >= open - 0.5 * _Point)
                      : (newSL > 0.0 && newSL <= open + 0.5 * _Point);
   if(!beNow && (g_rec[ri].salvOn || -profitPct >= p.salvTrig))
   {
      g_rec[ri].salvOn = true;
      double t = NormalizePrice(isBuy ? bid * (1.0 + p.salvExit / 100.0) : ask * (1.0 - p.salvExit / 100.0));
      if(isBuy)
      {
         if((newTP <= 0.0 || t < newTP) && t >= bid + minDist)
         {
            newTP = t;
            changed = true;
         }
      }
      else
      {
         if((newTP <= 0.0 || t > newTP) && t <= ask - minDist)
         {
            newTP = t;
            changed = true;
         }
      }
   }

   if(changed)
      g_trade.PositionModify(ticket, NormalizePrice(newSL), NormalizePrice(newTP));
}

void ManageAll(const bool &due[])
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      int idx = PresetFromMagic((ulong)PositionGetInteger(POSITION_MAGIC));
      if(idx < 0)
         continue;
      if(InpMgmtMode == MGMT_PRESET_BAR && !due[idx])
         continue;
      ManageOne(t, idx);
   }
}

//+------------------------------------------------------------------+
//| News file, day state, drawdown breakers and gates                |
//+------------------------------------------------------------------+
void LoadNews()
{
   g_newsN = 0;
   g_newsIdx = 0;
   ArrayResize(g_news, 0);
   if(InpNewsAction == NEWS_OFF)
      return;

   int h = FileOpen(InpNewsFile, FILE_READ | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
   if(h == INVALID_HANDLE)
   {
      PrintFormat("FBX9: news file '%s' not found in the common Files folder (error %d). News filter inactive.",
                  InpNewsFile, GetLastError());
      return;
   }
   while(!FileIsEnding(h))
   {
      string s1 = FileReadString(h);
      if(FileIsEnding(h) && s1 == "")
         break;
      string s2 = FileReadString(h);
      string s3 = FileReadString(h);
      string s4 = FileReadString(h);
      datetime t = StringToTime(s1);
      if(t <= 0)
         continue;                       // header or blank row
      int imp = (int)StringToInteger(s2);
      if(imp < InpNewsMinImpact)
         continue;
      ArrayResize(g_news, g_newsN + 1);
      g_news[g_newsN].t = t;
      g_news[g_newsN].impact = imp;
      g_news[g_newsN].tag = s3;
      g_newsN++;
   }
   FileClose(h);

   for(int a = 1; a < g_newsN; a++)       // sort ascending by time
   {
      SNews key = g_news[a];
      int b = a - 1;
      while(b >= 0 && g_news[b].t > key.t)
      {
         g_news[b + 1] = g_news[b];
         b--;
      }
      g_news[b + 1] = key;
   }
   PrintFormat("FBX9: loaded %d news events (min impact %d).", g_newsN, InpNewsMinImpact);
}

bool InNewsWindow(const datetime now)
{
   if(g_newsN == 0)
      return false;
   int post = InpNewsPostMin * 60;
   int pre  = InpNewsPreMin * 60;
   while(g_newsIdx < g_newsN && g_news[g_newsIdx].t + post < now)
      g_newsIdx++;
   if(g_newsIdx >= g_newsN)
      return false;
   return (g_news[g_newsIdx].t - pre <= now);
}

void RefreshNewsDayBlock(const datetime now)
{
   g_newsDayBlk = false;
   if(!(InpAvoidNFPDay || InpAvoidFOMCDay || InpAvoidHolidayDay))
      return;
   long today = (long)now / 86400;
   for(int i = 0; i < g_newsN; i++)
   {
      if((long)g_news[i].t / 86400 != today)
         continue;
      string tg = g_news[i].tag;
      if((InpAvoidNFPDay && tg == "NFP") || (InpAvoidFOMCDay && tg == "FOMC") ||
         (InpAvoidHolidayDay && tg == "HOLIDAY"))
      {
         g_newsDayBlk = true;
         return;
      }
   }
}

// v0.12: open risk of all FBX9 positions as % of equity. Per position the risk distance is the
// smaller of (open - current SL) and the salvage trigger distance (salvage caps the loss when it
// triggers before the SL); positions with SL at or beyond break-even carry zero heat.
// Pending orders are not counted (most never fill); the cap blocks new pendings instead.
double PortfolioHeatPct()
{
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq <= 0.0)
      return 0.0;
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0.0)
      tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(ts <= 0.0 || tv <= 0.0)
      return 0.0;

   double heat = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      int idx = PresetFromMagic((ulong)PositionGetInteger(POSITION_MAGIC));
      if(idx < 0)
         continue;
      bool isBuy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      double vol  = PositionGetDouble(POSITION_VOLUME);
      if(open <= 0.0 || vol <= 0.0)
         continue;
      double lossDist = (sl > 0.0) ? (isBuy ? open - sl : sl - open) : DBL_MAX;
      if(lossDist <= 0.0)
         continue;                                   // SL already at/after break-even
      SPreset p = Effective(idx, g_volScale);
      double salvDist = open * p.salvTrig / 100.0;
      double rd = MathMin(lossDist, salvDist);
      heat += vol * rd / ts * tv;
   }
   return heat / eq * 100.0;
}

void UpdateDayState()
{
   datetime now = TimeCurrent();
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   int day = (int)((long)now / 86400);

   if(day != g_dayId)
   {
      g_dayId = day;
      g_dayStartEq = eq;
      if(g_ddPaused)
      {
         g_ddPaused = false;
         g_peakEq = eq;             // fresh peak after a breaker pause
      }
      RefreshNewsDayBlock(now);
   }
   if(eq > g_peakEq)
      g_peakEq = eq;

   if(!g_ddPaused)
   {
      bool breach = false;
      if(InpDailyDDPct > 0.0 && g_dayStartEq > 0.0 && (g_dayStartEq - eq) / g_dayStartEq * 100.0 >= InpDailyDDPct)
         breach = true;
      if(InpMaxDDPct > 0.0 && g_peakEq > 0.0 && (g_peakEq - eq) / g_peakEq * 100.0 >= InpMaxDDPct)
         breach = true;
      if(breach)
      {
         g_ddPaused = true;
         Print("FBX9: drawdown breaker tripped - new orders paused until next server day.");
         CancelAllPendings();
         if(InpDDCloseAll)
            CloseAllPositions();
      }
   }
}

// v0.13: new-order window per preset (start = slot/global session start, end = InpSessionEndHour)
bool PresetInSession(const int idx)
{
   int st = g_cfg[idx].sess;
   int en = InpSessionEndHour;
   if(st <= en)
      return (g_hourNow >= st && g_hourNow < en);
   return (g_hourNow >= st || g_hourNow < en);
}

void UpdateGates()
{
   datetime now = TimeCurrent();
   MqlDateTime dt;
   TimeToStruct(now, dt);

   g_canPlace = true;
   g_mustFlat = false;

   if(g_ddPaused)
   {
      g_canPlace = false;
      g_mustFlat = true;
   }

   g_inNews = (InpNewsAction != NEWS_OFF) && InNewsWindow(now);
   if(g_inNews || g_newsDayBlk)
   {
      g_canPlace = false;
      g_mustFlat = true;
   }

   if(dt.day_of_week == 0 || dt.day_of_week == 6)
      g_canPlace = false;
   else if(!WeekdayAllowed(dt.day_of_week))
   {
      g_canPlace = false;
      g_mustFlat = true;
   }

   if(InpFridayCutoffHour > 0 && dt.day_of_week == 5 && dt.hour >= InpFridayCutoffHour)
   {
      g_canPlace = false;
      g_mustFlat = true;
   }

   g_hourNow = dt.hour;          // v0.13: the session window is checked per preset (PresetInSession)

   if(InpMaxSpreadPoints > 0 && (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints)
      g_canPlace = false;

   // v0.12 portfolio heat cap: block new pendings (and clear existing ones) while open risk is at/above
   // the cap; release at 90% of the cap to avoid churn.
   bool hb = false;
   g_heatPct = 0.0;
   if(InpHeatCapPct > 0.0)
   {
      g_heatPct = PortfolioHeatPct();
      hb = g_heatBlock ? (g_heatPct >= 0.9 * InpHeatCapPct) : (g_heatPct >= InpHeatCapPct);
   }
   if(hb)
   {
      g_canPlace = false;
      if(!g_heatBlock)
      {
         g_heatBlocks++;
         CancelAllPendings();
      }
   }
   else if(g_heatBlock)
   {
      for(int i = 0; i < 9; i++)
         g_forceRescanP[i] = true;                    // heat released: refresh pendings now
   }
   g_heatBlock = hb;
}

//+------------------------------------------------------------------+
//| BLOCK (f): MQL_TESTER-guarded triple-barrier CSV logger          |
//+------------------------------------------------------------------+
bool CsvEnabled()
{
   return (InpExportCSV && MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_OPTIMIZATION));
}

void CsvWriteRow(const int idx, const bool isLong, const datetime tIn, const datetime tOut,
                 const double pIn, const double pOut, const double planned, const double vol,
                 const double net, const string reason, const int label,
                 const double mfe, const double mae, const double &f[])
{
   int h = FileOpen(g_csvName, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
   if(h == INVALID_HANDLE)
      return;
   if(FileSize(h) == 0)
      FileWrite(h, "entry_time", "exit_time", "symbol", "preset", "direction", "planned_price", "entry_price",
                "exit_price", "volume", "net_profit", "exit_reason", "label_tb", "hold_minutes", "mfe_pct", "mae_pct",
                "f1_atr_pct", "f2_dist_atr", "f3_ema_slope", "f4_eff_ratio", "f5_prominence_atr", "f6_spread_atr");
   FileSeek(h, 0, SEEK_END);
   FileWrite(h, TimeToString(tIn, TIME_DATE | TIME_SECONDS), TimeToString(tOut, TIME_DATE | TIME_SECONDS), _Symbol,
             idx + 1, isLong ? "LONG" : "SHORT", DoubleToString(planned, _Digits), DoubleToString(pIn, _Digits),
             DoubleToString(pOut, _Digits), DoubleToString(vol, 2), DoubleToString(net, 2), reason, label,
             (long)(tOut - tIn) / 60, DoubleToString(mfe, 4), DoubleToString(mae, 4),
             DoubleToString(f[0], 6), DoubleToString(f[1], 6), DoubleToString(f[2], 6),
             DoubleToString(f[3], 6), DoubleToString(f[4], 6), DoubleToString(f[5], 6));
   FileClose(h);
}

//+------------------------------------------------------------------+
//| Trade transactions: stats, health ring, CSV                      |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   if(!g_ready || trans.type != TRADE_TRANSACTION_DEAL_ADD)
      return;
   ulong dealTk = trans.deal;
   if(dealTk == 0 || !HistoryDealSelect(dealTk))
      return;
   if(HistoryDealGetString(dealTk, DEAL_SYMBOL) != _Symbol)
      return;

   int idx = PresetFromMagic((ulong)HistoryDealGetInteger(dealTk, DEAL_MAGIC));
   if(idx < 0)
      return;

   ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTk, DEAL_ENTRY);
   g_forceRescan = true;                  // capacity changed: refresh pendings immediately
   g_forceRescanP[idx] = true;            // v0.12: only the preset whose deal closed
   if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_INOUT)
      return;

   ulong posId = (ulong)HistoryDealGetInteger(dealTk, DEAL_POSITION_ID);
   datetime exitTime = (datetime)HistoryDealGetInteger(dealTk, DEAL_TIME);
   double exitPrice = HistoryDealGetDouble(dealTk, DEAL_PRICE);
   ENUM_DEAL_REASON rsn = (ENUM_DEAL_REASON)HistoryDealGetInteger(dealTk, DEAL_REASON);
   bool wasLong = ((ENUM_DEAL_TYPE)HistoryDealGetInteger(dealTk, DEAL_TYPE) == DEAL_TYPE_SELL);

   double net = 0.0, entryPrice = 0.0, vol = 0.0;
   datetime entryTime = 0;
   if(HistorySelectByPosition(posId))
   {
      int nd = HistoryDealsTotal();
      for(int i = 0; i < nd; i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         net += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) +
                HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_FEE);
         if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
         {
            entryPrice = HistoryDealGetDouble(d, DEAL_PRICE);
            entryTime  = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
            vol        = HistoryDealGetDouble(d, DEAL_VOLUME);
         }
      }
   }

   g_trades[idx]++;
   g_net[idx] += net;
   g_ring[idx][g_ringPos[idx]] = net;
   g_ringPos[idx] = (g_ringPos[idx] + 1) % 100;
   if(g_ringCnt[idx] < 100)
      g_ringCnt[idx]++;

   string reason = "OTHER";
   int label = 0;
   if(rsn == DEAL_REASON_TP)      { reason = "TP"; label = 1; }
   else if(rsn == DEAL_REASON_SL) { reason = (net >= 0.0) ? "SL_BE_TRAIL" : "SL"; label = (net >= 0.0) ? 1 : -1; }
   else if(rsn == DEAL_REASON_EXPERT) reason = "EA_CLOSE";

   int ri = FindRec(posId);
   double mfe = 0.0, mae = 0.0, planned = 0.0;
   double f[6] = {0, 0, 0, 0, 0, 0};
   if(ri >= 0)
   {
      mfe = g_rec[ri].mfe;
      mae = g_rec[ri].mae;
      planned = g_rec[ri].planned;
      for(int k = 0; k < 6; k++)
         f[k] = g_rec[ri].f[k];
      g_rec[ri].done = true;
   }
   if(CsvEnabled())
      CsvWriteRow(idx, wasLong, entryTime, exitTime, entryPrice, exitPrice, planned, vol, net, reason, label, mfe, mae, f);
}

//+------------------------------------------------------------------+
//| Panel                                                            |
//+------------------------------------------------------------------+
void UpdatePanel()
{
   if(!InpShowPanel)
      return;
   if(MQLInfoInteger(MQL_OPTIMIZATION))
      return;
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   static datetime last = 0;
   datetime now = TimeCurrent();
   if(now - last < 5)
      return;
   last = now;

   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double ddPeak = (g_peakEq > 0.0) ? (g_peakEq - eq) / g_peakEq * 100.0 : 0.0;
   string st = g_ddPaused ? "PAUSED (DD breaker)" : (g_canPlace ? "ACTIVE" : "BLOCKED (filters)");
   string s = "FBX9  " + _Symbol + "  " + st + "\n";
   s += StringFormat("Equity %.2f  DD from peak %.2f%%  VolScale %.2f  ATRpctl %.0f  ER %.2f\n", eq, ddPeak, g_volScale, g_atrPctl, g_ER);
   if(InpHeatCapPct > 0.0)
      s += StringFormat("Heat %.2f%% of equity (cap %.2f%%)%s\n", g_heatPct, InpHeatCapPct, g_heatBlock ? "  BLOCKING" : "");
   for(int i = 0; i < 9; i++)
      if(g_enabled[i])
         s += StringFormat("P%d  trades %d  net %.2f  open %d\n", i + 1, g_trades[i], g_net[i], CountPositions(i));
   Comment(s);
}

//+------------------------------------------------------------------+
//| Init / Deinit                                                    |
//+------------------------------------------------------------------+
void ResolveEnabled()
{
   for(int i = 0; i < 9; i++)
      g_enabled[i] = false;
   switch(InpFreqMode)
   {
      case FREQ_VERY_LOW:  for(int i = 0; i < 3; i++) g_enabled[i] = true; break;
      case FREQ_LOW:       for(int i = 0; i < 5; i++) g_enabled[i] = true; break;
      case FREQ_MODERATE:  for(int i = 0; i < 7; i++) g_enabled[i] = true; break;
      case FREQ_HIGH:      for(int i = 0; i < 8; i++) g_enabled[i] = true; break;
      case FREQ_VERY_HIGH: for(int i = 0; i < 9; i++) g_enabled[i] = true; break;
      default:
         g_enabled[0] = InpUseP1;  g_enabled[1] = InpUseP2;  g_enabled[2] = InpUseP3;
         g_enabled[3] = InpUseP4;  g_enabled[4] = InpUseP5;  g_enabled[5] = InpUseP6;
         g_enabled[6] = InpUseP7;  g_enabled[7] = InpUseP8;  g_enabled[8] = InpUseP9;
         break;
   }
   if(InpCfgMode == CFG_PER_PRESET)       // portfolio mode runs locked slots only (Right > 0 and Left > 0)
      for(int i = 0; i < 9; i++)
         if(g_enabled[i] && !g_cfg[i].dedicated)
         {
            g_enabled[i] = false;
            PrintFormat("FBX9: P%d skipped - slot not locked (InpP%d_Right / InpP%d_Left must be > 0).", i + 1, i + 1, i + 1);
         }
}

void PrintPresetSummary()
{
   for(int i = 0; i < 9; i++)
   {
      if(!g_enabled[i])
         continue;
      SPreset p = Effective(i, 1.0);
      PrintFormat("FBX9 P%d magic=%I64u TF=%s R/L=%d/%d off=%.3f%% SL=%.2f%% TP=%.2f%% BE=%.3f%%/lock %.3f%% trail=%.3f%%@%.3f%% salv=%.2f%%->%.3f%% pend=%d pos=%d exp=%.1fh side=%s sess=%d-%d hold=%dh",
                  i + 1, MagicOf(i), EnumToString(p.fracTF), p.right, p.left, p.buyOff, p.slPct, p.tpPct,
                  p.beTrig, p.beLock, p.trailDist, p.trailMinProfit, p.salvTrig, p.salvExit,
                  p.maxPending, p.maxPos, p.expiryHrs, EnumToString(g_cfg[i].side), g_cfg[i].sess, InpSessionEndHour, g_cfg[i].hold);
   }
}

int OnInit()
{
   // v0.13 expected-symbol guard: refuse to run on the wrong chart / wrong market's set file
   if(StringLen(InpExpectedSymbol) > 0)
   {
      string have = _Symbol;
      string want = InpExpectedSymbol;
      StringToUpper(have);
      StringToUpper(want);
      if(StringFind(have, want) < 0)
      {
         PrintFormat("FBX9: REFUSING TO START - chart symbol %s does not contain the expected text '%s' (InpExpectedSymbol).",
                     _Symbol, InpExpectedSymbol);
         return INIT_FAILED;
      }
   }
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      Print("FBX9: a HEDGING account is required (nine presets can hold simultaneous positions).");
      return INIT_FAILED;
   }
   if(InpStrategyID < 100 || InpStrategyID > 999 || InpAssetID < 1 || InpAssetID > 99)
   {
      Print("FBX9: InpStrategyID must be 100..999 and InpAssetID 1..99.");
      return INIT_PARAMETERS_INCORRECT;
   }

   LoadPresets();
   BuildCfg();
   ResolveEnabled();
   int cnt = 0;
   for(int i = 0; i < 9; i++)
      if(g_enabled[i])
         cnt++;
   if(cnt == 0)
   {
      Print("FBX9: no preset enabled.");
      return INIT_PARAMETERS_INCORRECT;
   }

   g_hATR = iATR(_Symbol, InpFeatureTF, InpATRPeriod);
   g_hEMA = iMA(_Symbol, PERIOD_D1, InpTrendEMAPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(g_hATR == INVALID_HANDLE || g_hEMA == INVALID_HANDLE)
   {
      Print("FBX9: failed to create indicator handles.");
      return INIT_FAILED;
   }

   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   g_mlMean[0] = InpMean1; g_mlMean[1] = InpMean2; g_mlMean[2] = InpMean3;
   g_mlMean[3] = InpMean4; g_mlMean[4] = InpMean5; g_mlMean[5] = InpMean6;
   g_mlStd[0]  = InpStd1;  g_mlStd[1]  = InpStd2;  g_mlStd[2]  = InpStd3;
   g_mlStd[3]  = InpStd4;  g_mlStd[4]  = InpStd5;  g_mlStd[5]  = InpStd6;
   g_mlW[0]    = InpWeight1; g_mlW[1] = InpWeight2; g_mlW[2] = InpWeight3;
   g_mlW[3]    = InpWeight4; g_mlW[4] = InpWeight5; g_mlW[5] = InpWeight6;

   if(InpHeatCapPct < 0.0)
   {
      Print("FBX9: InpHeatCapPct must be >= 0.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpLotMode == LOT_RISK_EXIT && (InpRiskExitPct <= 0.0 || InpMinLotRiskMult < 1.0))
   {
      Print("FBX9: LOT_RISK_EXIT needs InpRiskExitPct > 0 and InpMinLotRiskMult >= 1.");
      return INIT_PARAMETERS_INCORRECT;
   }
   g_heatPct = 0.0;
   g_heatBlock = false;
   g_heatBlocks = 0;
   for(int i = 0; i < 9; i++)
   {
      g_forceRescanP[i] = false;
      g_lastRescan[i] = 0;
      g_lastMgmt[i]   = 0;
      g_trades[i]     = 0;
      g_net[i]        = 0.0;
      g_ringCnt[i]    = 0;
      g_ringPos[i]    = 0;
      for(int k = 0; k < 100; k++)
         g_ring[i][k] = 0.0;
   }
   g_recN = 0;
   ArrayResize(g_rec, 0);

   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   g_dayId = -1;
   g_dayStartEq = eq;
   g_peakEq = eq;
   g_ddPaused = false;
   g_lastFeatBar = 0;
   g_cacheOK = false;

   LoadNews();

   g_csvName = "FBX9_" + _Symbol + "_S" + IntegerToString(InpStrategyID) + "_tester.csv";
   if(CsvEnabled())
      FileDelete(g_csvName, FILE_COMMON);   // fresh file per single tester run

   PrintPresetSummary();
   if(InpCfgMode == CFG_PER_PRESET)
      Print("FBX9: PORTFOLIO mode - every preset reads its own InpP#_* slot (side/Right/Left/SL/TP/BE/Salvage/Off/Exp/Sess/Trail/Hold); the matching global inputs are ignored.");
   PrintFormat("FBX9: ready on %s, %d preset(s) enabled, cfg mode %s, heat cap %.2f%%, lot mode %s, side mode %s.",
               _Symbol, cnt, EnumToString(InpCfgMode), InpHeatCapPct, EnumToString(InpLotMode), EnumToString(InpSideMode));
   g_ready = true;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(InpHeatCapPct > 0.0)
      PrintFormat("FBX9: heat cap %.2f%% engaged %d time(s).", InpHeatCapPct, g_heatBlocks);
   if(g_hATR != INVALID_HANDLE) IndicatorRelease(g_hATR);
   if(g_hEMA != INVALID_HANDLE) IndicatorRelease(g_hEMA);
   Comment("");
}

//+------------------------------------------------------------------+
//| Main loop                                                        |
//+------------------------------------------------------------------+
void OnTick()
{
   if(!g_ready)
      return;

   // Fast path: every timeframe used is >= M1 and management is bar-based, so nothing can change
   // between two ticks of the same M1 bar (equity-based DD breakers and tick-mode are excluded).
   static datetime lastM1 = 0;
   bool newM1 = IsNewBar(PERIOD_M1, lastM1);
   if(InpFastTicks && !newM1 && !g_forceRescan && InpMgmtMode == MGMT_PRESET_BAR &&
      InpDailyDDPct <= 0.0 && InpMaxDDPct <= 0.0)
      return;

   UpdateDayState();
   UpdateCaches();
   UpdateGates();

   if(g_mustFlat && OrdersTotal() > 0)
      CancelAllPendings();

   // position management (each preset on its own cadence, or every tick)
   bool due[9];
   for(int i = 0; i < 9; i++)
      due[i] = IsNewBar(g_pre[i].mgmtTF, g_lastMgmt[i]);
   ManageAll(due);

   // rescans
   for(int i = 0; i < 9; i++)
   {
      if(!g_enabled[i])
         continue;
      SPreset p = Effective(i, g_volScale);
      bool newBar = IsNewBar(p.rescanTF, g_lastRescan[i]);
      if(newBar || g_forceRescanP[i])
         RescanPreset(i, g_canPlace && g_cacheOK && PresetInSession(i));
   }
   g_forceRescan = false;
   for(int i = 0; i < 9; i++)
      g_forceRescanP[i] = false;

   static datetime lastPurge = 0;
   datetime now = TimeCurrent();
   if(now - lastPurge >= 60)
   {
      lastPurge = now;
      PurgeRecs();
   }
   UpdatePanel();
}

//+------------------------------------------------------------------+
//| BLOCK (e): custom plateau-stability criterion                    |
//| PF_capped * ln(Trades) * (RecoveryFactor / (MaxRelDD% + 5))      |
//|   * R^2 of the balance curve; < 30 trades is penalized.          |
//| InpExtraCommissionPerLot is deducted as a stress buffer.         |
//+------------------------------------------------------------------+
double OnTester()
{
   double trades = TesterStatistics(STAT_TRADES);
   if(trades < 30.0)
      return -(30.0 - trades);

   double gp     = TesterStatistics(STAT_GROSS_PROFIT);
   double gl     = MathAbs(TesterStatistics(STAT_GROSS_LOSS));
   double netp   = TesterStatistics(STAT_PROFIT);
   double ddUSD  = TesterStatistics(STAT_EQUITY_DD);
   double ddRel  = TesterStatistics(STAT_EQUITY_DDREL_PERCENT);
   double deposit = TesterStatistics(STAT_INITIAL_DEPOSIT);

   // walk deals: balance curve for R^2 and total lots for the stress buffer
   double totalLots = 0.0;
   double y[];
   int n = 0;
   double bal = deposit;
   if(HistorySelect(0, TimeCurrent()))
   {
      int nd = HistoryDealsTotal();
      for(int i = 0; i < nd; i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         ENUM_DEAL_TYPE dt = (ENUM_DEAL_TYPE)HistoryDealGetInteger(d, DEAL_TYPE);
         if(dt != DEAL_TYPE_BUY && dt != DEAL_TYPE_SELL)
            continue;
         ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
         if(en == DEAL_ENTRY_OUT || en == DEAL_ENTRY_INOUT)
            totalLots += HistoryDealGetDouble(d, DEAL_VOLUME);
         bal += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_COMMISSION) +
                HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_FEE);
         if(ArraySize(y) < n + 1)
            ArrayResize(y, n + 1, 256);
         y[n] = bal;
         n++;
      }
   }

   double extra = InpExtraCommissionPerLot * totalLots;
   double netAdj = netp - extra;
   if(netAdj <= 0.0)
      return -1.0 + netAdj / MathMax(deposit, 1.0);   // always negative, bounded

   double pfAdj = (gl + extra > 0.0) ? gp / (gl + extra) : 5.0;
   double pfCap = MathMin(pfAdj, 5.0);
   double recovery = netAdj / MathMax(ddUSD, 1e-9);

   // R^2 of balance vs trade index (positive slope only)
   double r2 = 0.0;
   if(n >= 10)
   {
      double sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0;
      for(int i = 0; i < n; i++)
      {
         double x = (double)i;
         sx += x;  sy += y[i];
         sxx += x * x;  syy += y[i] * y[i];  sxy += x * y[i];
      }
      double cov = sxy - sx * sy / n;
      double vx  = sxx - sx * sx / n;
      double vy  = syy - sy * sy / n;
      if(vx > 0.0 && vy > 0.0 && cov > 0.0)
         r2 = (cov * cov) / (vx * vy);
   }

   return pfCap * MathLog(trades) * (recovery / (ddRel + 5.0)) * r2;
}
//+------------------------------------------------------------------+