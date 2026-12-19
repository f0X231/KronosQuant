"""Deterministic signal conversion from Kronos-mini forecasts (see docs/skills/kronos-fastapi.md)."""

from __future__ import annotations

import math

import pandas as pd

from brain.schemas import PredictResponse


def compute_atr(history_df: pd.DataFrame, atr_period: int = 14) -> float:
    """Compute simple ATR from recent historical OHLC bars."""
    if history_df.empty:
        return 0.0

    high = history_df["high"].astype(float)
    low = history_df["low"].astype(float)
    close = history_df["close"].astype(float)

    prev_close = close.shift(1)
    tr_components = pd.concat(
        [
            high - low,
            (high - prev_close).abs(),
            (low - prev_close).abs(),
        ],
        axis=1,
    )
    tr = tr_components.max(axis=1)

    if len(tr) == 1:
        atr = float(tr.iloc[0])
    else:
        atr = float(tr.tail(max(1, atr_period)).mean())

    if not math.isfinite(atr) or atr <= 0.0:
        return 0.0
    return atr


def _hold(confidence: float = 0.0) -> PredictResponse:
    safe_conf = round(max(0.0, min(1.0, confidence if math.isfinite(confidence) else 0.0)), 4)
    return PredictResponse(action="HOLD", sl=0.0, tp=0.0, confidence=safe_conf)


def generate_signal(
    history_df: pd.DataFrame,
    pred_df: pd.DataFrame,
    min_return_threshold: float = 0.0005,
    atr_period: int = 14,
    sl_atr_mult: float = 1.5,
    tp_atr_mult: float = 2.5,
    min_confidence: float = 0.65,
) -> PredictResponse:
    """Convert Kronos pred_df into BUY/SELL/HOLD with ATR-based SL/TP and confidence."""
    if history_df.empty or pred_df.empty:
        return _hold(0.0)

    last_close = float(history_df["close"].iloc[-1])
    pred_close = float(pred_df["close"].iloc[-1])

    if not (math.isfinite(last_close) and math.isfinite(pred_close)) or last_close <= 0.0:
        return _hold(0.0)

    atr = compute_atr(history_df, atr_period=atr_period)
    if atr <= 0.0:
        return _hold(0.0)

    expected_return = (pred_close - last_close) / last_close
    if not math.isfinite(expected_return):
        return _hold(0.0)

    # Step 3: Normalized confidence score [0.0, 1.0]
    abs_move = abs(pred_close - last_close)
    move_score = min(1.0, abs_move / (atr * 1.5))

    direction = 1 if expected_return > 0 else (-1 if expected_return < 0 else 0)
    if direction != 0:
        pred_closes = pred_df["close"].astype(float)
        bar_changes = pred_closes.diff().fillna(pred_closes.iloc[0] - last_close)
        consistency = float(((bar_changes * direction) > 0).mean())
    else:
        consistency = 0.0

    confidence = round(max(0.0, min(1.0, 0.6 * move_score + 0.4 * consistency)), 4)

    # Step 4 & 5: Action decision and ATR-based SL/TP
    if expected_return >= min_return_threshold and confidence >= min_confidence:
        sl = last_close - (atr * sl_atr_mult)
        tp = max(float(pred_df["high"].max()), last_close + (atr * tp_atr_mult))
        if not (math.isfinite(sl) and math.isfinite(tp)) or sl <= 0.0 or tp <= 0.0:
            return _hold(confidence)
        return PredictResponse(action="BUY", sl=sl, tp=tp, confidence=confidence)

    if expected_return <= -min_return_threshold and confidence >= min_confidence:
        sl = last_close + (atr * sl_atr_mult)
        tp = min(float(pred_df["low"].min()), last_close - (atr * tp_atr_mult))
        if not (math.isfinite(sl) and math.isfinite(tp)) or sl <= 0.0 or tp <= 0.0:
            return _hold(confidence)
        return PredictResponse(action="SELL", sl=sl, tp=tp, confidence=confidence)

    return _hold(confidence)
