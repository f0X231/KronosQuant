# Architecture, API Contract & Safety Guardrails — `kronos-mt5-autotrader`

This document is the **single source of truth** for the system data flow, safety guardrails, and the JSON API contract between the MT5 Expert Advisor (`mql5/`) and the Python FastAPI server (`brain/`).

> **Strict Rule**: Do not rename, remove, or change the type of any field in the schemas below without updating `docs/ARCHITECTURE.md`, `brain/schemas.py`, `mql5/Include/ApiClient.mqh`, and `docs/PROGRESS.md` (`[Decision Log]`) together.

## 1. End-to-End Data Flow

1. **MT5 `OnNewBar` Detection**: On each tick, `KronosAutoTrader.mq5` compares `iTime(_Symbol, _Period, 0)` against the last processed bar time. Everything below runs **strictly once per newly closed candle**.
2. **Existing Position Check (Idempotency)**: Before calling FastAPI or placing any trade, the EA checks open positions matching both `_Symbol` and `InpMagicNumber`.
3. **Collect Historical OHLCV**: Copy up to `max_context` (max `2048`) **closed** candles via `CopyRates(_Symbol, _Period, 1, lookback, rates)` ordered oldest -> newest (`ArraySetAsSeries(rates, false)`).
4. **HTTP POST Request**: `ApiClient.mqh` sends JSON via `WebRequest("POST", ...)` to `http://127.0.0.1:8000/predict` with a strict **`3000 ms` (3-second) timeout**.
5. **FastAPI Validation & Prep**: `brain/main.py` validates the payload via `brain/schemas.py` and builds `df` (`['open', 'high', 'low', 'close', 'volume']`), `x_timestamp`, and future `y_timestamp`.
6. **Kronos-mini Inference**: `brain/predictor.py` calls the pre-loaded `KronosPredictor` (`NeoQuasar/Kronos-mini` + `NeoQuasar/Kronos-Tokenizer-2k`, `max_context=2048`).
7. **Deterministic Signal Generation**: `brain/strategy.py` converts `pred_df` into `action` (`BUY`/`SELL`/`HOLD`), `sl`, `tp`, and `confidence` using the formulas in `docs/skills/kronos-fastapi.md`.
8. **Fail-Safe & Broker Validation**: The EA checks HTTP status `200`, valid JSON, and `confidence >= InpMinConfidence` (default `0.65`). If any check fails, it treats the result as `HOLD`. Otherwise it validates `GetFillingMode(_Symbol)`, `SYMBOL_TRADE_STOPS_LEVEL`, and `NormalizeLot()` before calling `OrderSend`.

```mermaid
sequenceDiagram
    participant MT5 as MT5 EA (KronosAutoTrader.mq5)
    participant API as FastAPI Server (brain/)
    participant Model as KronosPredictor (In-Memory)
    participant Broker as Broker (Exness / XM)

    MT5->>MT5: OnNewBar() check (once per closed candle)
    MT5->>MT5: Check open positions by (_Symbol, MagicNumber)
    MT5->>MT5: CopyRates(_Symbol, _Period, 1, lookback <= 2048)
    MT5->>API: HTTP POST /predict (timeout=3000ms)
    alt Timeout (>3s), HTTP != 200, or parse error
        API--xMT5: Error / Timeout
        MT5->>MT5: FAIL-SAFE -> HOLD (do NOT open order)
    else HTTP 200 OK
        API->>API: Validate schema & build df, x_timestamp, y_timestamp
        API->>Model: predictor.predict(df, x_timestamp, y_timestamp, pred_len)
        Model-->>API: pred_df (forecasted OHLCV)
        API->>API: strategy.py -> {action, sl, tp, confidence}
        API-->>MT5: HTTP 200 JSON {action, sl, tp, confidence}
        alt action == HOLD or confidence < 0.65
            MT5->>MT5: Skip order and wait for next closed bar
        else action in {BUY, SELL} and confidence >= 0.65
            MT5->>MT5: Check GetFillingMode, StopsLevel, NormalizeLot
            MT5->>Broker: OrderSend (with MagicNumber & _Symbol)
            Broker-->>MT5: Trade result / retcode
        end
    end
```

## 2. Endpoint Specification

- **Base URL**: `http://127.0.0.1:8000`
- **Prediction Endpoint**: `POST /predict`
- **Health Endpoint**: `GET /health` -> `{"status": "ok", "model_loaded": true}`
- **Content-Type**: `application/json`
- **Client Timeout**: `3000 ms` (3 seconds maximum)

## 3. JSON Request Schema (`POST /predict`)

