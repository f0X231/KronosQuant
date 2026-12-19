# Skill: Kronos-mini & FastAPI Inference Server (`brain/`)

Read this entire file **before** creating or modifying any code in `brain/`.

## 1. Core Rules

1. **Load model and tokenizer ONCE at startup** using FastAPI's `lifespan` context manager. Never load weights inside a request handler.
2. **Use `NeoQuasar/Kronos-mini` with `NeoQuasar/Kronos-Tokenizer-2k`** and enforce `max_context=2048`.
3. **Never change JSON Request/Response field names.** Strictly mirror [`docs/ARCHITECTURE.md`](../ARCHITECTURE.md) in `brain/schemas.py`.
4. **Run inference with `eval()` and `torch.no_grad()`** (or `torch.inference_mode()`) to minimize memory and latency.
5. **Convert outputs fast and deterministically** into `action` (`BUY`/`SELL`/`HOLD`), `sl`, `tp`, and `confidence` in `[0.0, 1.0]`.
6. **Keep `brain/main.py` thin**: delegate config to `config.py`, model loading/inference to `kronos_core/` + `predictor.py`, and signal math to `strategy.py`.

## 2. FastAPI `lifespan` Startup Pattern

Load `Kronos-Tokenizer-2k` and `Kronos-mini` once into `app.state` during startup, and release references cleanly on shutdown:

```python
from contextlib import asynccontextmanager
from fastapi import FastAPI, HTTPException, Request
import torch

from brain.config import settings
from brain.predictor import KronosPredictorService
from brain.schemas import PredictRequest, PredictResponse
from brain.strategy import generate_signal


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup: load tokenizer & Kronos-mini once into memory
    service = KronosPredictorService(
        model_id=settings.model_id,          # "NeoQuasar/Kronos-mini"
        tokenizer_id=settings.tokenizer_id,  # "NeoQuasar/Kronos-Tokenizer-2k"
        max_context=settings.max_context,    # 2048
        device=settings.resolve_device(),    # "cuda" -> "mps" -> "cpu"
    )
    service.load()
    app.state.predictor = service
    yield
    # Shutdown: release resources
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
    service: KronosPredictorService | None = getattr(request.app.state, "predictor", None)
    if service is None:
        raise HTTPException(status_code=503, detail="Model not loaded")

    forecast_df = service.predict(payload.candles)
    return generate_signal(
        history=payload.candles,
        forecast_df=forecast_df,
        symbol=payload.symbol,
        timeframe=payload.timeframe,
    )
```

> Note: Using a synchronous `def predict(...)` lets FastAPI run CPU/GPU-bound PyTorch inference in its threadpool without blocking the asyncio event loop.

## 3. Model Loading & Device Selection Notes

- Default Hugging Face IDs (overrideable via `.env` / local `weights/` cache):
  - Model: `NeoQuasar/Kronos-mini`
  - Tokenizer: `NeoQuasar/Kronos-Tokenizer-2k`
  - Context window: `max_context=2048`
- Device priority helper:
  ```python
  import torch

  def resolve_device(preferred: str = "auto") -> str:
      if preferred != "auto":
          return preferred
      if torch.cuda.is_available():
          return "cuda"
      if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
          return "mps"
      return "cpu"
  ```
- Prefer loading from local `weights/` directory when present to avoid network calls during trading startup.
- Always call `model.eval()` and wrap forward/predict calls in `with torch.inference_mode():`.

## 4. Preparing the OHLCV DataFrame

Convert validated `payload.candles` into a clean, chronologically ordered DataFrame with exact column names expected by Kronos (`open`, `high`, `low`, `close`, `volume`):

```python
import pandas as pd
from brain.schemas import Candle

MAX_CONTEXT = 2048


def candles_to_dataframe(candles: list[Candle], max_context: int = MAX_CONTEXT) -> tuple[pd.DataFrame, pd.Series]:
    trimmed = candles[-max_context:]
    records = [
        {
            "open": float(c.open),
            "high": float(c.high),
            "low": float(c.low),
            "close": float(c.close),
            "volume": float(c.volume),
        }
        for c in trimmed
    ]
    df = pd.DataFrame(records, columns=["open", "high", "low", "close", "volume"])
    timestamps = pd.to_datetime([c.timestamp for c in trimmed], utc=True)
    return df, timestamps
```

### Data Hygiene Rules
- Enforce `1 <= len(candles) <= 2048` in Pydantic validation (`brain/schemas.py`).
- Keep numeric columns as `float64`/`float32` with no `NaN` or `inf` values.
- Ensure timestamps are monotonic ascending (oldest -> newest).

## 5. Fast Signal Conversion (`brain/strategy.py`)

Keep signal conversion vectorized, fast, and strictly returning `PredictResponse`:

- Inputs: last historical `close`, historical volatility (e.g., ATR from recent `high`/`low`/`close`), and forecasted `close`/`high`/`low` series from Kronos-mini.
- Compute expected directional return:
  - `expected_return = (forecast_close - last_close) / last_close`
- Threshold decision:
  - `expected_return > min_return_threshold` -> `"BUY"`
  - `expected_return < -min_return_threshold` -> `"SELL"`
  - Otherwise -> `"HOLD"` (`sl=0.0`, `tp=0.0`)
- Dynamic SL/TP using recent ATR:
  - For `BUY`: `sl = last_close - atr * sl_atr_mult`, `tp = last_close + atr * tp_atr_mult`
  - For `SELL`: `sl = last_close + atr * sl_atr_mult`, `tp = last_close - atr * tp_atr_mult`
- Confidence score:
  - Clamp to `[0.0, 1.0]` using signal magnitude relative to volatility / threshold.
  - Ensure no `NaN`/`inf` can ever be serialized in JSON.

## 6. Verification Checklist (After Editing `brain/`)

- [ ] Tokenizer and model are loaded once in `lifespan`, never per request.
- [ ] `max_context=2048` is respected when building input DataFrame.
- [ ] DataFrame contains `open`, `high`, `low`, `close`, `volume` with no `NaN`/`inf`.
- [ ] `brain/schemas.py` matches `docs/ARCHITECTURE.md` field names and types exactly.
- [ ] `POST /predict` returns valid JSON `{action, sl, tp, confidence}` with `confidence` in `[0.0, 1.0]`.
- [ ] `GET /health` reports `model_loaded` status cleanly.
