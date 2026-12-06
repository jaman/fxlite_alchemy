defmodule FxliteAlchemy.SessionTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.PriceHistory.Candle
  alias FxliteAlchemy.ScriptedTransport
  alias FxliteAlchemy.Session

  @config [
    url: "https://fxcorpx.fxcorporate.com",
    username: "vp_tsm4",
    password: "qauat",
    connection_name: "QAReal"
  ]

  defp start_session(transport_opts) do
    {:ok, transport} = ScriptedTransport.start_link(transport_opts)

    {:ok, session} =
      Session.start_link(@config ++ [http: {ScriptedTransport, transport}, request_timeout: 500])

    on_exit(fn ->
      if Process.alive?(session), do: GenServer.stop(session)
    end)

    {session, transport}
  end

  defp candle_line(time, price) do
    "#{time};#{price};#{price};#{price};#{price};#{price};#{price};#{price};#{price};10"
  end

  describe "login" do
    test "completes the two-step login against the trading terminal" do
      {session, _transport} = start_session([])

      assert Session.await_login(session) == :ok
      assert %{session_id: "TRADE_1", trader_id: "96282"} = Session.info(session)
    end

    test "reports login failures" do
      {session, _transport} = start_session(fail_login: true)

      assert {:error, reason} = Session.await_login(session)
      assert reason =~ "Login failed"
    end
  end

  describe "get_candles/4" do
    test "fetches a single batch delivered via the poll loop" do
      das =
        Enum.join(
          [candle_line("20260720-03:00:00", "1.1"), candle_line("20260720-04:00:00", "1.2")],
          "\n"
        )

      {session, _transport} = start_session(das_batches: [das])
      :ok = Session.await_login(session)

      assert {:ok, [%Candle{} = first, %Candle{} = second]} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-20 03:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      assert first.timestamp == ~U[2026-07-20 03:00:00Z]
      assert second.timestamp == ~U[2026-07-20 04:00:00Z]
      assert first.bid_open == 1.1
    end

    test "walks backwards across batches until the window is covered" do
      batch_one =
        Enum.join(
          [candle_line("20260720-03:00:00", "1.3"), candle_line("20260720-04:00:00", "1.4")],
          "\n"
        )

      batch_two =
        Enum.join(
          [candle_line("20260720-01:00:00", "1.1"), candle_line("20260720-02:00:00", "1.2")],
          "\n"
        )

      {session, _transport} = start_session(das_batches: [batch_one, batch_two])
      :ok = Session.await_login(session)

      assert {:ok, candles} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-20 01:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      assert Enum.map(candles, & &1.timestamp) == [
               ~U[2026-07-20 01:00:00Z],
               ~U[2026-07-20 02:00:00Z],
               ~U[2026-07-20 03:00:00Z],
               ~U[2026-07-20 04:00:00Z]
             ]
    end

    test "stops once the requested count is satisfied" do
      das =
        Enum.join(
          [candle_line("20260720-03:00:00", "1.1"), candle_line("20260720-04:00:00", "1.2")],
          "\n"
        )

      {session, _transport} = start_session(das_batches: [das])
      :ok = Session.await_login(session)

      assert {:ok, candles} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-01 00:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z],
                 quotes_count: 2
               )

      assert length(candles) == 2
    end

    test "returns accumulated candles when the server runs out of data" do
      das =
        Enum.join(
          [candle_line("20260720-03:00:00", "1.1"), candle_line("20260720-04:00:00", "1.2")],
          "\n"
        )

      {session, _transport} = start_session(das_batches: [das], reject: "No data found")
      :ok = Session.await_login(session)

      assert {:ok, candles} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-01 00:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      assert length(candles) == 2
    end

    test "surfaces rejects when no data was received" do
      {session, _transport} = start_session(reject: "Instrument unknown")
      :ok = Session.await_login(session)

      assert {:error, reason} =
               Session.get_candles(session, "XXX/YYY", "1h",
                 from: ~U[2026-07-20 00:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      assert reason =~ "Instrument unknown"
    end

    test "rejects calls before login completes" do
      {:ok, transport} = ScriptedTransport.start_link(fail_login: true)

      {:ok, session} =
        Session.start_link(@config ++ [http: {ScriptedTransport, transport}])

      {:error, _reason} = Session.await_login(session)

      assert {:error, :not_logged_in} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-20 00:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      GenServer.stop(session)
    end
  end

  describe "a server that stops answering" do
    test "times out the request and closes the session" do
      {session, _transport} = start_session(unanswered: true)
      :ok = Session.await_login(session)
      monitor = Process.monitor(session)

      assert {:error, :timeout} =
               Session.get_candles(session, "EUR/USD", "1h",
                 from: ~U[2026-07-20 00:00:00Z],
                 to: ~U[2026-07-20 04:00:00Z]
               )

      assert_receive {:DOWN, ^monitor, :process, ^session, :normal}, 1_000
    end
  end
end
