"""Smoke-test POST /predict with 400 synthetic OHLCV candles and measure latency."""

from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import json
import random
import sys
import time
import urllib.error
import urllib.request

TIMEFRAME_MINUTES = {
    "M1": 1,
    "M5": 5,
    "M15": 15,
    "M30": 30,
    "H1": 60,
    "H4": 240,
    "D1": 1440,
}

EXPECTED_KEYS = {"action", "sl", "tp", "confidence"}
VALID_ACTIONS = {"BUY", "SELL", "HOLD"}


def build_synthetic_candles(
    count: int = 400,
    timeframe: str = "M15",
    start_price: float = 2650.0,
    seed: int = 42,
) -> list[dict]:
    """Generate monotonically ordered closed OHLCV candles (oldest -> newest)."""
    step_minutes = TIMEFRAME_MINUTES.get(timeframe.upper())
    if step_minutes is None:
        raise ValueError(f"Unsupported timeframe: {timeframe}")

    rng = random.Random(seed)
    now = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    # Snap down to timeframe boundary and end on the last closed bar
    last_bar_time = now - timedelta(minutes=step_minutes)
    first_bar_time = last_bar_time - timedelta(minutes=step_minutes * (count - 1))

    candles: list[dict] = []
    price = start_price

    for i in range(count):
        ts = first_bar_time + timedelta(minutes=step_minutes * i)
        open_p = price
        drift = rng.uniform(-2.2, 2.4)
        close_p = max(1.0, open_p + drift)
        wick_up = rng.uniform(0.2, 1.8)
        wick_down = rng.uniform(0.2, 1.8)
        high_p = max(open_p, close_p) + wick_up
        low_p = max(0.01, min(open_p, close_p) - wick_down)
        volume = round(rng.uniform(500.0, 2500.0), 2)

        candles.append(
            {
                "timestamp": ts.strftime("%Y-%m-%dT%H:%M:%SZ"),
                "open": round(open_p, 2),
                "high": round(high_p, 2),
                "low": round(low_p, 2),
                "close": round(close_p, 2),
                "volume": volume,
            }
        )
        price = close_p

    return candles


def validate_response(data: object) -> list[str]:
    """Validate response JSON strictly against docs/ARCHITECTURE.md."""
    errors: list[str] = []
    if not isinstance(data, dict):
        return ["Response body is not a JSON object"]

    keys = set(data.keys())
    if keys != EXPECTED_KEYS:
        errors.append(f"Unexpected keys: got {sorted(keys)}, expected {sorted(EXPECTED_KEYS)}")

    action = data.get("action")
    if action not in VALID_ACTIONS:
        errors.append(f"Invalid action: {action!r}")

    for num_key in ("sl", "tp", "confidence"):
        val = data.get(num_key)
        if not isinstance(val, (int, float)) or isinstance(val, bool):
            errors.append(f"Field {num_key!r} must be a number, got {type(val).__name__}")
        elif val < 0.0:
            errors.append(f"Field {num_key!r} must be >= 0.0, got {val}")

    conf = data.get("confidence")
    if isinstance(conf, (int, float)) and not isinstance(conf, bool):
        if not (0.0 <= conf <= 1.0):
            errors.append(f"Field 'confidence' must be in [0.0, 1.0], got {conf}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Smoke-test Kronos FastAPI POST /predict.")
    parser.add_argument("--url", default="http://127.0.0.1:8000/predict", help="Predict endpoint URL.")
    parser.add_argument("--symbol", default="XAUUSDm", help="Broker symbol string.")
    parser.add_argument("--timeframe", default="M15", help="Timeframe (M1/M5/M15/M30/H1/H4/D1).")
    parser.add_argument("--bars", type=int, default=400, help="Number of synthetic candles (1..2048).")
    parser.add_argument("--timeout", type=float, default=10.0, help="HTTP request timeout in seconds.")
    args = parser.parse_args()

    candles = build_synthetic_candles(count=args.bars, timeframe=args.timeframe)
    payload = {
        "symbol": args.symbol,
        "timeframe": args.timeframe.upper(),
        "candles": candles,
    }
    body = json.dumps(payload).encode("utf-8")

    req = urllib.request.Request(
        args.url,
        data=body,
        headers={"Content-Type": "application/json", "Accept": "application/json"},
        method="POST",
    )

    print(f"[test_predict] POST {args.url} | symbol={args.symbol} tf={args.timeframe} bars={len(candles)}")
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=args.timeout) as resp:
            status = resp.status
            raw = resp.read().decode("utf-8")
    except urllib.error.HTTPError as exc:
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        detail = exc.read().decode("utf-8", errors="replace")
        print(f"[test_predict] HTTP ERROR {exc.code} in {elapsed_ms:.1f} ms: {detail}")
        return 1
    except urllib.error.URLError as exc:
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        print(f"[test_predict] CONNECTION FAILED in {elapsed_ms:.1f} ms: {exc.reason}")
        return 1

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    print(f"[test_predict] HTTP {status} in {elapsed_ms:.1f} ms")
    print(f"[test_predict] Raw response: {raw}")

    if elapsed_ms > 3000.0:
        print("[test_predict] WARNING: Latency exceeded MT5 3000 ms timeout budget!")

    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError as exc:
        print(f"[test_predict] INVALID JSON: {exc}")
        return 1

    errors = validate_response(parsed)
    if errors:
        print("[test_predict] SCHEMA VALIDATION FAILED:")
        for err in errors:
            print(f"  - {err}")
        return 1

    print("[test_predict] PASS: Response matches docs/ARCHITECTURE.md schema.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
