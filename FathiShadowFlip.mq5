//+------------------------------------------------------------------+
//|                                              FathiShadowFlip.mq5 |
//|  M1 "Shadow then colour flip" scalper                            |
//|  - Entry : candle prints a shadow (min..max pips) and then       |
//|            flips colour (red->green = BUY, green->red = SELL)    |
//|  - Stop  : behind the shadow (SELL adds the live spread)         |
//|  - Manage: TP by R/R, break-even, partial close, trailing        |
//|  - Filter: Tehran-time sessions / blocked windows / weekdays     |
//|  - Visual: trade marks, stats panel, history scanner             |
//+------------------------------------------------------------------+
#property copyright "Fathi"
#property version   "1.01"
#property description "Shadow + colour-flip M1 scalper with Tehran-time filter, risk manager, BE/trailing and history scanner."

#include <Trade\Trade.mqh>

//--- enums
enum ENUM_PIP_MODE   { PIP_AUTO = 0,      // Auto (Gold 0.10, 3/5 digits = 10 points)
                       PIP_CUSTOM = 1 };  // Custom price value
enum ENUM_RISK_MODE  { RISK_PERCENT = 0,  // % of balance/equity
                       RISK_MONEY = 1,    // Fixed money per trade
                       RISK_FIXED_LOT = 2 }; // Fixed lot
enum ENUM_RISK_BASE  { BASE_BALANCE = 0, BASE_EQUITY = 1 };
enum ENUM_TRAIL_MODE { TRAIL_OFF = 0,        // Off
                       TRAIL_FIXED_PIPS = 1, // Fixed distance (pips)
                       TRAIL_CANDLE = 2 };   // Behind last N candles
enum ENUM_BROKER_TZ  { BTZ_AUTO = 0,      // Auto (live only: server vs GMT)
                       BTZ_MANUAL = 1 }; // Manual offset below

//+------------------------------------------------------------------+
//| INPUTS                                                           |
//+------------------------------------------------------------------+
//--------------------------------------------------------------------
// 1. SIGNAL - what counts as a valid "shadow then colour flip"
//--------------------------------------------------------------------
input group "=== 1. Signal (shadow + colour flip) ==="
// Timeframe whose candles are analysed. Strategy is designed for M1; any chart timeframe can host the EA.
input ENUM_TIMEFRAMES InpSignalTF        = PERIOD_M1;  // Signal timeframe
// Smallest shadow that qualifies. BUY: Open - Low. SELL: High - Open. Smaller shadows are ignored.
input double InpMinShadowPips            = 3.0;        // Min shadow (pips)
// Largest shadow that qualifies. Bigger shadow = candle too wild, signal skipped (also caps the stop size).
input double InpMaxShadowPips            = 30.0;       // Max shadow (pips)
// Price must cross the candle Open by this much before entry (0 = enter the instant colour flips).
// Raise it (e.g. 0.5) to filter fake flips around the open.
input double InpFlipConfirmPips          = 0.0;        // Price must cross candle open by (pips)
// Protection against late entries: if the flip already happened and price ran further than this, skip.
// Matters when a trade was blocked (max trades / filters) and the block lifts mid-candle. 0 = off.
input double InpMaxEntryDistPips         = 5.0;        // Skip if price already this far past flip (0=off)
// Master switches per direction.
input bool   InpEnableBuy                = true;       // Allow BUY
input bool   InpEnableSell               = true;       // Allow SELL
// How many times one candle may trigger an entry in the same direction (flip can happen repeatedly inside a candle).
input int    InpMaxTradesPerCandle       = 1;          // Max entries per candle per direction

//--------------------------------------------------------------------
// 2. PIP - definition of one "pip" used by every pip-based setting
//--------------------------------------------------------------------
input group "=== 2. Pip definition ==="
// Auto: XAUUSD/GOLD = 0.10 price units, XAGUSD = 0.01, 3/5-digit FX = 10 points, others = 1 point.
// Custom: use the value below (price units, e.g. 0.10 for gold, 0.0001 for EURUSD).
input ENUM_PIP_MODE InpPipMode           = PIP_AUTO;   // Pip mode
input double InpCustomPip                = 0.10;       // Custom pip size (price units)

//--------------------------------------------------------------------
// 3. STOP LOSS
//--------------------------------------------------------------------
input group "=== 3. Stop loss ==="
// Extra room beyond the shadow extreme. BUY stop = Low - buffer. SELL stop = High + buffer (+ spread).
input double InpSLBufferPips             = 0.5;        // Extra buffer behind shadow (pips)
// SELL stops trigger on the ASK price, so the live spread is added to the stop to avoid being stopped by spread alone.
input bool   InpSellAddSpread            = true;       // SELL: add current spread to stop
// No new trade while the spread is wider than this (news / rollover protection). 0 = off.
input double InpMaxSpreadPips            = 5.0;        // Max spread to open trade (0=off)

//--------------------------------------------------------------------
// 4. TAKE PROFIT / BREAK-EVEN / PARTIAL   (R = initial stop distance of that trade)
//--------------------------------------------------------------------
input group "=== 4. Take profit / Break-even / Partial ==="
// Fixed take profit as a multiple of the risk. 2.0 = target is twice the stop distance. 0 = no TP.
input double InpTPRR                     = 2.0;        // Take profit in R (0 = no TP)
// Move the stop to entry ("free" the trade) once profit reaches the trigger.
input bool   InpBEEnable                 = true;       // Move to break-even
// Profit (in R) that activates break-even. 1.0 = at 1:1 reward/risk.
input double InpBETriggerR               = 1.0;        // Break-even at R
// Move stop slightly into profit instead of exactly at entry (covers commission). 0 = exact entry.
input double InpBELockPips               = 0.0;        // Lock extra pips at break-even
// Percentage of the position closed when partial level is reached (0 = disabled). Needs lot >= 2x min lot.
input double InpPartialPct               = 0.0;        // Partial close % (0=off)
// Profit (in R) at which the partial close happens.
input double InpPartialAtR               = 1.0;        // Partial close at R

//--------------------------------------------------------------------
// 5. TRAILING STOP - only ever tightens the stop, never loosens it
//--------------------------------------------------------------------
input group "=== 5. Trailing stop ==="
// Off | Fixed distance behind price | Behind the extreme of the last N closed candles.
input ENUM_TRAIL_MODE InpTrailMode       = TRAIL_FIXED_PIPS; // Trailing mode
// Trailing starts only after profit reaches this many R.
input double InpTrailStartR              = 1.0;        // Start trailing at R
// Fixed mode: stop follows price at this distance.
input double InpTrailDistPips            = 5.0;        // Fixed: distance (pips)
// Fixed mode: stop moves only when it can improve by at least this much (reduces modify spam).
input double InpTrailStepPips            = 0.5;        // Fixed: min improvement per move (pips)
// Candle mode: stop sits behind the lowest low (BUY) / highest high (SELL) of the last N closed candles.
input int    InpTrailCandles             = 2;          // Candle: use last N closed candles
// Candle mode: extra room beyond that candle extreme (SELL also adds spread).
input double InpTrailBufferPips          = 0.5;        // Candle: buffer (pips)

