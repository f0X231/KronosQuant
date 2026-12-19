"""Strict Pydantic request/response schemas matching docs/ARCHITECTURE.md."""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

TimeframeLiteral = Literal["M1", "M5", "M15", "M30", "H1", "H4", "D1"]
ActionLiteral = Literal["BUY", "SELL", "HOLD"]


class Candle(BaseModel):
    """Single historical closed OHLCV bar."""

    model_config = ConfigDict(extra="forbid")

    timestamp: str = Field(..., min_length=1, description="Bar open time in ISO-8601 UTC format.")
    open: float = Field(..., allow_inf_nan=False, description="Open price.")
    high: float = Field(..., allow_inf_nan=False, description="High price.")
    low: float = Field(..., allow_inf_nan=False, description="Low price.")
    close: float = Field(..., allow_inf_nan=False, description="Close price.")
    volume: float = Field(..., ge=0.0, allow_inf_nan=False, description="Tick or real volume (>= 0).")


class PredictRequest(BaseModel):
    """Request payload for POST /predict (see docs/ARCHITECTURE.md)."""

    model_config = ConfigDict(extra="forbid")

    symbol: str = Field(..., min_length=1, description="Exact broker symbol from _Symbol.")
    timeframe: TimeframeLiteral = Field(..., description="Chart timeframe identifier.")
    candles: list[Candle] = Field(
        ...,
        min_length=1,
        max_length=2048,
        description="Historical closed candles ordered oldest to newest (1..2048).",
    )

    @field_validator("symbol")
    @classmethod
    def validate_symbol_not_blank(cls, value: str) -> str:
        stripped = value.strip()
        if not stripped:
            raise ValueError("symbol must not be blank")
        return stripped


class PredictResponse(BaseModel):
    """Response payload for POST /predict (see docs/ARCHITECTURE.md)."""

    model_config = ConfigDict(extra="forbid")

    action: ActionLiteral = Field(..., description="Trade signal: BUY, SELL, or HOLD.")
    sl: float = Field(..., ge=0.0, allow_inf_nan=False, description="Stop Loss price (0.0 for HOLD).")
    tp: float = Field(..., ge=0.0, allow_inf_nan=False, description="Take Profit price (0.0 for HOLD).")
    confidence: float = Field(
        ...,
        ge=0.0,
        le=1.0,
        allow_inf_nan=False,
        description="Normalized signal confidence in [0.0, 1.0].",
    )


class HealthResponse(BaseModel):
    """Response payload for GET /health."""

    status: Literal["ok", "loading"]
    model_loaded: bool
