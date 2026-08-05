defmodule FxliteAlchemy.PriceHistoryTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Fxmsg
  alias FxliteAlchemy.PriceHistory
  alias FxliteAlchemy.PriceHistory.Candle

  @das_data "20260720-08:00:00;1.16321;1.16334;1.16340;1.16318;1.16330;1.16343;1.16349;1.16327;217\n20260720-08:01:00.500;1.16334;1.16340;1.16344;1.16330;1.16343;1.16349;1.16353;1.16339;184\n0\n"

  describe "parse_das/1" do
    test "parses candle lines into bid and ask OHLC" do
      assert [%Candle{} = first, %Candle{} = second] = PriceHistory.parse_das(@das_data)

      assert first.timestamp == ~U[2026-07-20 08:00:00Z]
      assert first.bid_open == 1.16321
      assert first.bid_close == 1.16334
      assert first.bid_high == 1.16340
      assert first.bid_low == 1.16318
      assert first.ask_open == 1.16330
      assert first.ask_close == 1.16343
      assert first.ask_high == 1.16349
      assert first.ask_low == 1.16327
      assert first.volume == 217

      assert second.timestamp == ~U[2026-07-20 08:01:00Z]
      assert second.volume == 184
    end

    test "skips terminator and malformed lines" do
      assert PriceHistory.parse_das("0\n") == []
      assert PriceHistory.parse_das("") == []
      assert PriceHistory.parse_das("garbage;1.0\n") == []
    end

    test "defaults missing volume to zero" do
      das = "20260720-08:00:00;1.1;1.2;1.3;1.0;1.1;1.2;1.3;1.0;\n"
      assert [%Candle{volume: 0}] = PriceHistory.parse_das(das)
    end
  end

  describe "from_message/1" do
    test "extracts a price-history response from a U55" do
      xml =
        ~s(<fxmsg v="pdas"><m t="U55" s="9" q="0"><f n="35">U55</f><f n="372">V</f>) <>
          ~s(<f n="9028">ABC_1-42</f><l n="9016" s="4">) <>
          ~s(<g><f n="9017">55</f><f n="9018">EUR/USD</f></g>) <>
          ~s(<g><f n="9017">DAS</f><f n="9018">20260720-08:00:00;1.1;1.2;1.3;1.0;1.1;1.2;1.3;1.0;5\n</f></g>) <>
          ~s(<g><f n="9017">9072</f><f n="9018">1</f></g>) <>
          ~s(<g><f n="9017">9011</f><f n="9018">1</f></g>) <>
          ~s(</l></m></fxmsg>)

      {:ok, [message]} = Fxmsg.parse(xml)

      assert {:ok, response} = PriceHistory.from_message(message)
      assert response.request_id == "ABC_1-42"
      assert response.symbol == "EUR/USD"
      assert [%Candle{volume: 5}] = response.candles
    end

    test "extracts the reject reason from a Y" do
      xml =
        ~s(<fxmsg v="pdas"><m t="Y" s="9" q="0"><f n="35">Y</f>) <>
          ~s(<f n="262">ABC_1-42</f><f n="58">No data found for EUR/USD</f></m></fxmsg>)

      {:ok, [message]} = Fxmsg.parse(xml)

      assert {:error, response} = PriceHistory.from_message(message)
      assert response.request_id == "ABC_1-42"
      assert response.reason == "No data found for EUR/USD"
    end

    test "ignores unrelated messages" do
      xml =
        ~s(<fxmsg v="pdas"><m t="U55" s="9" q="0"><f n="35">U55</f><f n="372">x</f></m></fxmsg>)

      {:ok, [message]} = Fxmsg.parse(xml)
      assert PriceHistory.from_message(message) == :ignore
    end
  end

  describe "timeframe_seconds/1" do
    test "resolves standard and composite timeframes" do
      assert PriceHistory.timeframe_seconds("1m") == 60
      assert PriceHistory.timeframe_seconds("30m") == 1800
      assert PriceHistory.timeframe_seconds("1h") == 3600
      assert PriceHistory.timeframe_seconds("4h") == 14_400
      assert PriceHistory.timeframe_seconds("1d") == 86_400
      assert PriceHistory.timeframe_seconds("1w") == 604_800
    end
  end

  describe "next_window_to/2" do
    test "steps one timeframe before the oldest received candle" do
      candles = [
        %Candle{timestamp: ~U[2026-07-20 08:00:00Z]},
        %Candle{timestamp: ~U[2026-07-20 09:00:00Z]}
      ]

      assert PriceHistory.next_window_to(candles, "1h") == ~U[2026-07-20 07:00:00Z]
    end
  end

  describe "window_complete?/3" do
    test "is complete once the next window passes the requested start" do
      assert PriceHistory.window_complete?(
               ~U[2026-07-20 08:00:00Z],
               ~U[2026-07-20 07:00:00Z],
               "1h"
             )

      assert PriceHistory.window_complete?(
               ~U[2026-07-20 07:00:00Z],
               ~U[2026-07-20 07:30:00Z],
               "1h"
             )

      refute PriceHistory.window_complete?(
               ~U[2026-07-20 00:00:00Z],
               ~U[2026-07-21 00:00:00Z],
               "1h"
             )
    end
  end
end