//--------------------------------------------------------------------
// 6. RISK MANAGEMENT
//--------------------------------------------------------------------
input group "=== 6. Risk management ==="
// How the lot size is chosen: % of account | fixed money amount | fixed lot.
// % and money modes size the lot from the stop distance so every trade risks the same amount.
input ENUM_RISK_MODE InpRiskMode         = RISK_PERCENT; // Risk mode
// Account value the risk % is taken from.
input ENUM_RISK_BASE InpRiskBase         = BASE_BALANCE; // % base
// Risk per trade in percent (used when Risk mode = %).
input double InpRiskPercent              = 1.0;        // Risk % per trade
// Risk per trade in account currency (used when Risk mode = money).
input double InpRiskMoney                = 10.0;       // Risk money per trade
// Lot used when Risk mode = fixed lot.
input double InpFixedLot                 = 0.01;       // Fixed lot
// Upper cap on lot size, whatever the risk calculation says.
input double InpMaxLot                   = 100.0;      // Hard max lot
// If the wanted risk needs less than the broker min lot: false = trade min lot anyway (risk higher than wanted),
// true = skip the trade.
input bool   InpSkipIfBelowMinLot        = false;      // Skip trade if risk can't fit min lot
// Maximum simultaneous open trades of this EA on this symbol. (Hedging account required for > 1.)
input int    InpMaxOpenTrades            = 3;          // Max simultaneous trades
// true = a SELL may open while BUYs are open (and vice versa). false = only one direction at a time.
input bool   InpAllowOpposite            = true;       // Allow opposite-direction trades together
// Stop opening trades for the rest of the server day once the day's loss (closed + floating) reaches this %. 0 = off.
input double InpMaxDailyLossPct          = 0.0;        // Stop for the day at loss % (0=off)
// Stop opening trades once this many trades were opened today (server day). 0 = off.
input int    InpMaxDailyTrades           = 0;          // Max trades per day (0=off)

//--------------------------------------------------------------------
// 7. TIME FILTER - all times below are TEHRAN time, not broker time
//--------------------------------------------------------------------
input group "=== 7. Time filter (TEHRAN time) ==="
// Master switch. Off = trade around the clock.
input bool   InpUseTimeFilter            = true;       // Enable time filter
// Tehran offset from UTC in minutes. 210 = +3:30 (Iran has no daylight saving since 2022).
input int    InpTehranOffsetMin          = 210;        // Tehran UTC offset (minutes, 210 = +3:30)
// How the EA learns the broker's clock offset: Auto uses server-vs-GMT (live account only; the Tester always uses Manual).
input ENUM_BROKER_TZ InpBrokerTZMode     = BTZ_MANUAL; // Broker time-zone mode
// Manual: broker server time minus GMT in WINTER (most MT5 brokers use +2). Verify with the panel: Tehran vs Server clocks.
input double InpBrokerGMTOffset          = 2.0;        // Manual: broker GMT offset (winter, hours)
// Manual: broker server shifts +1h during US daylight saving (typical +2/+3 brokers).
input bool   InpBrokerUSDST              = true;       // Manual: broker shifts +1h with US DST
// Weekday switches. Days are evaluated on the TEHRAN calendar day.
input bool   InpTradeSat                 = false;      // Trade Saturday (Tehran day)
input bool   InpTradeSun                 = true;       // Trade Sunday
input bool   InpTradeMon                 = true;       // Trade Monday
input bool   InpTradeTue                 = true;       // Trade Tuesday
input bool   InpTradeWed                 = true;       // Trade Wednesday
input bool   InpTradeThu                 = true;       // Trade Thursday
input bool   InpTradeFri                 = true;       // Trade Friday
// If on, trading is allowed ONLY between Start and End (Tehran HH:MM). Overnight ranges (22:00-02:00) work.
input bool   InpUseAllowWindow           = false;      // Only trade inside allowed window
input string InpAllowStart               = "11:00";    // Allowed window start (Tehran HH:MM)
input string InpAllowEnd                 = "23:00";    // Allowed window end (Tehran HH:MM)
// Up to 4 "no trading" windows (Tehran HH:MM). Typical use: skip news hours or the illiquid rollover.
// A blocked window always wins over the allowed window.
input bool   InpBlock1On                 = false;      // Blocked window 1 enable
input string InpBlock1Start              = "00:00";    // Blocked 1 start (Tehran)
input string InpBlock1End                = "07:00";    // Blocked 1 end (Tehran)
input bool   InpBlock2On                 = false;      // Blocked window 2 enable
input string InpBlock2Start              = "12:00";    // Blocked 2 start (Tehran)
input string InpBlock2End                = "13:00";    // Blocked 2 end (Tehran)
input bool   InpBlock3On                 = false;      // Blocked window 3 enable
input string InpBlock3Start              = "17:30";    // Blocked 3 start (Tehran)
input string InpBlock3End                = "18:30";    // Blocked 3 end (Tehran)
input bool   InpBlock4On                 = false;      // Blocked window 4 enable
input string InpBlock4Start              = "21:00";    // Blocked 4 start (Tehran)
input string InpBlock4End                = "22:00";    // Blocked 4 end (Tehran)
// true = open trades are closed when a blocked / not-allowed time begins.
// false = they keep running and are still managed (BE / trailing); only NEW entries stop.
input bool   InpCloseOnBlocked           = false;      // Close open trades when entering blocked time

//--------------------------------------------------------------------
// 8. VISUALS / HISTORY SCANNER
//--------------------------------------------------------------------
input group "=== 8. Visuals / History scanner ==="
// Info panel (top-left): clocks, session state, spread, open trades, live/tester stats, scan stats, buttons.
input bool   InpShowPanel                = true;       // Show info panel
// Draw arrows, stop/TP dashes and result lines for live and visual-tester trades.
input bool   InpDrawTrades               = true;       // Draw trades on chart (live / visual tester)
// On attach (live chart) simulate the strategy on past candles and draw every possible entry with its result.
input bool   InpScanHistory              = true;       // Scan history on attach (live chart)
// How many past candles of the signal timeframe the scanner covers (3000 M1 candles = about 2 trading days).
input int    InpScanBars                 = 3000;       // Bars to scan
// Spread assumed by the scanner for candles whose history has no spread value.
input double InpFallbackSpreadPips       = 2.0;        // Spread used when history has none (pips)
// Save the scanner results to MQL5/Files/FathiShadowFlip_scan_<SYMBOL>.csv.
input bool   InpExportScanCSV            = true;       // Export scan to MQL5/Files CSV
// Colours of the chart drawings.
input color  InpColWin                   = C'38,166,154';  // Win colour
input color  InpColLoss                  = C'239,83,80';   // Loss colour
input color  InpColBE                    = C'150,160,170'; // Break-even colour
input color  InpColBuy                   = C'66,165,245';  // BUY arrow colour
input color  InpColSell                  = C'255,167,38';  // SELL arrow colour

