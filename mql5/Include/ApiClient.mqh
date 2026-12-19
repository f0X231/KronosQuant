//+------------------------------------------------------------------+
//|                                                    ApiClient.mqh |
//|     WebRequest HTTP client & strict JSON codec (3000ms timeout)  |
//+------------------------------------------------------------------+
#ifndef __KRONOS_API_CLIENT_MQH__
#define __KRONOS_API_CLIENT_MQH__

#include "BrokerAdapter.mqh"

#define KRONOS_MAX_CONTEXT         2048
#define KRONOS_DEFAULT_TIMEOUT_MS  3000
#define KRONOS_DEFAULT_MIN_CONF    0.65

//+------------------------------------------------------------------+
//| Strict JSON response structure (matches docs/ARCHITECTURE.md)    |
//+------------------------------------------------------------------+
struct KronosSignal
{
   string action;      // "BUY", "SELL", or "HOLD"
   double sl;          // Stop Loss price (0.0 for HOLD)
   double tp;          // Take Profit price (0.0 for HOLD)
   double confidence;  // Normalized score in [0.0, 1.0]
};

//+------------------------------------------------------------------+
//| Reset signal to fail-safe HOLD default                           |
//+------------------------------------------------------------------+
void ResetSignalToHold(KronosSignal &sig)
{
   sig.action     = "HOLD";
   sig.sl         = 0.0;
   sig.tp         = 0.0;
   sig.confidence = 0.0;
}

//+------------------------------------------------------------------+
//| Format datetime as ISO-8601 UTC string (YYYY-MM-DDTHH:MM:SSZ)    |
//+------------------------------------------------------------------+
string FormatIsoUtc(const datetime t)
{
   MqlDateTime dt;
   TimeToStruct(t, dt);
   return StringFormat("%04d-%02d-%02dT%02d:%02d:%02dZ",
                       dt.year, dt.mon, dt.day,
                       dt.hour, dt.min, dt.sec);
}

//+------------------------------------------------------------------+
//| Minimal JSON string escaper                                      |
//+------------------------------------------------------------------+
string JsonEscape(const string s)
{
   string out = s;
   StringReplace(out, "\\", "\\\\");
   StringReplace(out, "\"", "\\\"");
   return out;
}

//+------------------------------------------------------------------+
//| Build strict POST /predict JSON body from closed MT5 candles     |
//| Copies start_pos=1 (excludes forming candle index 0) and sorts   |
//| oldest -> newest to match docs/ARCHITECTURE.md.                  |
//+------------------------------------------------------------------+
bool BuildPredictRequestJson(
   const string symbol,
   const ENUM_TIMEFRAMES timeframe,
   const int lookback,
   string &json_out
)
{
   string tf_str = TimeframeToApiString(timeframe);
   if(tf_str == "")
   {
      PrintFormat("[ApiClient] Unsupported chart timeframe=%d", (int)timeframe);
      return false;
   }

   int clamped_lookback = MathMax(1, MathMin(lookback, KRONOS_MAX_CONTEXT));
   MqlRates rates[];
   ArraySetAsSeries(rates, false); // oldest -> newest

   int copied = CopyRates(symbol, timeframe, 1, clamped_lookback, rates);
   if(copied <= 0)
   {
      PrintFormat("[ApiClient] CopyRates failed for %s (%s). Error=%d",
                  symbol, tf_str, GetLastError());
      return false;
   }

   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(digits < 0) digits = 5;

   string body = "{\"symbol\":\"" + JsonEscape(symbol) +
                 "\",\"timeframe\":\"" + tf_str +
                 "\",\"candles\":[";

   for(int i = 0; i < copied; i++)
   {
      if(i > 0) body += ",";

      double vol = (rates[i].real_volume > 0) ? (double)rates[i].real_volume : (double)rates[i].tick_volume;
      if(vol < 0.0) vol = 0.0;

      body += "{\"timestamp\":\"" + FormatIsoUtc(rates[i].time) +
              "\",\"open\":" + DoubleToString(rates[i].open, digits) +
              ",\"high\":" + DoubleToString(rates[i].high, digits) +
              ",\"low\":" + DoubleToString(rates[i].low, digits) +
              ",\"close\":" + DoubleToString(rates[i].close, digits) +
              ",\"volume\":" + DoubleToString(vol, 2) + "}";
   }

   body += "]}";
   json_out = body;
   return true;
}

