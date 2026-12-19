# AGENTS.md — `kronos-mt5-autotrader`

> **Quick Start Command for New Agents**
> Before inspecting, planning, or editing any code, read these files **in exact order**:
> 1. `AGENTS.md` (this file — master rules, anti-patterns, and workflow)
> 2. `docs/PROGRESS.md` (current status, next steps, and prior decisions)
> 3. `docs/ARCHITECTURE.md` (end-to-end data flow, fail-safe, idempotency, and strict JSON API contract)
> 4. Domain skill **before touching code in that folder**:
>    - Editing `brain/` -> read `docs/skills/kronos-fastapi.md`
>    - Editing `mql5/` -> read `docs/skills/mql5-broker.md`

Master instruction file for all AI coding agents (Claude Code, OpenAI Codex, Gemini, etc.).
Always read and follow this document before taking any action in this repository.

## 1. Project Overview (Monolith Architecture)

`kronos-mt5-autotrader` is an automated trading monolith for MetaTrader 5 (MT5) supporting both **Exness** and **XM** brokers.

```text
KronosQuant/
├── AGENTS.md                   # Master vendor-neutral rules (this file)
├── CLAUDE.md                   # Minimal redirect stub -> AGENTS.md
├── GEMINI.md                   # Minimal redirect stub -> AGENTS.md
├── README.md                   # Project introduction & setup guide
├── requirements.txt            # Python dependencies
├── .env                        # Runtime environment variables (gitignored)
├── brain/                      # Python FastAPI AI inference server (Kronos-mini)
│   ├── main.py                 # FastAPI app & lifespan model loader
│   ├── config.py               # Settings & model/device configuration
│   ├── schemas.py              # Pydantic Request/Response schemas (API contract)
│   ├── predictor.py            # Kronos-mini & Kronos-Tokenizer-2k wrapper
│   ├── strategy.py             # Deterministic signal conversion (BUY/SELL/HOLD, SL, TP, confidence)
│   └── kronos_core/
│       └── model.py            # Kronos model architecture / loading helpers
├── mql5/                       # MetaTrader 5 Expert Advisor & includes
│   ├── Experts/
│   │   └── KronosAutoTrader.mq5 # Main EA (OnNewBar trigger, MagicNumber guard, order execution)
│   └── Include/
│       ├── ApiClient.mqh       # HTTP WebRequest client (3000ms timeout, fail-safe HOLD, JSON codec)
│       ├── BrokerAdapter.mqh   # Exness/XM _Symbol, GetFillingMode(), stops level & symbol specs
│       └── RiskManager.mqh     # NormalizeLot(), risk % sizing, SL/TP validation
├── scripts/
│   ├── download_model.py       # Download Kronos-mini & tokenizer weights
│   └── start_system.bat        # Local startup script (Windows)
├── weights/                    # Cached local model weights (gitignored)
├── logs/                       # Runtime logs (gitignored)
└── docs/
    ├── ARCHITECTURE.md         # System data flow, guardrails & strict JSON API contract
    ├── PROGRESS.md             # Cross-agent handoff log & decision history
    └── skills/
        ├── mql5-broker.md      # Required skill for mql5/ changes
        └── kronos-fastapi.md   # Required skill for brain/ changes
```

- **`brain/`**: Python FastAPI service hosting `NeoQuasar/Kronos-mini` (`max_context=2048`) with `NeoQuasar/Kronos-Tokenizer-2k` (from `shiyu-coder/Kronos`).
- **`mql5/`**: MT5 Expert Advisor (MQL5) that triggers once per closed candle (`OnNewBar`), sends historical OHLCV data via `WebRequest` to FastAPI, and executes trades on Exness or XM.

## 2. Mandatory Skill Invocation Rules

Before creating or editing code in either domain, you **MUST** read the corresponding skill file first:

1. **Before touching anything in `mql5/`**: Read [`docs/skills/mql5-broker.md`](docs/skills/mql5-broker.md).
2. **Before touching anything in `brain/`**: Read [`docs/skills/kronos-fastapi.md`](docs/skills/kronos-fastapi.md).

Do not skip these reads or assume broker/model conventions from memory.

## 3. Strict API Contract & Safety Rules

- All HTTP communication between `mql5/` and `brain/` **MUST** conform exactly to the JSON Request and Response schemas in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
- **Never rename, remove, or change the type of any JSON field unilaterally.**
- If a schema change is genuinely required:
  1. Propose and document the change in `docs/ARCHITECTURE.md` first.
  2. Update `brain/schemas.py` and `mql5/Include/ApiClient.mqh` together in the same change.
  3. Record the rationale in `[Decision Log]` inside `docs/PROGRESS.md`.
- **Fail-Safe Default**: Any server error, HTTP timeout (`> 3s` / `3000 ms`), JSON parse error, or `confidence < 0.65` MUST resolve to `HOLD` on the MT5 side.
- **Idempotency**: EA MUST evaluate and send requests only once per closed bar (`OnNewBar`) and MUST check existing open positions filtered by `_Symbol` and `MagicNumber`.

## 4. Strict Anti-Patterns (Forbidden Actions)

AI agents are **strictly forbidden** from doing any of the following:

- **NO long `Sleep()` calls in MQL5** that block the main EA thread (especially inside `OnTick()` or retry loops).
- **NO reloading the Kronos model or tokenizer inside a FastAPI request handler.** Weights MUST load once at startup inside FastAPI `lifespan`.
- **NO vendor-specific config, rule, or instruction files** (e.g., do not create separate `.cursorrules`, duplicate rule files, or agent-specific forks of `AGENTS.md`). Keep `CLAUDE.md` and `GEMINI.md` strictly as minimal redirect stubs to `AGENTS.md`.
- **NO hardcoded broker symbol names** (never write `"XAUUSD"`, `"EURUSDm"`, etc. in logic — always use `_Symbol`).
- **NO hardcoded `OrderFillingMode`** (never assume `ORDER_FILLING_FOK` or `ORDER_FILLING_IOC` — always use `GetFillingMode(_Symbol)`).
- **NO sending unvalidated SL/TP or raw lot sizes** (always pass through `SYMBOL_TRADE_STOPS_LEVEL` check and `NormalizeLot()`).
- **NO opening orders without `OnNewBar` and `MagicNumber` position checks.**
- **NO executing trades when `WebRequest` fails, times out (`> 3000 ms`), or `confidence < 0.65`.**
- **NO committing** `weights/`, `.env`, or `logs/`, and **NO fabricating** test/compilation results.

## 5. Handoff Protocol (Multi-AI Continuity)

To allow seamless handoffs between Claude Code, OpenAI Codex, and Gemini:

1. **At the start of a session**: Follow the **Quick Start Command for New Agents** at the top of this file.
2. **At the end of every task or session**: Update [`docs/PROGRESS.md`](docs/PROGRESS.md) with:
   - `[Done]`: Completed files, features, or fixes (with date/summary).
   - `[In Progress]`: Anything partially implemented or awaiting verification.
   - `[Next Steps]`: Concrete, ordered follow-up actions for the next agent.
   - `[Decision Log]`: Architectural or convention decisions and their reasoning.
3. Keep updates concise and factual so the next agent can resume immediately without re-scanning the entire codebase.

## 6. General Engineering Guardrails

- Keep changes strictly scoped to the current task.
- Never hardcode API secrets or absolute local paths.
- Keep cross-file contracts synchronized within the same change.
