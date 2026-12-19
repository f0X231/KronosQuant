# Progress & Handoff Log — `kronos-mt5-autotrader`

> **Protocol**: Every AI agent must update this file before ending a task or session (see `AGENTS.md`).

## [Done]

- **Initial repository scaffold** (2026-12-19):
  - Created monolith directory structure: `brain/`, `brain/kronos_core/`, `mql5/Experts/`, `mql5/Include/`, `scripts/`, `weights/`, `logs/`, `docs/skills/`.
  - Created placeholder files for `brain/` (`config.py`, `schemas.py`, `predictor.py`, `strategy.py`, `main.py`, `kronos_core/model.py`), `mql5/` (`Experts/ronosAutoTrader.mq5`, `Include/ApiClient.mqh`, `Include/BrokerAdapter.mqh`, `Include/RiskManager.mqh`), and `scripts/` (`download_model.py`, `start_system.bat`).
- **Vendor-neutral Multi-AI documentation system** (2026-12-19):
  - `AGENTS.md`: Master instructions, monolith layout, mandatory skill reads, strict API contract rule, and handoff protocol.
  - `CLAUDE.md` & `GEMINI.md`: Redirect stubs pointing to `AGENTS.md`.
  - `docs/ARCHITECTURE.md`: End-to-end MT5 <-> FastAPI <-> Kronos-mini data flow and strict JSON Request/Response schemas for `POST /predict`.
  - `docs/skills/mql5-broker.md`: Exness & XM compatibility rules and MQL5 patterns (`_Symbol`, filling mode detection, dynamic symbol specs, `WebRequest`).
  - `docs/skills/kronos-fastapi.md`: FastAPI lifespan loading for `NeoQuasar/Kronos-mini` + `Kronos-Tokenizer-2k`, DataFrame preparation, and signal conversion patterns.
  - `docs/PROGRESS.md`: Initial handoff log created.

## [In Progress]

- None currently. Ready to begin implementation of `brain/` and `mql5/`.

## [Next Steps]

1. **Dependencies & config (`brain/` prep)**:
   - Populate `requirements.txt` (FastAPI, uvicorn, pydantic, pydantic-settings, pandas, numpy, torch, huggingface_hub / Kronos deps) and `.env.example` / `.gitignore`.
   - Implement `scripts/download_model.py` to cache `NeoQuasar/Kronos-mini` and `NeoQuasar/Kronos-Tokenizer-2k` into `weights/`.
2. **Implement `brain/` (read `docs/skills/kronos-fastapi.md` first)**:
   - `brain/config.py`: Model paths, `max_context=2048`, device selection, strategy thresholds.
   - `brain/schemas.py`: Strict Pydantic models matching `docs/ARCHITECTURE.md`.
   - `brain/kronos_core/model.py` & `brain/predictor.py`: Model/tokenizer loading and forecast execution.
   - `brain/strategy.py`: Convert predicted OHLCV path into `action`, `sl`, `tp`, `confidence`.
   - `brain/main.py`: FastAPI app with `lifespan` startup loader, `POST /predict`, and `GET /health`.
3. **Implement `mql5/` (read `docs/skills/mql5-broker.md` first)**:
   - Confirm whether `mql5/Experts/ronosAutoTrader.mq5` should be renamed to `KronosAutoTrader.mq5` (currently missing leading `K`).
   - `mql5/Include/BrokerAdapter.mqh`: Dynamic `_Symbol`, filling mode auto-detection (prevent Error 10030), digits/contract/volume normalization.
   - `mql5/Include/RiskManager.mqh`: Lot calculation using dynamic contract size & tick value, SL/TP stop-level checks.
   - `mql5/Include/ApiClient.mqh`: `WebRequest` POST client, JSON serializer/parser matching `docs/ARCHITECTURE.md`, fail-safe `HOLD`.
   - `mql5/Experts/ronosAutoTrader.mq5`: New-bar trigger, `CopyRates`, API call, order execution.
4. **Startup & README**:
   - Complete `scripts/start_system.bat` and `README.md` (including MT5 `WebRequest` whitelist instructions).
5. **Verification**:
   - Smoke-test `POST /predict` with synthetic OHLCV payload.
   - Compile EA in MetaEditor and test on Exness and XM demo accounts.

## [Decision Log]

- **2026-12-19 — Vendor-Neutral Agent Governance**: Chose `AGENTS.md` as the single master rule file, with `CLAUDE.md` and `GEMINI.md` as minimal redirect stubs so Claude Code, OpenAI Codex, and Gemini share identical rules and context without drift.
- **2026-12-19 — Monolith Layout**: Kept `brain/` (Python FastAPI + Kronos-mini) and `mql5/` (MT5 EA) inside one repository to keep the API contract (`docs/ARCHITECTURE.md`) synchronized atomically.
- **2026-12-19 — API Contract**: Standardized `POST /predict` on `http://127.0.0.1:8000/predict` with `symbol`, `timeframe`, `candles[]` (`timestamp`, `open`, `high`, `low`, `close`, `volume`) in the request, and `action` (`BUY`/`SELL`/`HOLD`), `sl`, `tp`, `confidence` in the response.
- **2026-12-19 — Noted Filename**: Existing EA placeholder is named `mql5/Experts/ronosAutoTrader.mq5` (likely intended as `KronosAutoTrader.mq5`). Left unchanged pending explicit confirmation from user.