//--------------------------------------------------------------------
// 9. GENERAL
//--------------------------------------------------------------------
input group "=== 9. General ==="
// Unique ID of this EA's trades. Change it if you run several copies on one account.
input long   InpMagic                    = 20260101;   // Magic number
// Text attached to every order.
input string InpComment                  = "FathiSF";  // Order comment
// Maximum accepted price deviation when sending market orders (points).
input int    InpSlippage                 = 30;         // Slippage (points)
// Print every open / close / partial / error to the Experts log.
input bool   InpVerbose                  = true;       // Verbose log

//+------------------------------------------------------------------+
//| GLOBALS                                                          |
//+------------------------------------------------------------------+
CTrade   g_trade;
double   g_pip = 0.0;
bool     g_tester = false;
bool     g_draw = true;

datetime g_buyBar = 0, g_sellBar = 0;
int      g_buyCnt = 0, g_sellCnt = 0;

struct SWin { bool on; int s; int e; };
SWin     g_allow;
SWin     g_blk[4];
bool     g_day[7];              // index = day_of_week (0=Sunday)
string   g_reason = "";

ulong    g_tracked[];
int      g_trackTry[];

struct SStats
{
   int    n, w, l, be;
   double cum, gw, gl, peak, dd;
   void Reset() { n = 0; w = 0; l = 0; be = 0; cum = 0; gw = 0; gl = 0; peak = 0; dd = 0; }
   void Add(double r)
   {
      n++;
      if(r >= 0.15) w++; else if(r <= -0.15) l++; else be++;
      if(r > 0) gw += r; else gl += -r;
      cum += r;
      if(cum > peak) peak = cum;
      if(peak - cum > dd) dd = peak - cum;
   }
   double PF() { return gl > 0 ? gw / gl : (gw > 0 ? 99.0 : 0.0); }
   double WinRate() { return n > 0 ? 100.0 * w / n : 0.0; }
};
SStats g_live, g_scan;
bool   g_scanDone = false;
datetime g_lastBlockedClose = 0;

const string PFX_T = "FSB_T_";   // live / tester marks
const string PFX_S = "FSB_S_";   // scan marks
const string PFX_P = "FSB_P_";   // panel

//+------------------------------------------------------------------+
//| Helpers: pip / time                                              |
//+------------------------------------------------------------------+
double CalcPip()
{
   if(InpPipMode == PIP_CUSTOM && InpCustomPip > 0) return InpCustomPip;
   string s = _Symbol;
   StringToUpper(s);
   if(StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0) return 0.10;
   if(StringFind(s, "XAG") >= 0 || StringFind(s, "SILVER") >= 0) return 0.01;
   if(_Digits == 3 || _Digits == 5) return _Point * 10.0;
   return _Point;
}

int ParseHM(string s, int def)
{
   StringTrimLeft(s); StringTrimRight(s);
   string p[];
   if(StringSplit(s, ':', p) != 2) return def;
   int h = (int)StringToInteger(p[0]);
   int m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 24 || m < 0 || m > 59) return def;
   return h * 60 + m;
}

bool InWin(int m, int s, int e)
{
   if(s == e) return true;
   if(s < e) return (m >= s && m < e);
   return (m >= s || m < e);
}

datetime Now() { return g_tester ? TimeCurrent() : TimeTradeServer(); }

bool IsUSDST(datetime t)
{
   MqlDateTime d; TimeToStruct(t, d);
   if(d.mon < 3 || d.mon > 11) return false;
   if(d.mon > 3 && d.mon < 11) return true;
   // day-of-week of the 1st of this month
   MqlDateTime f; f.year = d.year; f.mon = d.mon; f.day = 1; f.hour = 0; f.min = 0; f.sec = 0;
   TimeToStruct(StructToTime(f), f);
   int firstSun = 1 + (7 - f.day_of_week) % 7;
   if(d.mon == 3) return d.day >= firstSun + 7;   // DST starts 2nd Sunday of March
   return d.day < firstSun;                        // ends 1st Sunday of November
}

int BrokerOffsetSec(datetime t)
{
   if(InpBrokerTZMode == BTZ_AUTO && !g_tester)
   {
      long diff = (long)TimeTradeServer() - (long)TimeGMT();
      return (int)(MathRound((double)diff / 900.0) * 900.0);
   }
   int off = (int)MathRound(InpBrokerGMTOffset * 3600.0);
   if(InpBrokerUSDST && IsUSDST(t)) off += 3600;
   return off;
}

datetime TehranTime(datetime serverT)
{
   return serverT - BrokerOffsetSec(serverT) + InpTehranOffsetMin * 60;
}

// true if trading allowed at that server time (sets g_reason otherwise)
bool TimeAllowed(datetime serverT)
{
   g_reason = "";
   if(!InpUseTimeFilter) return true;
   datetime th = TehranTime(serverT);
   MqlDateTime d; TimeToStruct(th, d);
   if(!g_day[d.day_of_week]) { g_reason = "Day off"; return false; }
   int m = d.hour * 60 + d.min;
   if(g_allow.on && !InWin(m, g_allow.s, g_allow.e)) { g_reason = "Outside allowed window"; return false; }
   for(int i = 0; i < 4; i++)
      if(g_blk[i].on && InWin(m, g_blk[i].s, g_blk[i].e))
      { g_reason = "Blocked window " + IntegerToString(i + 1); return false; }
   return true;
}

//+------------------------------------------------------------------+
//| Helpers: GV storage for per-position data                        |
//+------------------------------------------------------------------+
string GVN(ulong id, string k) { return "FSB_" + IntegerToString((long)id) + "_" + k; }
void   GVSet(ulong id, string k, double v) { GlobalVariableSet(GVN(id, k), v); }
double GVGet(ulong id, string k) { string n = GVN(id, k); return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
void   GVDel(ulong id) { GlobalVariableDel(GVN(id, "R")); GlobalVariableDel(GVN(id, "RM")); GlobalVariableDel(GVN(id, "PD")); GlobalVariableDel(GVN(id, "SH")); }

double SpreadPriceNow() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID); }

