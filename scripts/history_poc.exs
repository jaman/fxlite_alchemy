url = System.get_env("FXLITE_URL", "https://fxcorpx.fxcorporate.com")
username = System.get_env("FXLITE_USER", "vp_tsm4")
password = System.get_env("FXLITE_PASSWORD", "qauat")
connection = System.get_env("FXLITE_CONNECTION", "QAReal")
symbol = System.get_env("FXLITE_SYMBOL", "EUR/USD")
timeframe = System.get_env("FXLITE_TIMEFRAME", "1m")

Logger.configure(level: :debug)

to = DateTime.utc_now()
from = DateTime.add(to, -6 * 3600, :second)

IO.puts("== fxlite history PoC ==")
IO.puts("server: #{url}  connection: #{connection}  user: #{username}")
IO.puts("symbol: #{symbol}  timeframe: #{timeframe}  window: #{from} .. #{to}")
IO.puts("")

case FxliteAlchemy.connect(
       url: url,
       username: username,
       password: password,
       connection_name: connection
     ) do
  {:ok, session} ->
    IO.puts(">> logged in: #{inspect(FxliteAlchemy.Session.info(session))}")

    case FxliteAlchemy.get_candles(session, symbol, timeframe,
           from: from,
           to: to,
           quotes_count: 100
         ) do
      {:ok, candles} ->
        IO.puts(">> received #{length(candles)} candles")
        IO.inspect(List.first(candles), label: "oldest")
        IO.inspect(List.last(candles), label: "newest")

      {:error, reason} ->
        IO.puts(">> get_candles failed: #{inspect(reason)}")
    end

    FxliteAlchemy.disconnect(session)

  {:error, reason} ->
    IO.puts(">> login failed: #{inspect(reason)}")
end
