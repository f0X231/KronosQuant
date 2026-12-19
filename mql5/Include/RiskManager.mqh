//+------------------------------------------------------------------+
//|                                                  RiskManager.mqh |
//|           Dynamic risk % lot sizing & MagicNumber position guard |
//+------------------------------------------------------------------+
#ifndef __KRONOS_RISK_MANAGER_MQH__
#define __KRONOS_RISK_MANAGER_MQH__

//+------------------------------------------------------------------+
//| Determine decimal precision of SYMBOL_VOLUME_STEP                |
//+------------------------------------------------------------------+
int GetVolumeDigits(const double vol_step)
{
   int digits = 0;
   double step = vol_step;
   while(step < 1.0 && digits < 8)
   {
      step *= 10.0;
      digits++;
   }
   return digits;
}

//+------------------------------------------------------------------+
//| Compute risk-based lot size and normalize to broker constraints  |
//| Uses SYMBOL_VOLUME_STEP, SYMBOL_VOLUME_MIN, and SYMBOL_VOLUME_MAX|
//+------------------------------------------------------------------+
double NormalizeLot(const string symbol, const double risk_pct, const double sl_distance_price)
{
   double vol_min   = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double vol_max   = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double vol_step  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   double tick_val  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);

   if(vol_step <= 0.0 || tick_val <= 0.0 || tick_size <= 0.0 || sl_distance_price <= 0.0 || risk_pct <= 0.0)
   {
      PrintFormat("[RiskManager] Fallback to vol_min=%.4f for %s (invalid sizing inputs)", vol_min, symbol);
      return vol_min;
   }

   double balance      = AccountInfoDouble(ACCOUNT_BALANCE);
   double risk_money   = balance * (risk_pct / 100.0);
   double loss_per_lot = (sl_distance_price / tick_size) * tick_val;

   if(loss_per_lot <= 0.0)
      return vol_min;

   double raw_lot = risk_money / loss_per_lot;

   // Round DOWN to nearest volume step so actual risk never exceeds target %
   double stepped_lot = MathFloor(raw_lot / vol_step) * vol_step;
   double clamped_lot = MathMax(vol_min, MathMin(vol_max, stepped_lot));

   return NormalizeDouble(clamped_lot, GetVolumeDigits(vol_step));
}

//+------------------------------------------------------------------+
//| Count open positions matching both _Symbol and MagicNumber       |
//+------------------------------------------------------------------+
int CountOpenPositions(const string symbol, const ulong magic_number)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;

      if(PositionGetString(POSITION_SYMBOL) == symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == magic_number)
      {
         count++;
      }
   }
   return count;
}

#endif // __KRONOS_RISK_MANAGER_MQH__
//+------------------------------------------------------------------+