double MinStopDist()
{
   long sl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long fz = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return (double)MathMax(sl, fz) * _Point;
}

int CountMine(int &buys, int &sells)
{
   buys = 0; sells = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) buys++; else sells++;
   }
   return buys + sells;
}

//+------------------------------------------------------------------+
//| Lot sizing                                                       |
//+------------------------------------------------------------------+
double NormVol(double v)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx = MathMin(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), InpMaxLot);
   if(step <= 0) step = 0.01;
   v = MathFloor(v / step + 1e-9) * step;
   v = MathMax(mn, MathMin(mx, v));
   int dg = (int)MathMax(0, MathRound(-MathLog10(step)));
   return NormalizeDouble(v, dg);
}

double LossPerLot(bool buy, double entry, double sl)
{
   double p = 0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, p) && p < 0)
      return -p;
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0) tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0 || tv <= 0) return 0;
   return MathAbs(entry - sl) / ts * tv;
}

double CalcLots(bool buy, double entry, double sl, double &riskMoney)
{
   double lpl = LossPerLot(buy, entry, sl);
   if(lpl <= 0) return 0;
   double lots;
   if(InpRiskMode == RISK_FIXED_LOT)
      lots = NormVol(InpFixedLot);
   else
   {
      double base = (InpRiskBase == BASE_EQUITY) ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
      double want = (InpRiskMode == RISK_PERCENT) ? base * InpRiskPercent / 100.0 : InpRiskMoney;
      double raw = want / lpl;
      if(InpSkipIfBelowMinLot && raw < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
      { if(InpVerbose) PrintFormat("Skip: risk %.2f needs %.4f lots < min lot", want, raw); return 0; }
      lots = NormVol(raw);
   }
   // margin check
   double mg = 0;
   if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, mg) && mg > 0)
   {
      double fm = AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.95;
      if(mg > fm)
      {
         lots = NormVol(lots * fm / mg);
         if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, mg) && mg > fm)
         { if(InpVerbose) Print("Skip: not enough free margin"); return 0; }
      }
   }
   riskMoney = lots * lpl;
   return lots;
}

//+------------------------------------------------------------------+
//| Daily limits                                                     |
//+------------------------------------------------------------------+
bool DailyLimitHit(string &why)
{
   if(InpMaxDailyLossPct <= 0 && InpMaxDailyTrades <= 0) return false;
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime day0 = StructToTime(d);
   if(!HistorySelect(day0, now + 60)) return false;
   double closed = 0; int cnt = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong dt = HistoryDealGetTicket(i);
      if(dt == 0) continue;
      if(HistoryDealGetInteger(dt, DEAL_MAGIC) != InpMagic || HistoryDealGetString(dt, DEAL_SYMBOL) != _Symbol) continue;
      long en = HistoryDealGetInteger(dt, DEAL_ENTRY);
      if(en == DEAL_ENTRY_IN) cnt++;
      closed += HistoryDealGetDouble(dt, DEAL_PROFIT) + HistoryDealGetDouble(dt, DEAL_COMMISSION)
              + HistoryDealGetDouble(dt, DEAL_SWAP) + HistoryDealGetDouble(dt, DEAL_FEE);
   }
   if(InpMaxDailyTrades > 0 && cnt >= InpMaxDailyTrades) { why = "Daily trade limit"; return true; }
   if(InpMaxDailyLossPct > 0)
   {
      double fl = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
         fl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      double startBal = AccountInfoDouble(ACCOUNT_BALANCE) - closed;
      double loss = -(closed + fl);
      if(startBal > 0 && loss >= startBal * InpMaxDailyLossPct / 100.0) { why = "Daily loss limit"; return true; }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Drawing                                                          |
//+------------------------------------------------------------------+
void SetObj(string name, ENUM_OBJECT type, datetime t1, double p1)
{
   if(ObjectFind(0, name) < 0) ObjectCreate(0, name, type, 0, t1, p1);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void DrawArrow(string pfx, string key, bool buy, datetime t, double price, string tip)
{
   string n = pfx + "A_" + key;
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_ARROW, 0, t, price);
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, buy ? 233 : 234);
   ObjectSetInteger(0, n, OBJPROP_COLOR, buy ? InpColBuy : InpColSell);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, buy ? ANCHOR_TOP : ANCHOR_BOTTOM);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);
}

void DrawDash(string pfx, string tag, string key, datetime t, double price, color c)
{
   string n = pfx + tag + "_" + key;
   datetime t2 = t + PeriodSeconds(InpSignalTF) * 3;
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_TREND, 0, t, price, t2, price);
   else
   {
      ObjectSetInteger(0, n, OBJPROP_TIME, 0, t);  ObjectSetDouble(0, n, OBJPROP_PRICE, 0, price);
      ObjectSetInteger(0, n, OBJPROP_TIME, 1, t2); ObjectSetDouble(0, n, OBJPROP_PRICE, 1, price);
   }
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

void DrawResult(string pfx, string key, datetime t0, double entry, datetime t1, double exitP, double R, bool closed, string tip)
{
   color c = !closed ? InpColBE : (R >= 0.15 ? InpColWin : (R <= -0.15 ? InpColLoss : InpColBE));
   string n = pfx + "L_" + key;
   if(ObjectFind(0, n) >= 0) ObjectDelete(0, n);
   ObjectCreate(0, n, OBJ_TREND, 0, t0, entry, t1, exitP);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, closed ? STYLE_SOLID : STYLE_DASH);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);

   string tn = pfx + "X_" + key;
   if(ObjectFind(0, tn) >= 0) ObjectDelete(0, tn);
   ObjectCreate(0, tn, OBJ_TEXT, 0, t1, exitP);
   ObjectSetString(0, tn, OBJPROP_TEXT, (closed ? "" : "open ") + StringFormat("%+.2fR", R));
   ObjectSetString(0, tn, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, tn, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, tn, OBJPROP_COLOR, c);
   ObjectSetInteger(0, tn, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, tn, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, tn, OBJPROP_HIDDEN, true);
   ObjectSetString(0, tn, OBJPROP_TOOLTIP, tip);
}

void ClearMarks(string pfx) { ObjectsDeleteAll(0, pfx); ChartRedraw(); }

//+------------------------------------------------------------------+
//| Panel                                                            |
//+------------------------------------------------------------------+
void PanelLabel(int idx, string text, color c)
{
   string n = PFX_P + "R" + IntegerToString(idx);
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 16);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 30 + idx * 16);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
}

