# Architecture & API Contract — `kronos-mt5-autotrader`

This document is the **single source of truth** for the system data flow and the JSON API contract between the MT5 Expert Advisor (`mql5/`) and the Python FastAPI server (`brain/`).

> **Strict Rule**: Do not rename, remove, or change the type of any field in the schemas below without updating `docs/ARCHITECTURE.md`, `brain/schemas.py`, `mql5/Include/ApiClient.mqh`, and `docs/PROGRESS.md` (`[Decision Log]`) together.

## 1. End-to-End Data Flow

1. **MT5 Candle Close**: On each new bar (`OnTick()` detects a new bar timestamp via `iTime(_Symbol, _Period, 0)`), the EA waits for the previous candle to close cleanly.
2. **Collect Historical OHLCV**: The EA copies up to `max_context` (max `2048`) closed candles using `CopyRates(_Symbol, _Period, 1, lookback, rates)` in chronological order (oldest -> newest).
3. **HTTP POST Request**: `ApiClient.mqh` serializes the request payload to JSON and sends it via `WebRequest("POST", ...)` to `http://127.0.0.1:8000/predict`.
4. **FastAPI Validation & DataFrame Prep**: `brain/main.py` validates the payload using `brain/schemas.py` and converts `candles` into a pandas DataFrame (`open`, `high`, `low`, `close`, `volume`).
5. **Kronos-mini Inference**: `brain/predictor.py` runs `NeoQuasar/Kronos-mini` (with `Kronos-Tokenizer-2k`, `max_context=2048`) already loaded in memory during startup lifespan.
6. **Signal Generation**: `brain/strategy.py` converts the forecasted candle path into a discrete trading decision (`BUY`, `SELL`, or `HOLD`), computes `sl`, `tp`, and `confidence`.
7. **JSON Response & Order Execution**: FastAPI returns the JSON response. The EA parses it, checks spread/risk/filling mode via `BrokerAdapter.mqh` and `RiskManager.mqh`, and places or skips the order.

```mermaid
sequenceDiagram
    participant MT5 as MT5 EA (mql5/)
    participant API as FastAPI Server (brain/)
    participant Model as Kronos-mini (In-Memory)
    participant Broker as Broker (Exness / XM)

    MT5->>MT5: Detect new bar (candle closed)
    MT5->>MT5: CopyRates(symbol, timeframe, lookback <= 2048)
    MT5->>API: HTTP POST http://127.0.0.1:8000/predict (JSON)
    API->>API: Validate schema & build OHLCV DataFrame
    API->>Model: Predict future candles (max_context=2048)
    Model-->>API: Forecasted OHLCV sequence
    API->>API: Strategy converts forecast -> action, sl, tp, confidence
    API-->>MT5: HTTP 200 JSON {action, sl, tp, confidence}
    MT5->>MT5: Check RiskManager & BrokerAdapter (filling mode, digits, lot)
    alt action is BUY or SELL
        MT5->>Broker: OrderSend (using _Symbol & supported filling mode)
        Broker-->>MT5: Trade result / retcode
    else action is HOLD
        MT5->>MT5: Log decision and wait for next bar
    end
```

## 2. Endpoint Specification

- **Base URL**: `http://127.0.0.1:8000`
- **Prediction Endpoint**: `POST /predict`
- **Content-Type**: `application/json`
- **Health Endpoint (recommended)**: `GET /health` -> returns service and model-loaded status.

## 3. JSON Request Schema (`POST /predict`)

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `symbol` | `string` | Yes | Exact broker symbol from `_Symbol` (e.g., `"XAUUSDm"`, `"EURUSD#"`, `"BTCUSDm"`). |
| `timeframe` | `string` | Yes | Chart timeframe identifier (e.g., `"M5"`, `"M15"`, `"H1"`, `"H4"`, `"D1"`). |
| `candles` | `array<object>` | Yes | Historical **closed** candles sorted oldest to newest. Max length: `2048`. |
| `candles[].timestamp` | `string` | Yes | Bar open time in ISO-8601 UTC format (e.g., `"2026-12-19T12:00:00Z"`). |
| `candles[].open` | `number` | Yes | Open price (`double`). |
| `candles[].high` | `number` | Yes | High price (`double`). |
| `candles[].low` | `number` | Yes | Low price (`double`). |
| `candles[].close` | `number` | Yes | Close price (`double`). |
| `candles[].volume` | `number` | Yes | Tick volume or real volume (`double`, `>= 0`). |

### Example Request

```json
{
  "symbol": "XAUUSDm",
  "timeframe": "M15",
  "candles": [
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

| Field | Type | Required | Description |
| :--- | :--- | :--- | :--- |
| `action` | `string` | Yes | Trade signal enum: `"BUY"`, `"SELL"`, or `"HOLD"`. |
| `sl` | `number` | Yes | Suggested Stop Loss price (`0.0` when `action` is `"HOLD"`). |
| `tp` | `number` | Yes | Suggested Take Profit price (`0.0` when `action` is `"HOLD"`). |
| `confidence` | `number` | Yes | Normalized signal confidence score in `[0.0, 1.0]`. |

### Example Response

```json
{
  "action": "BUY",
  "sl": 2648.50,
  "tp": 2660.00,
  "confidence": 0.78
}
```

## 5. Error Handling Contract

- If validation fails (e.g., empty `candles` or > 2048 candles): FastAPI returns HTTP `422 Unprocessable Entity`.
- If inference fails unexpectedly: FastAPI returns HTTP `500 Internal Server Error` with a JSON `{"detail": "..."}` message.
- On **any** non-200 HTTP response, timeout, or parse failure, the MT5 EA **MUST** fail safe and treat the signal as `HOLD` (never open a trade on malformed data).
