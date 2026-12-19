"""Kronos-mini inference wrapper with single startup load and timestamp alignment."""

from __future__ import annotations

import logging
from typing import Sequence

import numpy as np
import pandas as pd
import torch

from brain.config import Settings, settings as default_settings
from brain.kronos_core import Kronos, KronosPredictor, KronosTokenizer
from brain.schemas import Candle

logger = logging.getLogger(__name__)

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
    candles: Sequence[Candle],
    timeframe: str,
    pred_len: int = 5,
    max_context: int = 2048,
    lookback: int | None = None,
) -> tuple[pd.DataFrame, pd.Series, pd.Series]:
    """Build (df, x_timestamp, y_timestamp) required by KronosPredictor.predict()."""
    freq = TIMEFRAME_FREQ_MAP.get(timeframe.upper())
    if freq is None:
        raise ValueError(f"Unsupported timeframe: {timeframe}")
    if not candles:
        raise ValueError("candles must not be empty")
    if pred_len <= 0:
        raise ValueError("pred_len must be > 0")

    effective_window = max_context if lookback is None else min(lookback, max_context)
    trimmed = candles[-effective_window:]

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

    if not np.isfinite(df.to_numpy(dtype=np.float64)).all():
        raise ValueError("Input OHLCV DataFrame contains NaN or infinite values")

    x_ts = pd.Series(pd.to_datetime([c.timestamp for c in trimmed], utc=True))
    if x_ts.isna().any():
        raise ValueError("Input candles contain invalid timestamps")
    if not x_ts.is_monotonic_increasing:
        raise ValueError("Input candle timestamps must be sorted oldest to newest")

    last_ts = x_ts.iloc[-1]
    offset = pd.tseries.frequencies.to_offset(freq)
    future_index = pd.date_range(
        start=last_ts + offset,
        periods=pred_len,
        freq=freq,
        tz="UTC",
    )
    y_ts = pd.Series(future_index)

    return df, x_ts, y_ts


class KronosPredictorService:
    """Manages a single in-memory Kronos-mini predictor instance."""

    def __init__(self, settings: Settings = default_settings) -> None:
        self.settings = settings
        self.device: str = settings.resolve_device()
        self.predictor: KronosPredictor | None = None

    @property
    def is_loaded(self) -> bool:
        return self.predictor is not None

    def load(self) -> None:
        """Load tokenizer and model once into memory (called inside FastAPI lifespan)."""
        tokenizer_src = self.settings.resolve_tokenizer_source()
        model_src = self.settings.resolve_model_source()

        logger.info("Loading KronosTokenizer from %s", tokenizer_src)
        tokenizer = KronosTokenizer.from_pretrained(tokenizer_src)

        logger.info("Loading Kronos model from %s", model_src)
        model = Kronos.from_pretrained(model_src)
        model.eval()

        logger.info(
            "Initializing KronosPredictor (device=%s, max_context=%d)",
            self.device,
            self.settings.max_context,
        )
        self.predictor = KronosPredictor(
            model=model,
            tokenizer=tokenizer,
            device=self.device,
            max_context=self.settings.max_context,
        )
        logger.info("KronosPredictor ready")

    def unload(self) -> None:
        """Release model references on server shutdown."""
        self.predictor = None
        if torch.cuda.is_available():
            torch.cuda.empty_cache()

    def predict(
        self,
        candles: Sequence[Candle],
        timeframe: str,
    ) -> tuple[pd.DataFrame, pd.DataFrame]:
        """Run Kronos-mini forecast and return (history_df, pred_df)."""
        if self.predictor is None:
            raise RuntimeError("KronosPredictorService is not loaded")

        history_df, x_ts, y_ts = prepare_kronos_inputs(
            candles=candles,
            timeframe=timeframe,
            pred_len=self.settings.pred_len,
            max_context=self.settings.max_context,
            lookback=self.settings.lookback,
        )

        with torch.inference_mode():
            pred_df = self.predictor.predict(
                df=history_df,
                x_timestamp=x_ts,
                y_timestamp=y_ts,
                pred_len=self.settings.pred_len,
                T=self.settings.T,
                top_k=self.settings.top_k,
                top_p=self.settings.top_p,
                sample_count=self.settings.sample_count,
                verbose=False,
            )

        return history_df, pred_df
