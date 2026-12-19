# Progress & Handoff Log — `kronos-mt5-autotrader`

> **Protocol**: Every AI agent must update this file before ending a task or session (see `AGENTS.md`).

## [Done]

- **Initial repository scaffold** (2026-12-19):
  - Created monolith directory structure: `brain/`, `brain/kronos_core/`, `mql5/Experts/`, `mql5/Include/`, `scripts/`, `weights/`, `logs/`, `docs/skills/`.
- **Vendor-neutral Multi-AI documentation system** (2026-12-19):
  - Created `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`, `docs/skills/mql5-broker.md`, and `docs/skills/kronos-fastapi.md`.
- **EA filename fix** (2026-12-19):
  - Renamed `mql5/Experts/ronosAutoTrader.mq5` -> `mql5/Experts/KronosAutoTrader.mq5`. Verified on disk.
- **Technical governance upgrade** (2026-12-19):
  - Added `Quick Start Command` and `Strict Anti-Patterns` to `AGENTS.md`.
  - Added fail-safe (`> 3s` / `confidence < 0.65` -> `HOLD`), idempotency (`OnNewBar` + `MagicNumber`), and concrete JSON examples to `docs/ARCHITECTURE.md`.
  - Added production MQL5 snippets to `docs/skills/mql5-broker.md` and exact `shiyu-coder/Kronos` API & deterministic signal formulas to `docs/skills/kronos-fastapi.md`.
- **Python AI Server (`brain/` & `scripts/`) implemented** (2026-12-19):
  - `requirements.txt`: Added FastAPI, uvicorn, pydantic, python-dotenv, torch, numpy, pandas, einops, huggingface_hub, safetensors, tqdm, matplotlib (aligned with `shiyu-coder/Kronos`).
  - `brain/kronos_core/`: Vendored official `shiyu-coder/Kronos` `model/` files (`__init__.py`, `kronos.py`, `module.py`) plus `model.py` re-exports.
  - `scripts/download_model.py`: Offline snapshot downloader for `NeoQuasar/Kronos-Tokenizer-2k` and `NeoQuasar/Kronos-mini` into `weights/`.
  - `brain/config.py`: Centralized `Settings` dataclass with `.env` overrides (`lookback`, `pred_len`, `T`, `top_k`, `top_p`, `sample_count`, `confidence_threshold=0.65`, `weights/` local resolution, device auto-detect).
  - `brain/schemas.py`: Strict Pydantic v2 models (`Candle`, `PredictRequest`, `PredictResponse`, `HealthResponse`) matching `docs/ARCHITECTURE.md` 100% (`extra="forbid"`, `allow_inf_nan=False`).
  - `brain/predictor.py`: `prepare_kronos_inputs()` producing `(df, x_timestamp, y_timestamp)` with `TIMEFRAME_FREQ_MAP`, and `KronosPredictorService` loading model & tokenizer once in FastAPI `lifespan` with `max_context=2048` and `torch.inference_mode()`.
  - `brain/strategy.py`: Deterministic ATR, directional strength, path consistency, confidence (`[0.0, 1.0]`), and SL/TP formulas per `docs/skills/kronos-fastapi.md`.
  - `brain/main.py`: FastAPI app with `lifespan` startup loader, `GET /health`, and synchronous `POST /predict`.
  - Verification performed: `python3 -m py_compile` passed on all Python modules; Pydantic schema smoke test passed against the concrete payloads in `docs/ARCHITECTURE.md`. Full runtime/inference test not yet run (only `pydantic` is installed in the current system Python 3.15.3).

## [In Progress]

- None currently. `brain/` and `scripts/download_model.py` are code-complete and awaiting venv setup + offline weights download for live inference testing.

## [Next Steps]

1. **Environment & offline weights (`brain/` verification)**:
   - Create a Python virtual environment (recommend Python 3.10–3.12 for `torch`/`pandas==2.2.2` wheel compatibility), install `requirements.txt`, and run `python scripts/download_model.py`.
   - Start `uvicorn brain.main:app --host 127.0.0.1 --port 8000` and verify `GET /health` + `POST /predict` using the sample payload from `docs/ARCHITECTURE.md`.
2. **Implement `mql5/` (read `docs/skills/mql5-broker.md` first)**:
   - `mql5/Include/BrokerAdapter.mqh`: `GetFillingMode()`, `ValidateAndNormalizeStops()`, symbol spec helpers.
   - `mql5/Include/RiskManager.mqh`: `NormalizeLot()` and position limit checks (`MagicNumber`).
   - `mql5/Include/ApiClient.mqh`: `WebRequest` POST client (`3000 ms` timeout), JSON codec matching `docs/ARCHITECTURE.md`, fail-safe `HOLD`.
   - `mql5/Experts/KronosAutoTrader.mq5`: `OnNewBar` trigger, `MagicNumber` idempotency guard, `CopyRates`, API call, order execution.
3. **Startup & README**:
   - Complete `scripts/start_system.bat` and `README.md` (including MT5 `WebRequest` whitelist setup).
   - Add `.gitignore` covering `weights/`, `.env`, `logs/`, and `__pycache__/`.
4. **End-to-End Verification**:
   - Compile `KronosAutoTrader.mq5` in MetaEditor and test on Exness and XM demo accounts.

## [Decision Log]

- **2026-12-19 — Vendor-Neutral Agent Governance**: Chose `AGENTS.md` as the single master rule file, with `CLAUDE.md` and `GEMINI.md` as minimal redirect stubs so Claude Code, OpenAI Codex, and Gemini share identical rules and context.
- **2026-12-19 — Monolith Layout**: Kept `brain/` (Python FastAPI + Kronos-mini) and `mql5/` (MT5 EA) inside one repository to keep the API contract synchronized atomically.
- **2026-12-19 — API Contract & Safety Guardrails**: Standardized `POST /predict` with fail-safe `HOLD` on timeout (`> 3000 ms`), errors, or `confidence < 0.65`, plus `OnNewBar` and `MagicNumber` idempotency.
- **2026-12-19 — Filename Confirmed**: `mql5/Experts/ronosAutoTrader.mq5` renamed to `mql5/Experts/KronosAutoTrader.mq5`.
- **2026-12-19 — Vendored `shiyu-coder/Kronos` Core**: Copied official `model/__init__.py`, `model/kronos.py`, and `model/module.py` directly into `brain/kronos_core/` (with `model.py` re-exports) so `brain/` has zero external repo path dependencies.
- **2026-12-19 — Strict Pydantic Contract**: Enabled `extra="forbid"` and `allow_inf_nan=False` in `brain/schemas.py` to catch schema drift and non-finite floats immediately.
