# FxliteAlchemy

Native Elixir client for the FXCM fxlite (FXConnectLite/PDAS) trading
platform protocol — the same backend that powers the FXCM web platform.
Implements the wire protocol directly with zero dependencies beyond OTP:
no ForexConnect SDK, no NIFs, no ports.

## Capabilities

- Terminal discovery via `Hosts.jsp`
- Two-step salted `BE` logon against the trading terminal
- Continuous `U54` long polling for asynchronous server messages
- Historical candles (`V`/`U55`) with transparent multi-batch windowing,
  bid and ask OHLC plus tick volume, from 1-minute to monthly timeframes
  (composite timeframes such as `4h` included)
- Session pooling keyed by server, user, and connection name

## Usage

```elixir
{:ok, session} =
  FxliteAlchemy.connect(
    url: "https://www.fxcorporate.com",
    username: "demo_user",
    password: "secret",
    connection_name: "Demo"
  )

{:ok, candles} =
  FxliteAlchemy.get_candles(session, "EUR/USD", "1h",
    from: ~U[2026-07-01 00:00:00Z],
    to: ~U[2026-07-21 00:00:00Z]
  )

FxliteAlchemy.disconnect(session)
```

For repeated fetches, prefer the pool:

```elixir
{:ok, session} =
  FxliteAlchemy.SessionPool.checkout(
    url: "https://www.fxcorporate.com",
    username: "demo_user",
    password: "secret",
    connection_name: "Demo"
  )
```

## Verification

`scripts/history_poc.exs` logs into an environment and fetches a candle
window end to end:

```bash
FXLITE_USER=demo_user FXLITE_PASSWORD=secret FXLITE_CONNECTION=Demo \
  FXLITE_URL=https://www.fxcorporate.com mix run scripts/history_poc.exs
```

Note that fxlite platform logins may displace an active FXCM web platform
session for the same account.
