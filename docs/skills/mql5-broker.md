# Skill: MQL5 Multi-Broker Production Patterns (Exness & XM)

Read this entire file **before** creating or modifying any code in `mql5/`.

## 1. Core Rules

1. **Never hardcode symbol names.** Always use `_Symbol`. Exness and XM use account-specific suffixes (e.g., `XAUUSDm`, `XAUUSDc`, `EURUSD#`, `EURUSDmicro`).
2. **Always auto-detect `OrderFillingMode`** via `GetFillingMode(_Symbol)` to prevent `TRADE_RETCODE_INVALID_FILL` (Error `10030`).
3. **Always calculate and normalize lot size dynamically** via `NormalizeLot()` using broker `SYMBOL_VOLUME_STEP`, `SYMBOL_VOLUME_MIN`, `SYMBOL_VOLUME_MAX`, `SYMBOL_TRADE_TICK_VALUE`, and `SYMBOL_TRADE_TICK_SIZE`.
4. **Always validate SL/TP against `SYMBOL_TRADE_STOPS_LEVEL`** before sending any order to prevent `Invalid stops` (Error `10016`).
5. **Enforce `OnNewBar` + `MagicNumber` idempotency** and **`3000 ms` `WebRequest` timeout** with fail-safe `HOLD` (see [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md)).
6. **Never call long `Sleep()`** on the main EA thread.

## 2. Dynamic Filling Mode (`GetFillingMode`) — Prevent Error 10030

Exness and XM expose different filling modes across Standard, Zero, Raw, Ultra Low, and Micro accounts. Check the `SYMBOL_FILLING_MODE` bitmask directly:

```mql5
ENUM_ORDER_TYPE_FILLING GetFillingMode(const string symbol)
{
   long filling_mask = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);

   // Bitmask check: prefer FOK, then IOC, fallback to RETURN
   if((filling_mask & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;

   if((filling_mask & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;

   return ORDER_FILLING_RETURN;
}
```

Usage with `CTrade`:

```mql5
#include <Trade/Trade.mqh>

CTrade trade;
trade.SetExpertMagicNumber(InpMagicNumber);
trade.SetTypeFilling(GetFillingMode(_Symbol));
```

## 3. Dynamic Lot Sizing & Normalization (`NormalizeLot`)

Calculates lot size from account risk percentage (`risk_pct`, e.g., `1.0` = 1% risk) and stop-loss distance in price units (`sl_distance_price`), then snaps and clamps to the broker's exact step/min/max rules:

```mql5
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

double NormalizeLot(const string symbol, const double risk_pct, const double sl_distance_price)
{
   double vol_min   = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double vol_max   = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double vol_step  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   double tick_val  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double tick_size = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);

   if(vol_step <= 0.0 || tick_val <= 0.0 || tick_size <= 0.0 || sl_distance_price <= 0.0)
      return vol_min;

   double balance     = AccountInfoDouble(ACCOUNT_BALANCE);
   double risk_money  = balance * (risk_pct / 100.0);
   double loss_per_lot = (sl_distance_price / tick_size) * tick_val;

   if(loss_per_lot <= 0.0)
      return vol_min;

   double raw_lot = risk_money / loss_per_lot;

   // Round DOWN to nearest volume step so we never exceed target risk
   double stepped_lot = MathFloor(raw_lot / vol_step) * vol_step;
   double clamped_lot = MathMax(vol_min, MathMin(vol_max, stepped_lot));

   return NormalizeDouble(clamped_lot, GetVolumeDigits(vol_step));
}
```

### Broker-Specific Notes
- **Exness**: Gold (`XAUUSDm`) may use 2 or 3 digits; `tick_size`/`tick_value` handle this automatically.
- **XM**: Micro accounts use smaller `SYMBOL_TRADE_CONTRACT_SIZE` (e.g., 1,000 vs 100,000 for FX); using `tick_value`/`tick_size` stays accurate across both Standard and Micro accounts.

## 4. Stops Level Validation — Prevent Error 10016 (`Invalid stops`)

Brokers reject orders if `SL` or `TP` is closer to the live execution price than `SYMBOL_TRADE_STOPS_LEVEL * _Point`:

```mql5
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
      return false;

   // Ensure SL/TP are normalized to symbol digits
   if(sl > 0.0) sl = NormalizeDouble(sl, digits);
   if(tp > 0.0) tp = NormalizeDouble(tp, digits);

   if(order_type == ORDER_TYPE_BUY)
   {
      if(sl > 0.0 && (entry_price - sl) < min_dist)
      {
         PrintFormat("[BrokerAdapter] BUY SL too close (dist=%.5f < min=%.5f) for %s",
                     entry_price - sl, min_dist, symbol);
         return false;
      }
      if(tp > 0.0 && (tp - entry_price) < min_dist)
      {
         PrintFormat("[BrokerAdapter] BUY TP too close (dist=%.5f < min=%.5f) for %s",
                     tp - entry_price, min_dist, symbol);
         return false;
      }
   }
   else if(order_type == ORDER_TYPE_SELL)
   {
      if(sl > 0.0 && (sl - entry_price) < min_dist)
      {
         PrintFormat("[BrokerAdapter] SELL SL too close (dist=%.5f < min=%.5f) for %s",
                     sl - entry_price, min_dist, symbol);
         return false;
      }
      if(tp > 0.0 && (entry_price - tp) < min_dist)
      {
         PrintFormat("[BrokerAdapter] SELL TP too close (dist=%.5f < min=%.5f) for %s",
                     entry_price - tp, min_dist, symbol);
         return false;
      }
   }
   else
   {
      return false;
   }

   return true;
}
```

> Use `SymbolInfoDouble(_Symbol, SYMBOL_ASK)` as `entry_price` for `BUY`, and `SymbolInfoDouble(_Symbol, SYMBOL_BID)` for `SELL`. Remember that for `BUY`, SL is validated against **Bid** and for `SELL`, SL is validated against **Ask** on some strict brokers — consider adding a small buffer (e.g., spread) if Error `10016` occurs during volatile spreads.

## 5. `OnNewBar` & `MagicNumber` Idempotency Pattern

```mql5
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

int CountOpenPositions(const string symbol, const ulong magic_number)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == magic_number)
      {
         count++;
      }
   }
   return count;
}
```

## 6. `WebRequest` Configuration & Safe Pattern

### Manual MT5 Terminal Setup (Required)
In MetaTrader 5:
1. **Tools -> Options -> Expert Advisors**
2. Enable **Allow WebRequest for listed URL**
3. Add `http://127.0.0.1:8000`

### Safe POST Helper (`3000 ms` Timeout)

```mql5
bool PostJson(const string url, const string json_body, string &response_body, const int timeout_ms = 3000)
{
   char post_data[];
   char result_data[];
   string result_headers = "";
   string headers = "Content-Type: application/json\r\nAccept: application/json\r\n";

   int data_len = StringToCharArray(json_body, post_data, 0, WHOLE_ARRAY, CP_UTF8);
   if(data_len > 0)
      ArrayResize(post_data, data_len - 1); // Strip trailing null byte

   ResetLastError();
   int status = WebRequest("POST", url, headers, timeout_ms, post_data, result_data, result_headers);

   if(status == -1)
   {
      PrintFormat("[ApiClient] WebRequest failed. Error=%d URL=%s -> Fail-safe HOLD", GetLastError(), url);
      return false;
   }

   response_body = CharArrayToString(result_data, 0, WHOLE_ARRAY, CP_UTF8);
   if(status != 200)
   {
      PrintFormat("[ApiClient] Non-200 HTTP status=%d Body=%s -> Fail-safe HOLD", status, response_body);
      return false;
   }
   return true;
}
```

### Common Error Codes
- `10016` (`TRADE_RETCODE_INVALID_STOPS`): SL/TP violates `SYMBOL_TRADE_STOPS_LEVEL`.
- `10030` (`TRADE_RETCODE_INVALID_FILL`): Unsupported filling mode (use `GetFillingMode`).
- `4014` (`ERR_FUNCTION_NOT_ALLOWED`): Called in Strategy Tester (MT5 disables `WebRequest` in Tester).
- `4060` (`ERR_FUNCTION_NOT_CONFIRMED`): URL not whitelisted in MT5 Options.
- `5203` (`ERR_WEBREQUEST_REQUEST_FAILED`): Server down, connection refused, or timed out (`> 3000 ms`).

## 7. Verification Checklist (After Editing `mql5/`)

- [ ] No hardcoded symbol names (`_Symbol` used everywhere).
- [ ] `GetFillingMode(_Symbol)` checks `SYMBOL_FILLING_FOK` and `SYMBOL_FILLING_IOC` bitmasks.
- [ ] `NormalizeLot()` uses `SYMBOL_VOLUME_STEP`, `SYMBOL_VOLUME_MIN`, and `SYMBOL_VOLUME_MAX`.
- [ ] `ValidateAndNormalizeStops()` checks `SYMBOL_TRADE_STOPS_LEVEL` before sending SL/TP.
- [ ] `OnNewBar` and `MagicNumber` position checks prevent duplicate orders.
- [ ] `WebRequest` timeout is `3000 ms` and any error/low confidence (`< 0.65`) resolves to `HOLD`.
- [ ] No long `Sleep()` blocking the main EA thread.
