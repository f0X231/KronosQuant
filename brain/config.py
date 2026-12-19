"""Runtime configuration for the Kronos FastAPI inference server."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

from dotenv import load_dotenv
import torch

PROJECT_ROOT = Path(__file__).resolve().parent.parent
load_dotenv(PROJECT_ROOT / ".env")


def _get_env_int(name: str, default: int) -> int:
    raw = os.getenv(name)
    return int(raw) if raw is not None and raw.strip() != "" else default


def _get_env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    return float(raw) if raw is not None and raw.strip() != "" else default


@dataclass(frozen=True)
class Settings:
    """Centralized settings with sensible defaults and .env overrides."""

    # Model & offline weight paths
    weights_dir: Path = field(
        default_factory=lambda: Path(os.getenv("KRONOS_WEIGHTS_DIR", str(PROJECT_ROOT / "weights")))
    )
    model_id: str = field(
        default_factory=lambda: os.getenv("KRONOS_MODEL_ID", "NeoQuasar/Kronos-mini")
    )
    tokenizer_id: str = field(
        default_factory=lambda: os.getenv("KRONOS_TOKENIZER_ID", "NeoQuasar/Kronos-Tokenizer-2k")
    )
    device: str = field(default_factory=lambda: os.getenv("KRONOS_DEVICE", "auto"))

    # Inference parameters (Kronos-mini max_context=2048)
    max_context: int = field(default_factory=lambda: _get_env_int("KRONOS_MAX_CONTEXT", 2048))
    lookback: int = field(default_factory=lambda: _get_env_int("KRONOS_LOOKBACK", 400))
    pred_len: int = field(default_factory=lambda: _get_env_int("KRONOS_PRED_LEN", 5))
    T: float = field(default_factory=lambda: _get_env_float("KRONOS_T", 1.0))
    top_k: int = field(default_factory=lambda: _get_env_int("KRONOS_TOP_K", 0))
    top_p: float = field(default_factory=lambda: _get_env_float("KRONOS_TOP_P", 0.9))
    sample_count: int = field(default_factory=lambda: _get_env_int("KRONOS_SAMPLE_COUNT", 1))

    # Deterministic strategy thresholds (see docs/skills/kronos-fastapi.md)
    confidence_threshold: float = field(
        default_factory=lambda: _get_env_float("KRONOS_CONFIDENCE_THRESHOLD", 0.65)
    )
    min_return_threshold: float = field(
        default_factory=lambda: _get_env_float("KRONOS_MIN_RETURN_THRESHOLD", 0.0005)
    )
    atr_period: int = field(default_factory=lambda: _get_env_int("KRONOS_ATR_PERIOD", 14))
    sl_atr_mult: float = field(default_factory=lambda: _get_env_float("KRONOS_SL_ATR_MULT", 1.5))
    tp_atr_mult: float = field(default_factory=lambda: _get_env_float("KRONOS_TP_ATR_MULT", 2.5))

    @property
    def local_model_dir(self) -> Path:
        return self.weights_dir / "Kronos-mini"

    @property
    def local_tokenizer_dir(self) -> Path:
        return self.weights_dir / "Kronos-Tokenizer-2k"

    def resolve_model_source(self) -> str:
        """Prefer local cached weights when present for offline startup."""
        if self.local_model_dir.exists() and any(self.local_model_dir.iterdir()):
            return str(self.local_model_dir)
        return self.model_id

    def resolve_tokenizer_source(self) -> str:
        """Prefer local cached tokenizer weights when present for offline startup."""
        if self.local_tokenizer_dir.exists() and any(self.local_tokenizer_dir.iterdir()):
            return str(self.local_tokenizer_dir)
        return self.tokenizer_id

    def resolve_device(self) -> str:
        """Resolve compute device with CUDA -> MPS -> CPU priority."""
        preferred = self.device.strip().lower()
        if preferred and preferred != "auto":
            return self.device
        if torch.cuda.is_available():
            return "cuda:0"
        if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
            return "mps"
        return "cpu"


settings = Settings()
