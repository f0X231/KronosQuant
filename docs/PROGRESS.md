# Progress & Handoff Log — `kronos-mt5-autotrader`

> **Protocol**: Every AI agent must update this file before ending a task or session (see `AGENTS.md`).

## [Done]

- **Initial repository scaffold** (2026-12-19):
  - Created monolith directory structure: `brain/`, `brain/kronos_core/`, `mql5/Experts/`, `mql5/Include/`, `scripts/`, `weights/`, `logs/`, `docs/skills/`.
- **Vendor-neutral Multi-AI documentation system** (2026-12-19):
  - Created `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `docs/ARCHITECTURE.md`, `docs/PROGRESS.md`, `docs/skills/mql5-broker.md`, and `docs/skills/kronos-fastapi.md`.
- **EA filename fix & technical governance upgrade** (2026-12-19):
  - Renamed `mql5/Experts/ronosAutoTrader.mq5` -> `mql5/Experts/KronosAutoTrader.mq5`.
  - Upgraded `AGENTS.md` (Quick Start + Anti-Patterns), `docs/ARCHITECTURE.md` (fail-safe `> 3s`/`< 0.65` + idempotency + JSON examples), `docs/skills/mql5-broker.md`, and `docs/skills/kronos-fastapi.md`.
- **Python AI Server (`brain/` & `scripts/download_model.py`) implemented** (2026-12-19):
  - Updated `requirements.txt`, vendored `shiyu-coder/Kronos` into `brain/kronos_core/`, created `scripts/download_model.py`, and implemented `config.py`, `schemas.py`, `predictor.py`, `strategy.py`, and `main.py`.
- **MQL5 Expert Advisor (`mql5/`) & smoke-test script implemented** (2026-12-19):
  - `mql5/Include/BrokerAdapter.mqh`: `SymbolSpecs`, `LoadSymbolSpecs()`, `NormalizePrice()`, `GetFillingMode()` (bitmask `FOK`/`IOC` -> prevent Error `10030`), `ValidateAndNormalizeStops()` (`SYMBOL_TRADE_STOPS_LEVEL` -> prevent Error `10016`), `TimeframeToApiString()`.
  - `mql5/Include/RiskManager.mqh`: `GetVolumeDigits()`, `NormalizeLot()` (risk % + `STEP`/`MIN`/`MAX`, rounded down), `CountOpenPositions()` (`_Symbol` + `MagicNumber`).
  - `mql5/Include/ApiClient.mqh`: `KronosSignal`, `FormatIsoUtc()`, `BuildPredictRequestJson()` (closed bars `start_pos=1`, oldest -> newest, strict schema), `ParsePredictResponse()`, `PostJson()` (`3000 ms` timeout, strips trailing null byte), `FetchKronosSignal()` with mandatory fail-safe `HOLD` on error/timeout/`confidence < 0.65`.
  - `mql5/Experts/KronosAutoTrader.mq5`: Configurable inputs (`ApiUrl`, `LookbackBars=400`, `RiskPercent=1.0`, `MinConfidence=0.65`, `MagicNumber=202601`, `MaxOpenPositions=1`, `RequestTimeoutMs=3000`), `IsNewBar()` idempotency gate, `CountOpenPositions()` guard, `CTrade` execution with dynamic filling mode & detailed logging. No `Sleep()` or hardcoded symbols.
  - `scripts/test_predict.py`: Stdlib-only smoke test generating 400 synthetic OHLCV candles, posting to `http://127.0.0.1:8000/predict`, reporting latency in ms (warns if `> 3000 ms`), and validating response schema against `docs/ARCHITECTURE.md`.
  - Verification performed: `py_compile` + `PredictRequest` validation passed for `scripts/test_predict.py` (400 bars); grep confirmed zero forbidden `Sleep(` or hardcoded symbol literals in `mql5/`. Not yet compiled in MetaEditor (macOS environment without MetaEditor) or tested against a live FastAPI server.

## [In Progress]

- None currently. Both `brain/` and `mql5/` are code-complete and awaiting runtime environment setup, MetaEditor compilation, and demo-account verification.

## [Next Steps]

1. **Startup script, `.gitignore`, & `README.md`**:
   - Complete `scripts/start_system.bat` and `README.md` (including MT5 `WebRequest` URL whitelist setup).
   - Add `.gitignore` covering `weights/`, `.env`, `logs/`, and `__pycache__/`.
2. **Verify Python AI Server**:
   - Create a Python 3.10–3.12 venv, run `pip install -r requirements.txt` and `python scripts/download_model.py`.
   - Start `uvicorn brain.main:app --host 127.0.0.1 --port 8000`.
   - Run `python scripts/test_predict.py` and confirm HTTP 200, valid JSON, and latency `< 3000 ms`.
3. **Compile & Test EA in MT5**:
   - Copy `mql5/` into MT5 terminal Data Folder (`MQL5/Experts/` and `MQL5/Include/`).
   - Compile `KronosAutoTrader.mq5` in MetaEditor (confirm 0 errors).
   - Whitelist `http://127.0.0.1:8000` in **Tools -> Options -> Expert Advisors**.
   - Test on Exness (`XAUUSDm`) and XM (`EURUSD#`) demo accounts.

## [Decision Log]

- **2026-12-19 — Vendor-Neutral Agent Governance**: Chose `AGENTS.md` as master rule file with minimal redirect stubs `CLAUDE.md` and `GEMINI.md`.
- **2026-12-19 — Monolith Layout & Vendored Kronos Core**: Kept `brain/` (with `shiyu-coder/Kronos` vendored into `brain/kronos_core/`) and `mql5/` in one repository to keep the API contract synchronized.
- **2026-12-19 — Strict API Contract & Fail-Safe**: Standardized `POST /predict` with fail-safe `HOLD` on timeout (`> 3000 ms`), errors, or `confidence < 0.65`, plus `OnNewBar` and `MagicNumber` idempotency.
- **2026-12-19 — Stdlib-Only Smoke Test**: Built `scripts/test_predict.py` using only Python stdlib (`urllib`, `json`, `time`) so it runs in any environment without extra packages.
- **2026-12-19 — Strict BUY/SELL Stop Checks**: In `BrokerAdapter.mqh`, `ValidateAndNormalizeStops()` checks `BUY` SL against `Bid` and `SELL` SL against `Ask` (plus side sanity vs entry price) to reduce Error `10016` during live spreads.