| Field | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `symbol` | `string` | Required, non-empty | Exact broker symbol from `_Symbol` (e.g., `"XAUUSDm"`, `"EURUSD#"`). |
| `timeframe` | `string` | Required, enum | One of `"M1"`, `"M5"`, `"M15"`, `"M30"`, `"H1"`, `"H4"`, `"D1"`. |
| `candles` | `array<object>` | Required, `1 <= len <= 2048` | Historical **closed** candles sorted oldest -> newest. |
| `candles[].timestamp` | `string` | Required, ISO-8601 UTC | Bar open time (e.g., `"2026-12-19T12:00:00Z"`). |
| `candles[].open` | `number` (`float`) | Required, finite | Open price. |
| `candles[].high` | `number` (`float`) | Required, finite | High price (`>= max(open, close)` recommended). |
| `candles[].low` | `number` (`float`) | Required, finite | Low price (`<= min(open, close)` recommended). |
| `candles[].close` | `number` (`float`) | Required, finite | Close price. |
| `candles[].volume` | `number` (`float`) | Required, `>= 0` | Tick volume or real volume. |

### Concrete Request Payload Example

```json
{
  "symbol": "XAUUSDm",
  "timeframe": "M15",
  "candles": [
    {
      "timestamp": "2026-12-19T11:30:00Z",
      "open": 2648.20,
      "high": 2650.55,
      "low": 2647.90,
      "close": 2650.10,
      "volume": 1315.0
    },
    {
      "timestamp": "2026-12-19T11:45:00Z",
      "open": 2650.10,
      "high": 2652.40,
      "low": 2649.80,
      "close": 2651.95,
      "volume": 1420.0
    },
    {
      "timestamp": "2026-12-19T12:00:00Z",
      "open": 2651.95,
      "high": 2653.10,
      "low": 2650.50,
      "close": 2652.80,
      "volume": 1580.0
    }
  ]
}
```

## 4. JSON Response Schema (`POST /predict`)

| Field | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `action` | `string` | Required, enum | `"BUY"`, `"SELL"`, or `"HOLD"`. |
| `sl` | `number` (`float`) | Required, `>= 0.0` | Suggested Stop Loss price (`0.0` when `action` is `"HOLD"`). |
| `tp` | `number` (`float`) | Required, `>= 0.0` | Suggested Take Profit price (`0.0` when `action` is `"HOLD"`). |
| `confidence` | `number` (`float`) | Required, `[0.0, 1.0]` | Normalized signal confidence score. |

### Concrete Response Payload Examples

**Actionable Signal (`BUY`):**

```json
{
  "action": "BUY",
  "sl": 2648.50,
  "tp": 2660.00,
  "confidence": 0.78
}
```

**No-Trade / Filtered Signal (`HOLD`):**

```json
{
  "action": "HOLD",
  "sl": 0.0,
  "tp": 0.0,
  "confidence": 0.42
}
```

## 5. Mandatory Safety Guardrails

### 5.1 Fail-Safe Rule (MT5 MUST Default to `HOLD`)
The EA **MUST** immediately treat the signal as `HOLD` and **MUST NOT** open any order if **any** of the following occurs:
- FastAPI server is down, unreachable, or returns a connection error (`WebRequest` returns `-1`).
- Request exceeds the timeout threshold (**`> 3` seconds / `3000 ms`**).
- HTTP status code is not `200` (e.g., `422`, `500`, `503`).
- Response JSON cannot be parsed or is missing any required field (`action`, `sl`, `tp`, `confidence`).
- Returned `confidence` is below the minimum threshold (**default `< 0.65`**) or outside `[0.0, 1.0]`.
- Returned `action` is not strictly `"BUY"` or `"SELL"`.

### 5.2 Idempotency & Duplicate-Order Prevention
1. **Strictly Once Per Closed Candle (`OnNewBar`)**:
   - Store `static datetime last_bar_time = 0;` (or member variable inside the EA).
   - Compare with `datetime current_bar_time = iTime(_Symbol, _Period, 0);`.
   - Only trigger `CopyRates` + `WebRequest` + order logic when `current_bar_time != last_bar_time`.
   - Update `last_bar_time = current_bar_time;` **before** sending the HTTP request so a slow or failed request never fires twice on the same bar.
2. **`MagicNumber` Position Check**:
   - Every order placed by this EA MUST carry `InpMagicNumber` (unique non-zero `ulong`).
   - Before opening a new position, iterate through `PositionsTotal()` and count open positions where:
     - `PositionGetString(POSITION_SYMBOL) == _Symbol`
     - `PositionGetInteger(POSITION_MAGIC) == InpMagicNumber`
   - Never open a duplicate position if the active position count already meets/exceeds `InpMaxPositions` (default `1`).

### 5.3 Server Error Responses
- Schema validation errors (e.g., empty `candles` or `len(candles) > 2048`): HTTP `422 Unprocessable Entity`.
- Model not ready: HTTP `503 Service Unavailable`.
- Unexpected inference failure: HTTP `500 Internal Server Error` with `{"detail": "..."}`.