//+------------------------------------------------------------------+
//| Extract a string field value from a flat JSON object             |
//+------------------------------------------------------------------+
bool ExtractJsonString(const string json, const string key, string &value_out)
{
   string pattern = "\"" + key + "\"";
   int key_pos = StringFind(json, pattern);
   if(key_pos < 0) return false;

   int colon_pos = StringFind(json, ":", key_pos + StringLen(pattern));
   if(colon_pos < 0) return false;

   int len = StringLen(json);
   int pos = colon_pos + 1;
   while(pos < len)
   {
      ushort ch = StringGetCharacter(json, pos);
      if(ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n')
         pos++;
      else
         break;
   }

   if(pos >= len || StringGetCharacter(json, pos) != '"')
      return false;

   int start = pos + 1;
   int end = StringFind(json, "\"", start);
   if(end < 0) return false;

   value_out = StringSubstr(json, start, end - start);
   return true;
}

//+------------------------------------------------------------------+
//| Extract a numeric field value from a flat JSON object            |
//+------------------------------------------------------------------+
bool ExtractJsonDouble(const string json, const string key, double &value_out)
{
   string pattern = "\"" + key + "\"";
   int key_pos = StringFind(json, pattern);
   if(key_pos < 0) return false;

   int colon_pos = StringFind(json, ":", key_pos + StringLen(pattern));
   if(colon_pos < 0) return false;

   int len = StringLen(json);
   int pos = colon_pos + 1;
   while(pos < len)
   {
      ushort ch = StringGetCharacter(json, pos);
      if(ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n')
         pos++;
      else
         break;
   }

   int start = pos;
   bool has_digit = false;
   while(pos < len)
   {
      ushort ch = StringGetCharacter(json, pos);
      if((ch >= '0' && ch <= '9'))
      {
         has_digit = true;
         pos++;
      }
      else if(ch == '.' || ch == '-' || ch == '+' || ch == 'e' || ch == 'E')
      {
         pos++;
      }
      else
      {
         break;
      }
   }

   if(!has_digit) return false;

   string num_str = StringSubstr(json, start, pos - start);
   value_out = StringToDouble(num_str);
   return MathIsValidNumber(value_out);
}

//+------------------------------------------------------------------+
//| Parse strict response JSON: {action, sl, tp, confidence}         |
//+------------------------------------------------------------------+
bool ParsePredictResponse(const string json, KronosSignal &sig)
{
   ResetSignalToHold(sig);

   string action = "";
   double sl = 0.0, tp = 0.0, confidence = 0.0;

   if(!ExtractJsonString(json, "action", action)) return false;
   if(!ExtractJsonDouble(json, "sl", sl)) return false;
   if(!ExtractJsonDouble(json, "tp", tp)) return false;
   if(!ExtractJsonDouble(json, "confidence", confidence)) return false;

   StringToUpper(action);
   if(action != "BUY" && action != "SELL" && action != "HOLD")
      return false;

   if(sl < 0.0 || tp < 0.0 || confidence < 0.0 || confidence > 1.0)
      return false;

   sig.action     = action;
   sig.sl         = sl;
   sig.tp         = tp;
   sig.confidence = confidence;
   return true;
}

//+------------------------------------------------------------------+
//| Send HTTP POST JSON via WebRequest (strict 3000ms default)       |
//+------------------------------------------------------------------+
bool PostJson(
   const string url,
   const string json_body,
   string &response_body,
   const int timeout_ms = KRONOS_DEFAULT_TIMEOUT_MS
)
{
   char post_data[];
   char result_data[];
   string result_headers = "";
   string headers = "Content-Type: application/json\r\nAccept: application/json\r\n";

   int data_len = StringToCharArray(json_body, post_data, 0, WHOLE_ARRAY, CP_UTF8);
   if(data_len <= 0)
   {
      Print("[ApiClient] Failed to encode JSON body to UTF-8");
      return false;
   }
   ArrayResize(post_data, data_len - 1); // Strip trailing null terminator

   ResetLastError();
   int status = WebRequest("POST", url, headers, timeout_ms, post_data, result_data, result_headers);

   if(status == -1)
   {
      PrintFormat("[ApiClient] WebRequest failed. Error=%d URL=%s -> Fail-safe HOLD",
                  GetLastError(), url);
      return false;
   }

   response_body = CharArrayToString(result_data, 0, WHOLE_ARRAY, CP_UTF8);
   if(status != 200)
   {
      PrintFormat("[ApiClient] Non-200 HTTP status=%d Body=%s -> Fail-safe HOLD",
                  status, response_body);
      return false;
   }

   return true;
}

//+------------------------------------------------------------------+
//| Full request/response cycle with mandatory fail-safe HOLD        |
//+------------------------------------------------------------------+
bool FetchKronosSignal(
   const string api_url,
   const string symbol,
   const ENUM_TIMEFRAMES timeframe,
   const int lookback,
   const double min_confidence,
   const int timeout_ms,
   KronosSignal &out_signal
)
{
   ResetSignalToHold(out_signal);

   string request_json = "";
   if(!BuildPredictRequestJson(symbol, timeframe, lookback, request_json))
      return false;

   string response_json = "";
   if(!PostJson(api_url, request_json, response_json, timeout_ms))
      return false;

   KronosSignal parsed;
   if(!ParsePredictResponse(response_json, parsed))
   {
      PrintFormat("[ApiClient] Failed to parse response JSON: %s -> Fail-safe HOLD", response_json);
      return false;
   }

   if(parsed.confidence < min_confidence)
   {
      PrintFormat("[ApiClient] Confidence %.4f < min %.4f (%s) -> Fail-safe HOLD",
                  parsed.confidence, min_confidence, parsed.action);
      ResetSignalToHold(out_signal);
      out_signal.confidence = parsed.confidence;
      return true;
   }

   out_signal = parsed;
   return true;
}

#endif // __KRONOS_API_CLIENT_MQH__
//+------------------------------------------------------------------+
