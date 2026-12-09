import os
import platform
import secrets
import time
from typing import Annotated, Literal

from fastapi import Depends, FastAPI, Header, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel, ConfigDict, Field, field_validator


def _required_secret(name: str) -> str:
    value = os.getenv(name, "").strip()
    if len(value) < 32:
        raise RuntimeError(f"{name} must be set to a random value of at least 32 characters.")
    return value


API_TOKEN = _required_secret("MT5_API_TOKEN")
PUSH_TOKEN = _required_secret("MT5_PUSH_TOKEN")
ALLOWED_ORIGINS = [
    origin.strip()
    for origin in os.getenv("MT5_ALLOWED_ORIGINS", "http://localhost:5173").split(",")
    if origin.strip()
]
SNAPSHOT_TTL_SECONDS = 12

Mode = Literal["demo", "real"]
Timeframe = Literal["M1", "M5", "M15", "M30", "H1", "H4", "D1"]


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Account(StrictModel):
    login: int
    name: str
    company: str
    server: str
    currency: str
    mode: Mode
    balance: float
    equity: float
    profit: float
    margin: float
    margin_free: float
    margin_level: float
    leverage: int
    trade_allowed: bool


class Position(StrictModel):
    ticket: int
    symbol: str
    side: Literal["BUY", "SELL"]
    volume: float
    price_open: float
    price_current: float
    sl: float
    tp: float
    digits: int
    profit: float
    swap: float
    time: str


class Quote(StrictModel):
    symbol: str
    available: bool
    error: str | None = None
    digits: int
    bid: float
    ask: float
    spread_points: float
    day_open: float
    day_high: float
    day_low: float
    change_pct: float
    description: str
    time: str


class Candle(StrictModel):
    time: str
    open: float
    high: float
    low: float
    close: float
    volume: int


class Chart(StrictModel):
    symbol: str
    timeframe: Timeframe
    digits: int
    available: bool
    candles: list[Candle] = Field(max_length=100)


class HistoryPoint(StrictModel):
    date: str
    daily_pnl: float
    cumulative_pnl: float


class Deal(StrictModel):
    ticket: int
    symbol: str
    side: Literal["BUY", "SELL"]
    volume: float
    price: float
    profit: float
    time: str
    status: str


class Snapshot(StrictModel):
    mode: Mode
    account: Account
    positions: list[Position] = Field(max_length=1000)
    quotes: list[Quote] = Field(max_length=30)
    chart: Chart
    daily_pnl: float
    history: list[HistoryPoint] = Field(max_length=7)
    deals: list[Deal] = Field(max_length=100)
    updated_at: str


def _valid_symbol(value: str) -> str:
    normalized = value.strip().upper()
    if not normalized or len(normalized) > 32:
        raise ValueError("Symbols must contain 1 to 32 characters.")
    if any(char not in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-" for char in normalized):
        raise ValueError("Symbols may only contain letters, numbers, '.', '_' or '-'.")
    return normalized


class DashboardConfig(StrictModel):
    mode: Mode
    symbols: list[str] = Field(min_length=1, max_length=20)
    chart_symbol: str
    timeframe: Timeframe

    @field_validator("symbols")
    @classmethod
    def validate_symbols(cls, values: list[str]) -> list[str]:
        normalized = list(dict.fromkeys(_valid_symbol(value) for value in values))
        if not normalized:
            raise ValueError("At least one symbol is required.")
        return normalized

    @field_validator("chart_symbol")
    @classmethod
    def validate_chart_symbol(cls, value: str) -> str:
        return _valid_symbol(value)


app = FastAPI(title="TradePilot MT5 Read-Only Bridge", version="2.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=ALLOWED_ORIGINS,
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["Authorization", "Content-Type"],
)

_snapshot: Snapshot | None = None
_snapshot_received_at = 0.0
_dashboard_config = DashboardConfig(
    mode="demo",
    symbols=["EURUSD", "GBPUSD", "USDJPY", "XAUUSD"],
    chart_symbol="EURUSD",
    timeframe="H1",
)


def _check_bearer(header: str | None, expected: str) -> None:
    supplied = header.removeprefix("Bearer ").strip() if header else ""
    if not secrets.compare_digest(supplied, expected):
        raise HTTPException(status_code=401, detail="Invalid or missing API token.")


def require_api_token(
    authorization: Annotated[str | None, Header()] = None,
) -> None:
    _check_bearer(authorization, API_TOKEN)


def require_push_token(
    authorization: Annotated[str | None, Header()] = None,
) -> None:
    _check_bearer(authorization, PUSH_TOKEN)


def _fresh_snapshot() -> Snapshot:
    if _snapshot is None or time.monotonic() - _snapshot_received_at > SNAPSHOT_TTL_SECONDS:
        raise HTTPException(
            status_code=503,
            detail="No fresh MT5 snapshot. Check that the terminal EA is running.",
        )
    return _snapshot


@app.get("/health")
def health() -> dict[str, object]:
    fresh = (
        _snapshot is not None
        and time.monotonic() - _snapshot_received_at <= SNAPSHOT_TTL_SECONDS
    )
    return {
        "status": "ok",
        "platform": platform.system(),
        "ea_connected": fresh,
        "auth_required": True,
    }


@app.post("/api/mt5/config", dependencies=[Depends(require_api_token)])
def set_dashboard_config(config: DashboardConfig) -> dict[str, str]:
    global _dashboard_config
    _dashboard_config = config
    return {"status": "saved"}


@app.get(
    "/api/mt5/ea-config",
    response_class=PlainTextResponse,
    dependencies=[Depends(require_push_token)],
)
def get_ea_config() -> str:
    return "|".join(
        [
            _dashboard_config.chart_symbol,
            _dashboard_config.timeframe,
            ",".join(_dashboard_config.symbols),
        ]
    )


@app.post("/api/mt5/push", dependencies=[Depends(require_push_token)])
def receive_snapshot(snapshot: Snapshot) -> dict[str, str]:
    global _snapshot, _snapshot_received_at
    if snapshot.mode != snapshot.account.mode:
        raise HTTPException(status_code=422, detail="Snapshot mode does not match the MT5 account.")
    _snapshot = snapshot
    _snapshot_received_at = time.monotonic()
    return {"status": "received"}


@app.get("/api/mt5/dashboard", dependencies=[Depends(require_api_token)])
def get_dashboard(mode: Mode = Query(...)) -> dict[str, object]:
    snapshot = _fresh_snapshot()
    if snapshot.mode != mode:
        raise HTTPException(
            status_code=409,
            detail=f"Selected {mode.upper()} mode does not match the active {snapshot.mode.upper()} MT5 account.",
        )
    return snapshot.model_dump(mode="json")


@app.post("/api/mt5/connect", dependencies=[Depends(require_api_token)])
def connect_dashboard(mode: Mode = Query(...)) -> dict[str, object]:
    return get_dashboard(mode)


@app.post("/api/mt5/logout", dependencies=[Depends(require_api_token)])
def clear_dashboard_snapshot() -> dict[str, str]:
    global _snapshot, _snapshot_received_at
    _snapshot = None
    _snapshot_received_at = 0.0
    return {"status": "dashboard_disconnected"}
