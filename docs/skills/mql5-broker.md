# Skill: MQL5 Multi-Broker Compatibility (Exness & XM)

Read this entire file **before** creating or modifying any code in `mql5/`.

## 1. Core Rules

1. **Never hardcode symbol names.** Always use `_Symbol` (or `Symbol()`). Exness and XM use account-specific suffixes/prefixes (e.g., `XAUUSDm`, `XAUUSDc`, `EURUSD#`, `EURUSDmicro`).
2. **Always auto-detect `OrderFillingMode`.** Sending an unsupported filling mode causes `TRADE_RETCODE_INVALID_FILL` (Error `10030`).
3. **Never hardcode `Digits`, `Point`, `ContractSize`, or lot step/limits.** Query broker specifications dynamically via `SymbolInfoInteger` / `SymbolInfoDouble`.
4. **Normalize every price and volume** before calling `OrderSend` / `CTrade`.
5. **Fail safe on `WebRequest` errors.** Any HTTP error, timeout, or malformed JSON response must resolve to `HOLD` (no trade executed).
6. **Follow the strict JSON contract** in [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md) (`symbol`, `timeframe`, `candles[]` -> `action`, `sl`, `tp`, `confidence`).

## 2. Dynamic Symbol Usage (`_Symbol`)

- Always pass `_Symbol` in:
  - JSON request `"symbol"` field
  - `CopyRates(_Symbol, _Period, 1, lookback, rates)`
  - `SymbolInfoDouble(_Symbol, ...)` / `SymbolInfoInteger(_Symbol, ...)`
  - Order execution (`trade.Buy(...)`, `trade.Sell(...)`)
- If normalizing symbol names for logging, never mutate the value sent to broker trade calls.

## 3. Auto-Detecting `OrderFillingMode` (Prevent Error 10030)

Exness and XM differ across account types (Standard, Zero, Raw, Ultra Low, Micro) regarding supported filling modes (`FOK`, `IOC`, `RETURN`). Query `SYMBOL_FILLING_MODE` bitflags dynamically:

```mql5
ENUM_ORDER_TYPE_FILLING ResolveFillingMode(const string symbol)
{
   long filling_flags = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);

   if((filling_flags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;

   if((filling_flags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;

   return ORDER_FILLING_RETURN;
}
```

Apply it to `CTrade` before sending any order (or on `OnInit()` and re-check on error):

```mql5
#include <Trade/Trade.mqh>

CTrade trade;
trade.SetTypeFilling(ResolveFillingMode(_Symbol));
// Or let CTrade query dynamically on each request:
// trade.SetTypeFillingBySymbol(_Symbol);
```

> Note: Check `SYMBOL_TRADE_EXECUTION_MODE` as well if implementing fallback retry logic, and always inspect `trade.ResultRetcode()`.

## 4. Dynamic Contract Size, Digits, Volume & Stops Level

```mql5
struct SymbolSpecs
{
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

bool LoadSymbolSpecs(const string symbol, SymbolSpecs &specs)
{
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

double NormalizePrice(const string symbol, const double price)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return NormalizeDouble(price, digits);
}

double NormalizeVolume(const string symbol, double volume)
{
   double vol_min  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double vol_max  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double vol_step = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);

   if(vol_step <= 0.0) return vol_min;

   volume = MathFloor(volume / vol_step) * vol_step;
   volume = MathMax(vol_min, MathMin(vol_max, volume));
   return NormalizeDouble(volume, 2); // Refine decimals from vol_step if needed
}
```

### Gold / Indices / Micro Account Caveats
- On **Exness**, gold may be 2 or 3 digits (`XAUUSDm`).
- On **XM**, micro accounts may have smaller `SYMBOL_TRADE_CONTRACT_SIZE` (e.g., 1,000 vs 100,000 for FX).
- Always validate that `sl` and `tp` respect `SYMBOL_TRADE_STOPS_LEVEL * _Point` before calling `OrderSend`.

## 5. `WebRequest` Configuration & Pattern

### Manual MT5 Terminal Setup (Required)
In MetaTrader 5:
1. Go to **Tools -> Options -> Expert Advisors**.
2. Check **Allow WebRequest for listed URL**.
3. Add: `http://127.0.0.1:8000` (exact scheme, host, and port).

### Safe `WebRequest` Pattern

```mql5
bool PostJson(const string url, const string json_body, string &response_body, const int timeout_ms = 10000)
{
   char post_data[];
   char result_data[];
   string result_headers = "";
   string headers = "Content-Type: application/json\r\nAccept: application/json\r\n";

   int data_len = StringToCharArray(json_body, post_data, 0, WHOLE_ARRAY, CP_UTF8);
   if(data_len > 0)
      ArrayResize(post_data, data_len - 1); // Remove trailing null terminator

   ResetLastError();
   int status = WebRequest("POST", url, headers, timeout_ms, post_data, result_data, result_headers);

   if(status == -1)
   {
      int err = GetLastError();
      PrintFormat("[ApiClient] WebRequest failed. Error=%d (check MT5 WebRequest URL whitelist for %s)", err, url);
      return false;
   }

   response_body = CharArrayToString(result_data, 0, WHOLE_ARRAY, CP_UTF8);

   if(status != 200)
   {
      PrintFormat("[ApiClient] Non-200 HTTP status=%d Body=%s", status, response_body);
      return false;
   }

   return true;
}
```

### Common `WebRequest` Error Codes
- `4014` (`ERR_FUNCTION_NOT_ALLOWED`): Called from Strategy Tester or unauthorized context. Note: MT5 Strategy Tester does **not** allow `WebRequest`.
- `4060` (`ERR_FUNCTION_NOT_CONFIRMED`): URL is not whitelisted in MT5 Options.
- `5203` (`ERR_WEBREQUEST_REQUEST_FAILED`): FastAPI server is not running or connection refused/timed out.

### Candle Ordering Reminder
- `CopyRates(_Symbol, _Period, 1, lookback, rates)` skips index `0` (the still-forming candle).
- Use `ArraySetAsSeries(rates, false)` so `rates[0]` is the **oldest** bar and `rates[n-1]` is the **newest closed** bar, matching `docs/ARCHITECTURE.md`.
- Format timestamps as ISO-8601 UTC (`YYYY-MM-DDTHH:MM:SSZ`).

## 6. Verification Checklist (After Editing `mql5/`)

- [ ] No hardcoded symbol names anywhere (`_Symbol` used consistently).
- [ ] Filling mode resolved dynamically (no hardcoded `ORDER_FILLING_FOK` or `ORDER_FILLING_IOC`).
- [ ] `ContractSize`, `Digits`, `Point`, `VolumeMin/Max/Step`, and `StopsLevel` fetched dynamically.
- [ ] Request JSON fields exactly match `docs/ARCHITECTURE.md`.
- [ ] Response parser fails safe to `HOLD` on any error or missing field.
- [ ] No trailing `\0` byte included in `WebRequest` POST body.
