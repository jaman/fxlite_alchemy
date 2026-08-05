defmodule FxliteAlchemy do
  @moduledoc """
  Native Elixir client for the FXCM fxlite (FXConnectLite/PDAS) platform.

  Implements the wire protocol directly — Hosts.jsp terminal discovery,
  salted `BE` logon, `U54` long polling, and `V`/`U55` price history.

  ## Examples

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
  """

  alias FxliteAlchemy.PriceHistory.Candle
  alias FxliteAlchemy.Session

  @doc """
  Start a session and block until login completes.
  """
  @spec connect(keyword()) :: {:ok, pid()} | {:error, term()}
  def connect(opts) do
    timeout = Keyword.get(opts, :login_timeout, 30_000)

    with {:ok, session} <- Session.start_link(opts) do
      case Session.await_login(session, timeout) do
        :ok ->
          {:ok, session}

        {:error, reason} ->
          GenServer.stop(session)
          {:error, reason}
      end
    end
  end

  @doc """
  Fetch historical candles for a symbol. See `FxliteAlchemy.Session.get_candles/4`.
  """
  @spec get_candles(GenServer.server(), String.t(), String.t(), keyword()) ::
          {:ok, [Candle.t()]} | {:error, term()}
  defdelegate get_candles(session, symbol, timeframe, opts), to: Session

  @spec disconnect(GenServer.server()) :: :ok
  def disconnect(session), do: GenServer.stop(session)
end