void PanelButton(string name, string text, int x, int y, int w)
{
   string n = PFX_P + name;
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, n, OBJPROP_YSIZE, 22);
      ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'44,52,66');
      ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C'70,80,98');
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
}

string StatLine(SStats &s)
{
   return StringFormat("N:%d W:%d L:%d BE:%d  Win:%.0f%%", s.n, s.w, s.l, s.be, s.WinRate());
}
string StatLine2(SStats &s)
{
   return StringFormat("Net:%+.2fR PF:%.2f MaxDD:%.2fR", s.cum, s.PF(), s.dd);
}

void UpdatePanel()
{
   if(!g_draw || !InpShowPanel) return;
   string bg = PFX_P + "BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 8);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 22);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 318);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 238);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'70,80,98');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }
   datetime nowS = Now();
   datetime th = TehranTime(nowS);
   bool ok = TimeAllowed(nowS);
   string reason = g_reason;
   int b, s; int open = CountMine(b, s);
   double spPips = g_pip > 0 ? SpreadPriceNow() / g_pip : 0;
   color cTxt = C'210,216,226', cDim = C'130,140,155', cHead = C'255,213,79';

   PanelLabel(0, "FATHI SHADOW-FLIP  " + EnumToString(InpSignalTF), cHead);
   PanelLabel(1, "Tehran " + TimeToString(th, TIME_MINUTES) + "  | Server " + TimeToString(nowS, TIME_MINUTES), cTxt);
   PanelLabel(2, ok ? "Session: ACTIVE" : "Session: OFF (" + reason + ")", ok ? InpColWin : InpColLoss);
   PanelLabel(3, StringFormat("Spread %.1fp  Open %d/%d (B%d S%d)", spPips, open, InpMaxOpenTrades, b, s), cTxt);
   string rk = InpRiskMode == RISK_PERCENT ? StringFormat("%.2f%%", InpRiskPercent)
             : (InpRiskMode == RISK_MONEY ? StringFormat("$%.2f", InpRiskMoney) : StringFormat("%.2f lot", InpFixedLot));
   PanelLabel(4, "Risk " + rk + "  TP " + (InpTPRR > 0 ? StringFormat("%.1fR", InpTPRR) : "none") +
                 "  BE " + (InpBEEnable ? StringFormat("%.1fR", InpBETriggerR) : "off"), cDim);
   PanelLabel(5, "--- Live / Tester ---", cHead);
   PanelLabel(6, StatLine(g_live), cTxt);
   PanelLabel(7, StatLine2(g_live), g_live.cum >= 0 ? InpColWin : InpColLoss);
   PanelLabel(8, "--- History scan (" + IntegerToString(InpScanBars) + " bars) ---", cHead);
   if(g_scanDone)
   {
      PanelLabel(9, StatLine(g_scan), cTxt);
      PanelLabel(10, StatLine2(g_scan), g_scan.cum >= 0 ? InpColWin : InpColLoss);
   }
   else
   {
      PanelLabel(9, "not scanned", cDim);
      PanelLabel(10, "", cDim);
   }
   PanelButton("BTN_SCAN", "Rescan history", 16, 206, 140);
   PanelButton("BTN_CLR", "Clear marks", 164, 206, 140);
}

void RemovePanel() { ObjectsDeleteAll(0, PFX_P); }

//+------------------------------------------------------------------+
//| Position tracking / finalizing (stats + drawing)                 |
//+------------------------------------------------------------------+
void Track(ulong id)
{
   for(int i = 0; i < ArraySize(g_tracked); i++) if(g_tracked[i] == id) return;
   int n = ArraySize(g_tracked);
   ArrayResize(g_tracked, n + 1); ArrayResize(g_trackTry, n + 1);
   g_tracked[n] = id; g_trackTry[n] = 0;
}

void Untrack(int idx)
{
   int n = ArraySize(g_tracked);
   for(int i = idx; i < n - 1; i++) { g_tracked[i] = g_tracked[i + 1]; g_trackTry[i] = g_trackTry[i + 1]; }
   ArrayResize(g_tracked, n - 1); ArrayResize(g_trackTry, n - 1);
}

bool Finalize(ulong id)
{
   if(!HistorySelectByPosition(id)) return false;
   double total = 0, openP = 0, exitP = 0;
   datetime openT = 0, exitT = 0;
   bool isBuy = true, haveOut = false;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dt = HistoryDealGetTicket(i);
      if(dt == 0) continue;
      total += HistoryDealGetDouble(dt, DEAL_PROFIT) + HistoryDealGetDouble(dt, DEAL_COMMISSION)
             + HistoryDealGetDouble(dt, DEAL_SWAP) + HistoryDealGetDouble(dt, DEAL_FEE);
      long en = HistoryDealGetInteger(dt, DEAL_ENTRY);
      if(en == DEAL_ENTRY_IN)
      {
         openP = HistoryDealGetDouble(dt, DEAL_PRICE);
         openT = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         isBuy = (HistoryDealGetInteger(dt, DEAL_TYPE) == DEAL_TYPE_BUY);
      }
      else if(en == DEAL_ENTRY_OUT || en == DEAL_ENTRY_OUT_BY || en == DEAL_ENTRY_INOUT)
      {
         exitP = HistoryDealGetDouble(dt, DEAL_PRICE);
         exitT = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         haveOut = true;
      }
   }
   if(!haveOut || openT == 0) return false;
   double rm = GVGet(id, "RM");
   double R = rm > 0 ? total / rm : 0.0;
   double shadow = GVGet(id, "SH");
   g_live.Add(R);
   string key = IntegerToString((long)id);
   string tip = StringFormat("%s shadow %.1fp | %+.2fR | %+.2f", isBuy ? "BUY" : "SELL", shadow, R, total);
   if(g_draw && InpDrawTrades)
   {
      DrawArrow(PFX_T, key, isBuy, openT, openP, tip);
      DrawResult(PFX_T, key, openT, openP, exitT, exitP, R, true, tip);
   }
   if(InpVerbose) PrintFormat("Closed #%I64u %s  %+.2fR  %+.2f", id, isBuy ? "BUY" : "SELL", R, total);
   GVDel(id);
   return true;
}

void CheckClosed()
{
   for(int i = ArraySize(g_tracked) - 1; i >= 0; i--)
   {
      if(PositionSelectByTicket(g_tracked[i])) continue;   // still open
      if(Finalize(g_tracked[i])) { Untrack(i); }
      else if(++g_trackTry[i] > 50) Untrack(i);
   }
}

