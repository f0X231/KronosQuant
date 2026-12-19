# AGENTS.md — `kronos-mt5-autotrader`

Master instruction file for all AI coding agents (Claude Code, OpenAI Codex, Gemini, etc.).
Always read and follow this document before inspecting, planning, or modifying any code in this repository.

## 1. Project Overview (Monolith Architecture)

`kronos-mt5-autotrader` is an automated trading monolith for MetaTrader 5 (MT5) supporting both **Exness** and **XM** brokers.

```text
KronosQuant/
├── AGENTS.md                  # Master vendor-neutral rules (this file)
├── CLAUDE.md                  # Redirect stub -> AGENTS.md
├── GEMINI.md                  # Redirect stub -> AGENTS.md
├── README.md                  # Project introduction & setup guide
├── requirements.txt           # Python dependencies
├── .env                       # Runtime environment variables
├── brain/                     # Python FastAPI AI inference server (Kronos-mini)
│   ├── main.py                # FastAPI app & lifespan model loader
│   ├── config.py              # Settings & model/device configuration
│   ├── schemas.py             # Pydantic Request/Response schemas (API contract)
│   ├── predictor.py           # Kronos-mini & tokenizer wrapper
│   ├── strategy.py            # Signal conversion (BUY/SELL/HOLD, SL, TP, confidence)
│   └── kronos_core/
│       └── model.py           # Kronos model architecture / loading helpers
├── mql5/                      # MetaTrader 5 Expert Advisor & includes
│   ├── Experts/
│   │   └── ronosAutoTrader.mq5 # Main EA (note: verify filename typo vs KronosAutoTrader.mq5)
│   └── Include/
│       ├── ApiClient.mqh      # HTTP WebRequest client & JSON codec
│       ├── BrokerAdapter.mqh  # Exness/XM symbol, filling mode, digits & contract helpers
│       └── RiskManager.mqh    # Position sizing, SL/TP validation & risk checks
├── scripts/
│   ├── download_model.py      # Download Kronos-mini & tokenizer weights
│   └── start_system.bat       # Local startup script (Windows)
├── weights/                   # Cached local model weights (gitignored)
├── logs/                      # Runtime logs
└── docs/
    ├── ARCHITECTURE.md        # System data flow & strict JSON API contract
    ├── PROGRESS.md            # Cross-agent handoff log & decision history
    └── skills/
        ├── mql5-broker.md     # Required skill for mql5/ changes
        └── kronos-fastapi.md  # Required skill for brain/ changes
```

- **`brain/`**: Python FastAPI service hosting `NeoQuasar/Kronos-mini` (`max_context=2048`) with `Kronos-Tokenizer-2k`.
- **`mql5/`**: MT5 Expert Advisor (MQL5) that triggers on candle close, sends historical OHLCV data via `WebRequest` to FastAPI, and executes trades on Exness or XM.

## 2. Mandatory Skill Invocation Rules

Before creating or editing code in either domain, you **MUST** read the corresponding skill file first:

1. **Before touching anything in `mql5/`**: Read [`docs/skills/mql5-broker.md`](docs/skills/mql5-broker.md).
2. **Before touching anything in `brain/`**: Read [`docs/skills/kronos-fastapi.md`](docs/skills/kronos-fastapi.md).

Do not skip these reads or assume broker/model conventions from memory.

## 3. Strict API Contract Rule

- All HTTP communication between `mql5/` and `brain/` **MUST** conform exactly to the JSON Request and Response schemas defined in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
- **Never rename, remove, or change the type of any JSON field unilaterally.**
- If a schema change is genuinely required:
  1. Propose and document the change in `docs/ARCHITECTURE.md` first.
  2. Update `brain/schemas.py` and `mql5/Include/ApiClient.mqh` together in the same change.
  3. Record the rationale in `[Decision Log]` inside `docs/PROGRESS.md`.

## 4. Handoff Protocol (Multi-AI Continuity)

To allow seamless handoffs between Claude Code, OpenAI Codex, and Gemini:

1. **At the start of a session**: Read `AGENTS.md`, `docs/PROGRESS.md`, and `docs/ARCHITECTURE.md` (when working across the API boundary).
2. **At the end of every task or session**: Update [`docs/PROGRESS.md`](docs/PROGRESS.md) with:
   - `[Done]`: Completed files, features, or fixes (with date/summary).
   - `[In Progress]`: Anything partially implemented or awaiting verification.
   - `[Next Steps]`: Concrete, ordered follow-up actions for the next agent.
   - `[Decision Log]`: Architectural or convention decisions and their reasoning.
3. Keep updates concise and factual so the next agent can resume immediately without re-scanning the entire codebase.

## 5. General Engineering Guardrails

- Keep changes strictly scoped to the current task.
- Never hardcode broker-specific symbol names (always use `_Symbol`), API secrets, or absolute local paths.
- Never commit model weights (`weights/`), `.env`, or runtime logs (`logs/`).
- Do not fabricate test results or claim MT5 compilation/runtime verification succeeded unless actually executed.
