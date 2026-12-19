//+------------------------------------------------------------------+
//|                                                BrokerAdapter.mqh |
//|                    Exness & XM multi-broker compatibility layer  |
//+------------------------------------------------------------------+
#ifndef __KRONOS_BROKER_ADAPTER_MQH__
#define __KRONOS_BROKER_ADAPTER_MQH__

//+------------------------------------------------------------------+
//| Dynamic broker symbol specifications                             |
//+------------------------------------------------------------------+
struct SymbolSpecs
{
   string symbol;
   int    digits;
   double point;
   double contract_size;
   double tick_value;
   double tick_size;
   double vol_min;
   double vol_max;
   double vol_step;
   long   stops_level;
};

//+------------------------------------------------------------------+
//| Load symbol specifications dynamically (never hardcode values)   |
//+------------------------------------------------------------------+
bool LoadSymbolSpecs(const string symbol, SymbolSpecs &specs)
{
   specs.symbol = symbol;
   if(!SymbolInfoInteger(symbol, SYMBOL_DIGITS, specs.digits)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_POINT, specs.point)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_TRADE_CONTRACT_SIZE, specs.contract_size)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE, specs.tick_value)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE, specs.tick_size)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN, specs.vol_min)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX, specs.vol_max)) return false;
   if(!SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP, specs.vol_step)) return false;
   if(!SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL, specs.stops_level)) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Normalize price to symbol digits                                 |
//+------------------------------------------------------------------+
double NormalizePrice(const string symbol, const double price)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return NormalizeDouble(price, digits);
}

//+------------------------------------------------------------------+
//| Auto-detect supported OrderFillingMode to prevent Error 10030    |
//| Checks bitmask flags for Exness & XM account variants.           |
//+------------------------------------------------------------------+
ENUM_ORDER_TYPE_FILLING GetFillingMode(const string symbol)
{
   long filling_mask = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);

   if((filling_mask & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;

   if((filling_mask & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;

   return ORDER_FILLING_RETURN;
}

//+------------------------------------------------------------------+
//| Validate and normalize SL/TP against SYMBOL_TRADE_STOPS_LEVEL    |
//| Prevents Error 10016 (TRADE_RETCODE_INVALID_STOPS).              |
//+------------------------------------------------------------------+
bool ValidateAndNormalizeStops(
   const string symbol,
   const ENUM_ORDER_TYPE order_type,
   const double entry_price,
   double &sl,
   double &tp
)
{
   int    digits      = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double point       = SymbolInfoDouble(symbol, SYMBOL_POINT);
   long   stops_level = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist    = stops_level * point;

   if(point <= 0.0)
   {
      PrintFormat("[BrokerAdapter] Invalid point value for %s", symbol);
      return false;
   }

   if(sl > 0.0) sl = NormalizeDouble(sl, digits);
   if(tp > 0.0) tp = NormalizeDouble(tp, digits);

   if(order_type == ORDER_TYPE_BUY)
   {
      double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
      if(sl > 0.0 && (bid - sl) < min_dist)
      {
         PrintFormat("[BrokerAdapter] BUY SL too close (dist=%.5f < min=%.5f) for %s",
                     bid - sl, min_dist, symbol);
         return false;
      }
      if(tp > 0.0 && (tp - entry_price) < min_dist)
      {
         PrintFormat("[BrokerAdapter] BUY TP too close (dist=%.5f < min=%.5f) for %s",
                     tp - entry_price, min_dist, symbol);
         return false;
      }
      if(sl >= entry_price)
      {
         PrintFormat("[BrokerAdapter] Invalid BUY SL (sl=%.5f >= entry=%.5f) for %s",
                     sl, entry_price, symbol);
         return false;
      }
      if(tp > 0.0 && tp <= entry_price)
      {
         PrintFormat("[BrokerAdapter] Invalid BUY TP (tp=%.5f <= entry=%.5f) for %s",
                     tp, entry_price, symbol);
         return false;
      }
   }
   else if(order_type == ORDER_TYPE_SELL)
   {
      double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
      if(sl > 0.0 && (sl - ask) < min_dist)
      {
         PrintFormat("[BrokerAdapter] SELL SL too close (dist=%.5f < min=%.5f) for %s",
                     sl - ask, min_dist, symbol);
         return false;
      }
      if(tp > 0.0 && (entry_price - tp) < min_dist)
      {
         PrintFormat("[BrokerAdapter] SELL TP too close (dist=%.5f < min=%.5f) for %s",
                     entry_price - tp, min_dist, symbol);
         return false;
      }
      if(sl <= entry_price)
      {
         PrintFormat("[BrokerAdapter] Invalid SELL SL (sl=%.5f <= entry=%.5f) for %s",
                     sl, entry_price, symbol);
         return false;
      }
      if(tp > 0.0 && tp >= entry_price)
      {
         PrintFormat("[BrokerAdapter] Invalid SELL TP (tp=%.5f >= entry=%.5f) for %s",
                     tp, entry_price, symbol);
         return false;
      }
   }
   else
   {
      PrintFormat("[BrokerAdapter] Unsupported order type=%d", (int)order_type);
      return false;
   }

   return true;
}

//+------------------------------------------------------------------+
//| Convert ENUM_TIMEFRAMES to strict API timeframe string           |
//+------------------------------------------------------------------+
string TimeframeToApiString(const ENUM_TIMEFRAMES tf)
{
   switch(tf)
   {
      case PERIOD_M1:  return "M1";
      case PERIOD_M5:  return "M5";
      case PERIOD_M15: return "M15";
      case PERIOD_M30: return "M30";
      case PERIOD_H1:  return "H1";
      case PERIOD_H4:  return "H4";
      case PERIOD_D1:  return "D1";
      default:         return "";
   }
}

#endif // __KRONOS_BROKER_ADAPTER_MQH__
//+------------------------------------------------------------------+