//+------------------------------------------------------------------+
//| Open a trade                                                     |
//+------------------------------------------------------------------+
bool TryOpen(bool buy, double barLow, double barHigh, double shadowPips, datetime barTime)
{
   datetime now = Now();
   if(!TimeAllowed(now)) return false;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return false;
   double spread = tk.ask - tk.bid;
   if(InpMaxSpreadPips > 0 && spread / g_pip > InpMaxSpreadPips) return false;

   int b, s; int open = CountMine(b, s);
   if(open >= InpMaxOpenTrades) return false;
   if(!InpAllowOpposite && ((buy && s > 0) || (!buy && b > 0))) return false;
   string why;
   if(DailyLimitHit(why)) return false;

   // from here the signal is consumed for this candle
   if(buy) g_buyCnt++; else g_sellCnt++;

   double buf = InpSLBufferPips * g_pip;
   double sl = buy ? barLow - buf : barHigh + buf + (InpSellAddSpread ? spread : 0.0);
   double entry = buy ? tk.ask : tk.bid;
   double md = MinStopDist();
   if(buy  && tk.bid - sl < md) sl = tk.bid - md;
   if(!buy && sl - tk.ask < md) sl = tk.ask + md;
   sl = NormalizeDouble(sl, _Digits);
   double risk = buy ? entry - sl : sl - entry;
   if(risk <= 0) return false;

   double tp = 0;
   if(InpTPRR > 0) tp = NormalizeDouble(buy ? entry + InpTPRR * risk : entry - InpTPRR * risk, _Digits);

   double riskMoney = 0;
   double lots = CalcLots(buy, entry, sl, riskMoney);
   if(lots <= 0) return false;

   bool ok = buy ? g_trade.Buy(lots, _Symbol, 0, sl, tp, InpComment)
                 : g_trade.Sell(lots, _Symbol, 0, sl, tp, InpComment);
   if(!ok)
   {
      PrintFormat("Order failed: %d %s", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
      return false;
   }
   ulong id = 0;
   ulong deal = g_trade.ResultDeal();
   if(deal > 0 && HistoryDealSelect(deal)) id = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
   if(id == 0) id = g_trade.ResultOrder();

   double openP = entry;
   if(PositionSelectByTicket(id)) openP = PositionGetDouble(POSITION_PRICE_OPEN);
   double realR = MathAbs(openP - sl);
   GVSet(id, "R", realR);
   GVSet(id, "RM", riskMoney);
   GVSet(id, "SH", shadowPips);
   Track(id);

   if(InpVerbose)
      PrintFormat("%s #%I64u lots=%.2f entry=%.*f SL=%.*f TP=%.*f shadow=%.1fp spread=%.1fp risk=%.2f Tehran=%s",
                  buy ? "BUY" : "SELL", id, lots, _Digits, openP, _Digits, sl, _Digits, tp,
                  shadowPips, spread / g_pip, riskMoney, TimeToString(TehranTime(now), TIME_MINUTES));
   if(g_draw && InpDrawTrades)
   {
      string key = IntegerToString((long)id);
      DrawArrow(PFX_T, key, buy, TimeCurrent(), openP, StringFormat("%s shadow %.1fp", buy ? "BUY" : "SELL", shadowPips));
      DrawDash(PFX_T, "SL", key, TimeCurrent(), sl, InpColLoss);
      if(tp > 0) DrawDash(PFX_T, "TP", key, TimeCurrent(), tp, InpColWin);
   }
   return true;
}

void CheckSignals()
{
   datetime bt = iTime(_Symbol, InpSignalTF, 0);
   if(bt == 0) return;
   double op = iOpen(_Symbol, InpSignalTF, 0);
   double hi = iHigh(_Symbol, InpSignalTF, 0);
   double lo = iLow(_Symbol, InpSignalTF, 0);
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double conf = InpFlipConfirmPips * g_pip;
   double maxDist = InpMaxEntryDistPips * g_pip;
   if(bt != g_buyBar)  { g_buyBar = bt;  g_buyCnt = 0; }
   if(bt != g_sellBar) { g_sellBar = bt; g_sellCnt = 0; }

   // BUY : shadow below the open, then price flips back above the open (red -> green)
   if(InpEnableBuy && g_buyCnt < InpMaxTradesPerCandle && tk.bid > op + conf)
   {
      double sh = (op - lo) / g_pip;
      bool inRange = (sh >= InpMinShadowPips - 1e-6 && sh <= InpMaxShadowPips + 1e-6);
      bool near = (InpMaxEntryDistPips <= 0) || (tk.bid - (op + conf) <= maxDist);
      if(inRange && near) TryOpen(true, lo, hi, sh, bt);
   }
   // SELL: shadow above the open, then price flips back below the open (green -> red)
   if(InpEnableSell && g_sellCnt < InpMaxTradesPerCandle && tk.bid < op - conf)
   {
      double sh = (hi - op) / g_pip;
      bool inRange = (sh >= InpMinShadowPips - 1e-6 && sh <= InpMaxShadowPips + 1e-6);
      bool near = (InpMaxEntryDistPips <= 0) || ((op - conf) - tk.bid <= maxDist);
      if(inRange && near) TryOpen(false, lo, hi, sh, bt);
   }
}

//+------------------------------------------------------------------+
//| Position management: partial, break-even, trailing               |
//+------------------------------------------------------------------+
void ManagePositions()
{
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double md = MinStopDist();
   double pt = _Point;
   double spread = tk.ask - tk.bid;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double vol = PositionGetDouble(POSITION_VOLUME);

      double R = GVGet(id, "R");
      if(R <= 0 && sl > 0) { double dd = buy ? open - sl : sl - open; if(dd > 0) R = dd; }
      if(R <= 0) continue;

      double profitDist = buy ? tk.bid - open : open - tk.ask;
      double rm = profitDist / R;

      // --- partial close
      if(InpPartialPct > 0 && rm >= InpPartialAtR && GVGet(id, "PD") == 0)
      {
         GVSet(id, "PD", 1);
         double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
         double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double pv = MathFloor(vol * InpPartialPct / 100.0 / step + 1e-9) * step;
         if(pv >= mn && vol - pv >= mn)
         {
            if(g_trade.PositionClosePartial(t, NormalizeDouble(pv, 2)) && InpVerbose)
               PrintFormat("Partial close #%I64u %.2f lots at %.2fR", id, pv, rm);
            if(!PositionSelectByTicket(t)) continue;
            sl = PositionGetDouble(POSITION_SL);
         }
      }

      double best = 0; bool have = false;

      // --- break-even
      if(InpBEEnable && rm >= InpBETriggerR)
      {
         double be = NormalizeDouble(buy ? open + InpBELockPips * g_pip : open - InpBELockPips * g_pip, _Digits);
         bool valid = buy ? (be < tk.bid - md) : (be > tk.ask + md);
         bool better = (sl == 0) || (buy ? be > sl + pt * 0.5 : be < sl - pt * 0.5);
         if(valid && better) { best = be; have = true; }
      }

      // --- trailing
      if(InpTrailMode != TRAIL_OFF && rm >= InpTrailStartR)
      {
         double cand = 0; bool cv = false;
         if(InpTrailMode == TRAIL_FIXED_PIPS)
         {
            cand = buy ? tk.bid - InpTrailDistPips * g_pip : tk.ask + InpTrailDistPips * g_pip;
            double stp = InpTrailStepPips * g_pip;
            cv = (sl == 0) || (buy ? cand > sl + stp : cand < sl - stp);
         }
         else
         {
            int n = MathMax(1, InpTrailCandles);
            if(buy)
            {
               int ix = iLowest(_Symbol, InpSignalTF, MODE_LOW, n, 1);
               if(ix >= 0) { cand = iLow(_Symbol, InpSignalTF, ix) - InpTrailBufferPips * g_pip; cv = (sl == 0 || cand > sl + pt * 0.5); }
            }
            else
            {
               int ix = iHighest(_Symbol, InpSignalTF, MODE_HIGH, n, 1);
               if(ix >= 0) { cand = iHigh(_Symbol, InpSignalTF, ix) + InpTrailBufferPips * g_pip + spread; cv = (sl == 0 || cand < sl - pt * 0.5); }
            }
         }
         cand = NormalizeDouble(cand, _Digits);
         if(cv && (buy ? cand < tk.bid - md : cand > tk.ask + md))
         {
            if(!have || (buy ? cand > best : cand < best)) { best = cand; have = true; }
         }
      }

      if(have)
      {
         if(g_trade.PositionModify(t, best, tp))
         {
            if(g_draw && InpDrawTrades) DrawDash(PFX_T, "TS", IntegerToString((long)id), TimeCurrent(), best, InpColBE);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| History scanner (M1 OHLC approximation)                          |
//+------------------------------------------------------------------+
double SpreadOf(const MqlRates &r)
{
   double s = (double)r.spread * _Point;
   if(s <= 0) s = InpFallbackSpreadPips * g_pip;
   return s;
}

// returns exit info; closed=false -> still open at end of data
void SimulateTrade(const MqlRates &r[], int n, int i, bool buy, double entry, double sl0, double risk,
                   datetime &tExit, double &exitPrice, double &Rtot, bool &closed)
{
   double tp = 0;
   if(InpTPRR > 0) tp = buy ? entry + InpTPRR * risk : entry - InpTPRR * risk;
   double cur = sl0, lock = InpBELockPips * g_pip;
   bool beDone = false, partDone = false;
   double rem = 1.0, banked = 0.0;
   closed = false; tExit = r[n - 1].time; exitPrice = r[n - 1].close; Rtot = 0;

   for(int j = i + 1; j < n; j++)
   {
      double sp = SpreadOf(r[j]);
      double hi = r[j].high, lo = r[j].low, op = r[j].open;
      double ex = 0; bool hit = false;
      if(buy)
      {
         if(op <= cur)                    { ex = op;  hit = true; }
         else if(lo <= cur)               { ex = cur; hit = true; }
         else if(tp > 0 && hi >= tp)      { ex = tp;  hit = true; }
      }
      else
      {
         if(op + sp >= cur)               { ex = op + sp; hit = true; }
         else if(hi + sp >= cur)          { ex = cur;     hit = true; }
         else if(tp > 0 && lo + sp <= tp) { ex = tp;      hit = true; }
      }
      if(hit)
      {
         double rx = buy ? (ex - entry) / risk : (entry - ex) / risk;
         Rtot = banked + rem * rx; tExit = r[j].time; exitPrice = ex; closed = true;
         return;
      }
      double fav = buy ? (hi - entry) / risk : (entry - (lo + sp)) / risk;
      if(InpPartialPct > 0 && !partDone && fav >= InpPartialAtR)
      { banked += InpPartialPct / 100.0 * InpPartialAtR; rem -= InpPartialPct / 100.0; partDone = true; }
      if(InpBEEnable && !beDone && fav >= InpBETriggerR)
      {
         double be = buy ? entry + lock : entry - lock;
         cur = buy ? MathMax(cur, be) : MathMin(cur, be);
         beDone = true;
      }
      if(InpTrailMode != TRAIL_OFF && fav >= InpTrailStartR)
      {
         double cand;
         if(InpTrailMode == TRAIL_FIXED_PIPS)
         {
            double stp = InpTrailStepPips * g_pip;
            if(buy) { cand = hi - InpTrailDistPips * g_pip;      if(cand > cur + stp) cur = cand; }
            else    { cand = lo + sp + InpTrailDistPips * g_pip; if(cand < cur - stp) cur = cand; }
         }
         else
         {
            int nn = MathMax(1, InpTrailCandles);
            if(j - nn + 1 >= 0)
            {
               if(buy)
               {
                  double m = r[j].low;
                  for(int k = j - nn + 1; k <= j; k++) m = MathMin(m, r[k].low);
                  cand = m - InpTrailBufferPips * g_pip; if(cand > cur) cur = cand;
               }
               else
               {
                  double m = r[j].high;
                  for(int k = j - nn + 1; k <= j; k++) m = MathMax(m, r[k].high);
                  cand = m + InpTrailBufferPips * g_pip + sp; if(cand < cur) cur = cand;
               }
            }
         }
      }
   }
   // not finished: mark-to-market at last close
   double last = r[n - 1].close;
   double rx = buy ? (last - entry) / risk : (entry - (last + SpreadOf(r[n - 1]))) / risk;
   Rtot = banked + rem * rx;
}

void ScanHistory()
{
   if(!g_draw) return;
   ClearMarks(PFX_S);
   g_scan.Reset();
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpSignalTF, 0, InpScanBars + 10, r);
   if(n < 50) { Print("Scan: not enough bars (", n, ")"); return; }

   int fh = INVALID_HANDLE;
   if(InpExportScanCSV)
   {
      fh = FileOpen("FathiShadowFlip_scan_" + _Symbol + ".csv", FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
      if(fh != INVALID_HANDLE)
         FileWrite(fh, "BarTimeServer", "BarTimeTehran", "Dir", "ShadowPips", "Entry", "SL", "ExitTime", "ExitPrice", "R", "Closed");
   }

   datetime exits[]; bool dirs[]; int acc = 0;
   double conf = InpFlipConfirmPips * g_pip;
   int drawn = 0;
   for(int i = 0; i < n - 1; i++)
   {
      double op = r[i].open, hi = r[i].high, lo = r[i].low, cl = r[i].close;
      bool buy; double sh;
      if(InpEnableBuy && cl > op + conf)        { buy = true;  sh = (op - lo) / g_pip; }
      else if(InpEnableSell && cl < op - conf)  { buy = false; sh = (hi - op) / g_pip; }
      else continue;
      if(sh < InpMinShadowPips - 1e-6 || sh > InpMaxShadowPips + 1e-6) continue;
      if(!TimeAllowed(r[i].time)) continue;
      double sp = SpreadOf(r[i]);
      if(InpMaxSpreadPips > 0 && sp / g_pip > InpMaxSpreadPips) continue;

      int openCnt = 0, oppCnt = 0;
      for(int k = 0; k < acc; k++) if(exits[k] > r[i].time) { openCnt++; if(dirs[k] != buy) oppCnt++; }
      if(openCnt >= InpMaxOpenTrades) continue;
      if(!InpAllowOpposite && oppCnt > 0) continue;

      double bidAt = buy ? op + conf : op - conf;
      double entry = buy ? bidAt + sp : bidAt;
      double sl = buy ? lo - InpSLBufferPips * g_pip : hi + InpSLBufferPips * g_pip + (InpSellAddSpread ? sp : 0.0);
      double risk = buy ? entry - sl : sl - entry;
      if(risk <= 0) continue;

      datetime tx; double px, R; bool closed;
      SimulateTrade(r, n, i, buy, entry, sl, risk, tx, px, R, closed);
      ArrayResize(exits, acc + 1); ArrayResize(dirs, acc + 1);
      exits[acc] = tx; dirs[acc] = buy; acc++;
      if(closed) g_scan.Add(R);

      string key = IntegerToString(drawn++);
      string tip = StringFormat("%s  shadow %.1fp  risk %.1fp  %+.2fR  Tehran %s", buy ? "BUY" : "SELL", sh, risk / g_pip, R,
                                TimeToString(TehranTime(r[i].time), TIME_DATE | TIME_MINUTES));
      DrawArrow(PFX_S, key, buy, r[i].time, entry, tip);
      DrawDash(PFX_S, "SL", key, r[i].time, sl, InpColLoss);
      DrawResult(PFX_S, key, r[i].time, entry, tx, px, R, closed, tip);
      if(fh != INVALID_HANDLE)
         FileWrite(fh, TimeToString(r[i].time, TIME_DATE | TIME_MINUTES), TimeToString(TehranTime(r[i].time), TIME_DATE | TIME_MINUTES),
                   buy ? "BUY" : "SELL", DoubleToString(sh, 1), DoubleToString(entry, _Digits), DoubleToString(sl, _Digits),
                   TimeToString(tx, TIME_DATE | TIME_MINUTES), DoubleToString(px, _Digits), DoubleToString(R, 2), closed ? "1" : "0");
   }
   if(fh != INVALID_HANDLE) FileClose(fh);
   g_scanDone = true;
   PrintFormat("Scan done: %d trades | win %.0f%% | net %+.2fR | PF %.2f | maxDD %.2fR (M1 OHLC approximation, SL-first on ambiguous bars)",
               g_scan.n, g_scan.WinRate(), g_scan.cum, g_scan.PF(), g_scan.dd);
   UpdatePanel();
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Close all on blocked time                                        |
//+------------------------------------------------------------------+
void CloseAllMine()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      g_trade.PositionClose(t);
   }
}

//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_draw = !g_tester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   g_pip = CalcPip();
   if(g_pip <= 0) { Print("Invalid pip size"); return INIT_FAILED; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippage);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && InpMaxOpenTrades > 1)
      Print("WARNING: account is not hedging - multiple simultaneous trades will merge into one position.");

   g_allow.on = InpUseAllowWindow; g_allow.s = ParseHM(InpAllowStart, 0); g_allow.e = ParseHM(InpAllowEnd, 1440);
   bool bo[4]; string bs[4], be[4];
   bo[0] = InpBlock1On; bs[0] = InpBlock1Start; be[0] = InpBlock1End;
   bo[1] = InpBlock2On; bs[1] = InpBlock2Start; be[1] = InpBlock2End;
   bo[2] = InpBlock3On; bs[2] = InpBlock3Start; be[2] = InpBlock3End;
   bo[3] = InpBlock4On; bs[3] = InpBlock4Start; be[3] = InpBlock4End;
   for(int i = 0; i < 4; i++) { g_blk[i].on = bo[i]; g_blk[i].s = ParseHM(bs[i], 0); g_blk[i].e = ParseHM(be[i], 0); }
   g_day[0] = InpTradeSun; g_day[1] = InpTradeMon; g_day[2] = InpTradeTue; g_day[3] = InpTradeWed;
   g_day[4] = InpTradeThu; g_day[5] = InpTradeFri; g_day[6] = InpTradeSat;

   g_live.Reset(); g_scan.Reset(); g_scanDone = false;
   ArrayResize(g_tracked, 0); ArrayResize(g_trackTry, 0);
   if(g_tester) GlobalVariablesDeleteAll("FSB_");

   // re-attach to positions opened before a restart
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         Track((ulong)PositionGetInteger(POSITION_IDENTIFIER));
   }

   EventSetTimer(1);
   PrintFormat("FathiShadowFlip started | %s | pip=%.5f | Tehran offset=%d min | tester=%s",
               _Symbol, g_pip, InpTehranOffsetMin, g_tester ? "yes" : "no");
   if(g_draw)
   {
      UpdatePanel();
      if(!g_tester && InpScanHistory) ScanHistory();
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_draw) RemovePanel();
   if(g_tester) GlobalVariablesDeleteAll("FSB_");
}

void OnTick()
{
   CheckClosed();
   ManagePositions();

   if(InpCloseOnBlocked && InpUseTimeFilter && !TimeAllowed(Now()))
   {
      int b, s;
      if(CountMine(b, s) > 0 && TimeCurrent() - g_lastBlockedClose > 5)
      { g_lastBlockedClose = TimeCurrent(); CloseAllMine(); }
   }
   CheckSignals();
}

void OnTimer()
{
   CheckClosed();
   if(g_draw) UpdatePanel();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam == PFX_P + "BTN_SCAN")
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      ScanHistory();
   }
   else if(sparam == PFX_P + "BTN_CLR")
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      ClearMarks(PFX_S); ClearMarks(PFX_T);
      g_scanDone = false; g_scan.Reset();
      UpdatePanel();
   }
}

double OnTester()
{
   // optimisation criterion: net R * profit factor, damped by few trades
   if(g_live.n < 10) return 0.0;
   return g_live.cum * MathMin(g_live.PF(), 5.0);
}
//+------------------------------------------------------------------+
