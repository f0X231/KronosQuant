# Skill: Kronos-mini & FastAPI Inference Server (`brain/`)

Read this entire file **before** creating or modifying any code in `brain/`.

## 1. Core Rules

1. **Follow the exact `shiyu-coder/Kronos` API**:
   - `KronosTokenizer.from_pretrained("NeoQuasar/Kronos-Tokenizer-2k")`
   - `Kronos.from_pretrained("NeoQuasar/Kronos-mini")`
   - `KronosPredictor(model, tokenizer, device=device, max_context=2048)`
2. **Load model and tokenizer ONCE at startup** inside FastAPI's `lifespan` context manager. Never load weights inside a request handler.
3. **Pass all 3 required inputs to `predictor.predict()`**:
   - `df`: DataFrame with exact columns `['open', 'high', 'low', 'close', 'volume']`
   - `x_timestamp`: `pd.Series` of timestamps for the historical input candles
   - `y_timestamp`: `pd.Series` of future timestamps for the next `pred_len` bars derived from the request `timeframe`
4. **Never change JSON Request/Response field names.** Strictly mirror [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md) in `brain/schemas.py`.
5. **Run inference with `model.eval()` and `torch.inference_mode()`** to minimize latency and keep `POST /predict` well under the MT5 `3000 ms` timeout.

## 2. Exact `shiyu-coder/Kronos` Loading Pattern (`lifespan`)

```python
from contextlib import asynccontextmanager
from fastapi import FastAPI, HTTPException, Request
import torch

from model import Kronos, KronosTokenizer, KronosPredictor  # from shiyu-coder/Kronos
from brain.config import settings
from brain.schemas import PredictRequest, PredictResponse
from brain.strategy import generate_signal


def resolve_device(preferred: str = "auto") -> str:
    if preferred != "auto":
        return preferred
    if torch.cuda.is_available():
        return "cuda"
    if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
        return "mps"
    return "cpu"


@asynccontextmanager
async def lifespan(app: FastAPI):
    device = resolve_device(settings.device)
    tokenizer = KronosTokenizer.from_pretrained(
        settings.tokenizer_id  # default: "NeoQuasar/Kronos-Tokenizer-2k"
    )
    model = Kronos.from_pretrained(
        settings.model_id      # default: "NeoQuasar/Kronos-mini"
    )
    model.eval()

    app.state.predictor = KronosPredictor(
        model,
        tokenizer,
        device=device,
        max_context=2048,
    )
    yield
    app.state.predictor = None
    if torch.cuda.is_available():
        torch.cuda.empty_cache()


app = FastAPI(title="Kronos MT5 Autotrader Brain", lifespan=lifespan)


@app.get("/health")
def health(request: Request) -> dict:
    loaded = getattr(request.app.state, "predictor", None) is not None
    return {"status": "ok" if loaded else "loading", "model_loaded": loaded}


@app.post("/predict", response_model=PredictResponse)
def predict(payload: PredictRequest, request: Request) -> PredictResponse:
    predictor: KronosPredictor | None = getattr(request.app.state, "predictor", None)
    if predictor is None:
        raise HTTPException(status_code=503, detail="Model not loaded")

    df, x_timestamp, y_timestamp = prepare_kronos_inputs(
        candles=payload.candles,
        timeframe=payload.timeframe,
        pred_len=settings.pred_len,
        max_context=2048,
    )

    with torch.inference_mode():
        pred_df = predictor.predict(
            df=df,
            x_timestamp=x_timestamp,
            y_timestamp=y_timestamp,
            pred_len=settings.pred_len,
            T=settings.temperature,
            top_p=settings.top_p,
            sample_count=settings.sample_count,
        )

    return generate_signal(
        history_df=df,
        pred_df=pred_df,
        min_return_threshold=settings.min_return_threshold,
        atr_period=settings.atr_period,
        sl_atr_mult=settings.sl_atr_mult,
        tp_atr_mult=settings.tp_atr_mult,
        min_confidence=settings.min_confidence,  # default 0.65
    )
```

> Note: Keep `def predict(...)` synchronous (not `async def`) so FastAPI runs PyTorch inference in its threadpool without blocking the event loop. Prefer loading from local `weights/` cache when present.

## 3. Preparing `df`, `x_timestamp`, and `y_timestamp`

`predictor.predict()` requires all three aligned inputs:

```python
import pandas as pd
from brain.schemas import Candle

TIMEFRAME_FREQ_MAP: dict[str, str] = {
    "M1": "1min",
    "M5": "5min",
    "M15": "15min",
    "M30": "30min",
    "H1": "1h",
    "H4": "4h",
    "D1": "1D",
}


def prepare_kronos_inputs(
    candles: list[Candle],
    timeframe: str,
    pred_len: int = 5,
    max_context: int = 2048,
) -> tuple[pd.DataFrame, pd.Series, pd.Series]:
    freq = TIMEFRAME_FREQ_MAP.get(timeframe.upper())
    if freq is None:
        raise ValueError(f"Unsupported timeframe: {timeframe}")

    trimmed = candles[-max_context:]
    df = pd.DataFrame(
        [
            {
                "open": float(c.open),
                "high": float(c.high),
                "low": float(c.low),
                "close": float(c.close),
                "volume": float(c.volume),
            }
            for c in trimmed
        ],
        columns=["open", "high", "low", "close", "volume"],
    )

    x_ts = pd.Series(pd.to_datetime([c.timestamp for c in trimmed], utc=True))
    last_ts = x_ts.iloc[-1]
    future_index = pd.date_range(
        start=last_ts + pd.tseries.frequencies.to_offset(freq),
        periods=pred_len,
        freq=freq,
        tz="UTC",
    )
    y_ts = pd.Series(future_index)
    return df, x_ts, y_ts
```

### Data Hygiene Rules
- Enforce `1 <= len(candles) <= 2048` in `brain/schemas.py`.
- Keep exact column order: `['open', 'high', 'low', 'close', 'volume']`.
- Reject or sanitize any `NaN` / `inf` values before passing `df` to Kronos.
- `x_timestamp` MUST be monotonic ascending (oldest -> newest) with length matching `len(df)`.
- `y_timestamp` MUST have exact length `pred_len`, starting strictly after `x_timestamp.iloc[-1]`.

## 4. Exact Signal, SL, TP & Confidence Formulas (`brain/strategy.py`)

Use these deterministic formulas so every AI agent produces consistent trading logic:

### Step 1: Reference Price & Forecast Target
- `last_close = float(history_df["close"].iloc[-1])`
- `pred_close = float(pred_df["close"].iloc[-1])` (closing price at end of forecast horizon `pred_len`)
- `expected_return = (pred_close - last_close) / last_close`

### Step 2: Volatility (ATR) from Historical Candles
Compute True Range (TR) over the last `atr_period` bars (default `14`):
- `tr_i = max(high_i - low_i, |high_i - close_{i-1}|, |low_i - close_{i-1}|)`
- `atr = mean(tr[-atr_period:])` (fallback to `max(high - low)` if history is very short; if `atr <= 0`, return `HOLD`).

### Step 3: Normalized Confidence Score (`[0.0, 1.0]`)
Combine **directional strength** (move vs ATR) and **path consistency** (fraction of predicted bars agreeing with the final direction):
- `abs_move = abs(pred_close - last_close)`
- `move_score = min(1.0, abs_move / (atr * 1.5))`
- `direction = 1 if expected_return > 0 else (-1 if expected_return < 0 else 0)`
- `bar_changes = pred_df["close"].diff().fillna(pred_df["close"].iloc[0] - last_close)`
- `consistency = float(((bar_changes * direction) > 0).mean())` if `direction != 0` else `0.0`
- `confidence = round(max(0.0, min(1.0, 0.6 * move_score + 0.4 * consistency)), 4)`

### Step 4: Action Decision (`BUY` / `SELL` / `HOLD`)
- If `expected_return >= min_return_threshold` AND `confidence >= min_confidence` (default `0.65`) -> `action = "BUY"`
- Else if `expected_return <= -min_return_threshold` AND `confidence >= min_confidence` (default `0.65`) -> `action = "SELL"`
- Else -> `action = "HOLD"`, `sl = 0.0`, `tp = 0.0`

### Step 5: SL & TP Computation (Default `sl_atr_mult = 1.5`, `tp_atr_mult = 2.5`)
- For **`BUY`**:
  - `sl = last_close - (atr * sl_atr_mult)`
  - `tp = max(pred_df["high"].max(), last_close + (atr * tp_atr_mult))` (or strictly `last_close + atr * tp_atr_mult` when capping reward)
- For **`SELL`**:
  - `sl = last_close + (atr * sl_atr_mult)`
  - `tp = min(pred_df["low"].min(), last_close - (atr * tp_atr_mult))` (or strictly `last_close - atr * tp_atr_mult`)
- For **`HOLD`**:
  - `sl = 0.0`, `tp = 0.0`

Guard every output value with `math.isfinite(...)` before returning `PredictResponse`.

## 5. Verification Checklist (After Editing `brain/`)

- [ ] Uses `KronosTokenizer.from_pretrained("NeoQuasar/Kronos-Tokenizer-2k")`, `Kronos.from_pretrained("NeoQuasar/Kronos-mini")`, and `KronosPredictor(..., max_context=2048)`.
- [ ] Model and tokenizer load **once** in `lifespan`, never per request.
- [ ] `predictor.predict()` receives `df` (`['open', 'high', 'low', 'close', 'volume']`), `x_timestamp`, and `y_timestamp`.
- [ ] `brain/schemas.py` matches `docs/ARCHITECTURE.md` field names and types exactly.
- [ ] `brain/strategy.py` follows the exact deterministic formulas above (`confidence` in `[0.0, 1.0]`, default threshold `0.65`).
- [ ] `GET /health` reports `model_loaded`.
