"""FastAPI entrypoint for the Kronos-mini MT5 inference server."""

from __future__ import annotations

from contextlib import asynccontextmanager
import logging

from fastapi import FastAPI, HTTPException, Request

from brain.config import settings
from brain.predictor import KronosPredictorService
from brain.schemas import HealthResponse, PredictRequest, PredictResponse
from brain.strategy import generate_signal

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Load Kronos-mini and Kronos-Tokenizer-2k once at startup."""
    service = KronosPredictorService(settings=settings)
    service.load()
    app.state.predictor = service
    try:
        yield
    finally:
        logger.info("Shutting down KronosPredictorService")
        service.unload()
        app.state.predictor = None


app = FastAPI(
    title="Kronos MT5 Autotrader Brain",
    version="0.1.0",
    lifespan=lifespan,
)


@app.get("/health", response_model=HealthResponse)
def health(request: Request) -> HealthResponse:
    """Report server and model-loaded readiness."""
    service: KronosPredictorService | None = getattr(request.app.state, "predictor", None)
    loaded = service is not None and service.is_loaded
    return HealthResponse(status="ok" if loaded else "loading", model_loaded=loaded)


@app.post("/predict", response_model=PredictResponse)
def predict(payload: PredictRequest, request: Request) -> PredictResponse:
    """Run Kronos-mini inference and return {action, sl, tp, confidence}."""
    service: KronosPredictorService | None = getattr(request.app.state, "predictor", None)
    if service is None or not service.is_loaded:
        raise HTTPException(status_code=503, detail="Model not loaded")

    try:
        history_df, pred_df = service.predict(
            candles=payload.candles,
            timeframe=payload.timeframe,
        )
        return generate_signal(
            history_df=history_df,
            pred_df=pred_df,
            min_return_threshold=settings.min_return_threshold,
            atr_period=settings.atr_period,
            sl_atr_mult=settings.sl_atr_mult,
            tp_atr_mult=settings.tp_atr_mult,
            min_confidence=settings.confidence_threshold,
        )
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Prediction failed for %s %s", payload.symbol, payload.timeframe)
        raise HTTPException(status_code=500, detail="Inference failed") from exc
