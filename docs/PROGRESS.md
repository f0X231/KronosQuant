# Progress & Handoff Log — `kronos-mt5-autotrader`

> **Protocol**: Every AI agent must update this file before ending a task or session (see `AGENTS.md`).

## [Done]

- **Initial repository scaffold** (2026-12-19):
  - Created monolith directory structure: `brain/`, `brain/kronos_core/`, `mql5/Experts/`, `mql5/Include/`, `scripts/`, `weights/`, `logs/`, `docs/skills/`.
  - Created placeholder files for `brain/`, `mql5/`, and `scripts/`.
- **Vendor-neutral Multi-AI documentation system** (2026-12-19):
  - Created `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`, `docs/skills/mql5-broker.md`, and `docs/skills/kronos-fastapi.md`.
- **EA filename fix** (2026-12-19):
  - User renamed `mql5/Experts/ronosAutoTrader.mq5` -> `mql5/Experts/KronosAutoTrader.mq5`. Verified on disk.
- **Technical governance upgrade** (2026-12-19):
  - `AGENTS.md`: Added `Quick Start Command for New Agents` at the top, explicit `Strict Anti-Patterns (Forbidden Actions)`, and updated tree to `KronosAutoTrader.mq5`.
  - `docs/ARCHITECTURE.md`: Added concrete JSON payload examples, strict fail-safe rules (down/timeout `> 3s` / `confidence < 0.65` -> `HOLD`), and idempotency rules (`OnNewBar` + `MagicNumber`).
  - `docs/skills/mql5-broker.md`: Added production MQL5 reference snippets for `GetFillingMode()` (bitmask `FOK`/`IOC`, prevent Error `10030`), `NormalizeLot()` (risk % + `STEP`/`MIN`/`MAX`), `ValidateAndNormalizeStops()` (`SYMBOL_TRADE_STOPS_LEVEL`, prevent Error `10016`), and `OnNewBar` + `MagicNumber` helpers.
  - `docs/skills/kronos-fastapi.md`: Aligned strictly to `shiyu-coder/Kronos` (`KronosTokenizer.from_pretrained("NeoQuasar/Kronos-Tokenizer-2k")`, `Kronos.from_pretrained("NeoQuasar/Kronos-mini")`, `KronosPredictor(..., max_context=2048)`), specified all 3 `predict()` inputs (`df`, `x_timestamp`, `y_timestamp`), and added exact deterministic formulas for `action`, `sl`, `tp`, and `confidence`.

## [In Progress]

- None currently. Ready to begin implementation of `brain/` and `mql5/`.

## [Next Steps]

1. **Dependencies & config (`brain/` prep)**:
   - Populate `requirements.txt` (FastAPI, uvicorn, pydantic, pydantic-settings, pandas, numpy, torch, huggingface_hub / `shiyu-coder/Kronos` deps) and `.gitignore`.
   - Implement `scripts/download_model.py` to cache `NeoQuasar/Kronos-mini` and `NeoQuasar/Kronos-Tokenizer-2k` into `weights/`.
2. **Implement `brain/` (read `docs/skills/kronos-fastapi.md` first)**:
   - `brain/config.py`: Model IDs, `max_context=2048`, device selection, `pred_len`, `min_confidence=0.65`, ATR multipliers.
   - `brain/schemas.py`: Strict Pydantic models matching `docs/ARCHITECTURE.md`.
   - `brain/kronos_core/model.py` & `brain/predictor.py`: Exact `shiyu-coder/Kronos` loader and `df`/`x_timestamp`/`y_timestamp` builder.
   - `brain/strategy.py`: Deterministic signal, `sl`, `tp`, and `confidence` formulas.
   - `brain/main.py`: FastAPI app with `lifespan` startup loader, `POST /predict`, and `GET /health`.
3. **Implement `mql5/` (read `docs/skills/mql5-broker.md` first)**:
   - `mql5/Include/BrokerAdapter.mqh`: `GetFillingMode()`, `ValidateAndNormalizeStops()`, symbol spec helpers.
   - `mql5/Include/RiskManager.mqh`: `NormalizeLot()` and position limit checks (`MagicNumber`).
   - `mql5/Include/ApiClient.mqh`: `WebRequest` POST client (`3000 ms` timeout), JSON codec matching `docs/ARCHITECTURE.md`, fail-safe `HOLD`.
   - `mql5/Experts/KronosAutoTrader.mq5`: `OnNewBar` trigger, `MagicNumber` idempotency guard, `CopyRates`, API call, order execution.
4. **Startup & README**:
   - Complete `scripts/start_system.bat` and `README.md` (including MT5 `WebRequest` whitelist setup).
5. **Verification**:
   - Smoke-test `POST /predict` with concrete payload from `docs/ARCHITECTURE.md`.
   - Compile `KronosAutoTrader.mq5` in MetaEditor and test on Exness and XM demo accounts.

## [Decision Log]

- **2026-12-19 — Vendor-Neutral Agent Governance**: Chose `AGENTS.md` as the single master rule file, with `CLAUDE.md` and `GEMINI.md` as minimal redirect stubs so Claude Code, OpenAI Codex, and Gemini share identical rules and context.
- **2026-12-19 — Monolith Layout**: Kept `brain/` (Python FastAPI + Kronos-mini) and `mql5/` (MT5 EA) inside one repository to keep the API contract synchronized atomically.
- **2026-12-19 — API Contract & Safety Guardrails**: Standardized `POST /predict` with fail-safe `HOLD` on timeout (`> 3000 ms`), errors, or `confidence < 0.65`, plus `OnNewBar` and `MagicNumber` idempotency.
- **2026-12-19 — Filename Confirmed**: `mql5/Experts/ronosAutoTrader.mq5` renamed to `mql5/Experts/KronosAutoTrader.mq5`.
- **2026-12-19 — Exact Kronos API & Strategy Formulas**: Locked `brain/` implementation to `shiyu-coder/Kronos` (`KronosTokenizer`, `Kronos`, `KronosPredictor` with `df`, `x_timestamp`, `y_timestamp`) and deterministic ATR-based SL/TP/confidence math.
