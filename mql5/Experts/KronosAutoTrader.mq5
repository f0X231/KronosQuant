//+------------------------------------------------------------------+
//|                                            KronosAutoTrader.mq5  |
//|        Kronos-mini MT5 Expert Advisor (Exness & XM compatible)   |
//+------------------------------------------------------------------+
#property copyright "KronosQuant"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>
#include "../Include/BrokerAdapter.mqh"
#include "../Include/RiskManager.mqh"
#include "../Include/ApiClient.mqh"

//--- Configurable inputs
input string ApiUrl           = "http://127.0.0.1:8000/predict"; // FastAPI /predict endpoint
input int    LookbackBars     = 400;                             // Closed bars sent (1..2048)
input double RiskPercent      = 1.0;                             // Account risk % per trade
input double MinConfidence    = 0.65;                            // Min confidence (< threshold => HOLD)
input ulong  MagicNumber      = 202601;                          // Unique EA MagicNumber
input int    MaxOpenPositions = 1;                               // Max concurrent positions (_Symbol + Magic)
input int    RequestTimeoutMs = 3000;                            // WebRequest timeout (ms)
input ulong  SlippagePoints   = 20;                              // Max execution deviation (points)

//--- Global state
CTrade g_trade;

//+------------------------------------------------------------------+
//| Idempotency gate: returns true strictly once per newly closed bar|
//+------------------------------------------------------------------+
bool IsNewBar(const string symbol, const ENUM_TIMEFRAMES timeframe)
{
   static datetime last_bar_time = 0;
   datetime current_bar_time = iTime(symbol, timeframe, 0);

   if(current_bar_time == 0)
      return false;

   if(current_bar_time != last_bar_time)
   {
      last_bar_time = current_bar_time;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   if(LookbackBars < 1 || LookbackBars > KRONOS_MAX_CONTEXT)
   {
      PrintFormat("[KronosEA] Invalid LookbackBars=%d (must be 1..%d)", LookbackBars, KRONOS_MAX_CONTEXT);
      return INIT_PARAMETERS_INCORRECT;
   }

   if(TimeframeToApiString(_Period) == "")
   {
      PrintFormat("[KronosEA] Unsupported chart timeframe=%d. Use M1/M5/M15/M30/H1/H4/D1.", (int)_Period);
      return INIT_PARAMETERS_INCORRECT;
   }

   SymbolSpecs specs;
   if(!LoadSymbolSpecs(_Symbol, specs))
   {
      PrintFormat("[KronosEA] Failed to load symbol specs for %s", _Symbol);
      return INIT_FAILED;
   }

   ENUM_ORDER_TYPE_FILLING filling = GetFillingMode(_Symbol);
   g_trade.SetExpertMagicNumber(MagicNumber);
   g_trade.SetDeviationInPoints(SlippagePoints);
   g_trade.SetTypeFilling(filling);

   PrintFormat("[KronosEA] Initialized on %s (%s) | Digits=%d Point=%.6f Contract=%.2f Filling=%d Magic=%I64u Timeout=%dms",
               _Symbol, TimeframeToApiString(_Period),
               specs.digits, specs.point, specs.contract_size,
               (int)filling, MagicNumber, RequestTimeoutMs);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // 1. Evaluate strictly once per closed candle (Idempotency)
   if(!IsNewBar(_Symbol, _Period))
      return;

   // 2. Enforce MagicNumber position limit per _Symbol
   int open_count = CountOpenPositions(_Symbol, MagicNumber);
   if(open_count >= MaxOpenPositions)
   {
      PrintFormat("[KronosEA] %s open positions=%d >= max=%d (Magic=%I64u). Skipping bar.",
                  _Symbol, open_count, MaxOpenPositions, MagicNumber);
      return;
   }

   // 3. Request Kronos-mini forecast (fail-safe defaults to HOLD)
   KronosSignal sig;
   uint start_ms = GetTickCount();
   bool ok = FetchKronosSignal(
      ApiUrl,
      _Symbol,
      _Period,
      LookbackBars,
      MinConfidence,
      RequestTimeoutMs,
      sig
   );
   uint elapsed_ms = GetTickCount() - start_ms;

   if(!ok)
   {
      PrintFormat("[KronosEA] Signal fetch failed in %u ms -> HOLD", elapsed_ms);
      return;
   }

   PrintFormat("[KronosEA] Signal received in %u ms | action=%s sl=%.5f tp=%.5f confidence=%.4f",
               elapsed_ms, sig.action, sig.sl, sig.tp, sig.confidence);

   if(sig.action == "HOLD")
      return;

   // 4. Refresh filling mode and validate SL/TP against SYMBOL_TRADE_STOPS_LEVEL
   g_trade.SetTypeFilling(GetFillingMode(_Symbol));

   ENUM_ORDER_TYPE order_type;
   double entry_price = 0.0;

   if(sig.action == "BUY")
   {
      order_type  = ORDER_TYPE_BUY;
      entry_price = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   }
   else if(sig.action == "SELL")
   {
      order_type  = ORDER_TYPE_SELL;
      entry_price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   }
   else
   {
      return;
   }

   double sl = sig.sl;
   double tp = sig.tp;
   if(!ValidateAndNormalizeStops(_Symbol, order_type, entry_price, sl, tp))
   {
      PrintFormat("[KronosEA] %s order aborted due to invalid stops (entry=%.5f sl=%.5f tp=%.5f)",
                  sig.action, entry_price, sl, tp);
      return;
   }

   // 5. Compute dynamic risk-based normalized lot size
   double sl_dist = MathAbs(entry_price - sl);
   double lot = NormalizeLot(_Symbol, RiskPercent, sl_dist);
   if(lot <= 0.0)
   {
      PrintFormat("[KronosEA] Calculated lot=%.4f invalid for %s. Aborting.", lot, _Symbol);
      return;
   }

   // 6. Execute order using _Symbol and MagicNumber
   string comment = StringFormat("Kronos %.2f", sig.confidence);
   bool sent = false;

   if(order_type == ORDER_TYPE_BUY)
      sent = g_trade.Buy(lot, _Symbol, 0.0, sl, tp, comment);
   else
      sent = g_trade.Sell(lot, _Symbol, 0.0, sl, tp, comment);

   if(sent && (g_trade.ResultRetcode() == TRADE_RETCODE_DONE || g_trade.ResultRetcode() == TRADE_RETCODE_PLACED))
   {
      PrintFormat("[KronosEA] %s ORDER OK | %s lot=%.4f entry=%.5f sl=%.5f tp=%.5f ticket=%I64u retcode=%u",
                  sig.action, _Symbol, lot, g_trade.ResultPrice(), sl, tp,
                  g_trade.ResultOrder(), g_trade.ResultRetcode());
   }
   else
   {
      PrintFormat("[KronosEA] %s ORDER FAILED | %s lot=%.4f retcode=%u (%s)",
                  sig.action, _Symbol, lot, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
   }
}
//+------------------------------------------------------------------+
