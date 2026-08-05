defmodule FxliteAlchemy.MessagesTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Fxmsg
  alias FxliteAlchemy.Hosts.Terminal
  alias FxliteAlchemy.Messages

  @terminal %Terminal{
    name: "100KREAL",
    id: "FXCM",
    subid: "100KREAL",
    salt: "UmlXbXF1WmFRbXhYY212UWdtcFp4WXVQQWJLRHhC",
    servlet_url: "https://fxcorp1x.fxcorporate.com/pdas/servlet"
  }

  describe "login/2" do
    test "builds the initial BE logon matching the reference client" do
      xml =
        Messages.login(@terminal,
          username: "vp_tsm4",
          password_hash: "2HSiqIgBe88CNgZDxAE9LRR9JRc=",
          request_id: "NewSession--1-abc",
          seq: 1,
          client_ip: "126.126.119.9",
          app_name: "FxliteAlchemy"
        )

      assert {:ok, [message]} = Fxmsg.parse(xml)
      assert message.type == "BE"
      assert message.seq == 1
      assert message.fields["553"] == "vp_tsm4"
      assert message.fields["554"] == "2HSiqIgBe88CNgZDxAE9LRR9JRc="
      assert message.fields["625"] == "100KREAL"
      assert message.fields["924"] == "1"
      assert message.fields["SID"] == ""
      assert Fxmsg.param(message, "aRemoteAddress") == "126.126.119.9"
      assert Fxmsg.param(message, "aRemoteAppName") == "FxliteAlchemy"
      assert Fxmsg.param(message, "EXTRA") == "3,5,166"
      assert Fxmsg.param(message, "TokenKeyRequired") == "true"
      assert Fxmsg.param(message, "asynch") == "yes"
    end
  end

  describe "get_session/2" do
    test "builds the follow-up BE carrying the temp session" do
      xml =
        Messages.get_session(@terminal,
          username: "vp_tsm4",
          session_id: "1768186885193-291",
          seq: 3
        )

      assert {:ok, [message]} = Fxmsg.parse(xml)
      assert message.type == "BE"
      assert message.fields["112"] == "1768186885193-291-3"
      assert message.fields["553"] == "vp_tsm4"
      assert message.fields["924"] == "0"
      assert message.fields["SID"] == "1768186885193-291"
      refute Map.has_key?(message.fields, "554")
    end
  end

  describe "wait_poll/2" do
    test "builds the U54 long poll" do
      xml =
        Messages.wait_poll(@terminal,
          session_id: "ABC_1",
          seq: 5,
          message_flags: 1
        )

      assert {:ok, [message]} = Fxmsg.parse(xml)
      assert message.type == "U54"
      assert message.fields["112"] == "ABC_1-5"
      assert message.fields["SID"] == "ABC_1"
      assert message.fields["WaitTime"] == "3000"
      assert Fxmsg.param(message, "TimeOut") == "30000"
      assert Fxmsg.param(message, "MessageFlags") == "1"
      assert Fxmsg.param(message, "BrcastID") == "0"
    end
  end

  describe "price_history/2" do
    test "builds the V request with candle entry types and window" do
      xml =
        Messages.price_history(@terminal,
          session_id: "ABC_1",
          seq: 7,
          request_number: 42,
          symbol: "EUR/USD",
          timeframe: "1m",
          from: ~U[2026-07-20 08:00:00Z],
          to: ~U[2026-07-21 08:30:15Z],
          quotes_count: 300,
          transact_time: ~U[2026-07-21 09:00:00.123Z]
        )

      assert {:ok, [message]} = Fxmsg.parse(xml)
      assert message.type == "V"
      assert message.fields["262"] == "ABC_1-42"
      assert message.fields["263"] == "0"
      assert message.fields["264"] == "300"
      assert message.fields["336"] == "FXCM"
      assert message.fields["625"] == "100KREAL"
      assert message.fields["60"] == "20260721-09:00:00.123"
      assert message.fields["9011"] == "1"
      assert message.fields["9012"] == "20260720"
      assert message.fields["9013"] == "08:00:00"
      assert message.fields["9014"] == "20260721"
      assert message.fields["9015"] == "08:30:15"
      assert message.fields["9021"] == "300"
      assert message.fields["9074"] == "U55"
      assert message.fields["9100"] == "false"
      assert message.fields["9101"] == "0"
      assert message.fields["SID"] == "ABC_1"

      assert [%{fields: %{"55" => "EUR/USD"}}] = message.lists["146"]

      entry_types =
        message.lists["267"] |> Enum.map(fn group -> group.fields["269"] end)

      assert entry_types == ~w(4 5 D E B C F G H)

      assert [%{fields: %{"336" => "FXCM", "625" => "PriceServer"}}] = message.lists["386"]
    end

    test "encodes standard timeframes as FXCM interval codes" do
      for {timeframe, code} <- [
            {"1m", "1"},
            {"5m", "2"},
            {"15m", "3"},
            {"30m", "4"},
            {"1h", "5"},
            {"1d", "6"},
            {"1w", "7"},
            {"1M", "8"}
          ] do
        xml = price_history_xml(timeframe)
        assert {:ok, [message]} = Fxmsg.parse(xml)
        assert message.fields["9011"] == code
        refute Map.has_key?(message.fields, "9075")
      end
    end

    test "encodes composite timeframes with a base interval and 9075 override" do
      xml = price_history_xml("4h")
      assert {:ok, [message]} = Fxmsg.parse(xml)
      assert message.fields["9011"] == "5"
      assert message.fields["9075"] == "h4"
    end

    test "omits count fields when quotes_count is zero" do
      xml =
        Messages.price_history(@terminal,
          session_id: "ABC_1",
          seq: 7,
          request_number: 42,
          symbol: "EUR/USD",
          timeframe: "1m",
          from: ~U[2026-07-20 08:00:00Z],
          to: ~U[2026-07-21 08:30:15Z],
          quotes_count: 0,
          transact_time: ~U[2026-07-21 09:00:00.000Z]
        )

      assert {:ok, [message]} = Fxmsg.parse(xml)
      refute Map.has_key?(message.fields, "264")
      refute Map.has_key?(message.fields, "9021")
    end

    test "raises on an unsupported timeframe" do
      assert_raise ArgumentError, fn -> price_history_xml("7x") end
    end
  end

  defp price_history_xml(timeframe) do
    Messages.price_history(@terminal,
      session_id: "ABC_1",
      seq: 7,
      request_number: 42,
      symbol: "EUR/USD",
      timeframe: timeframe,
      from: ~U[2026-07-20 08:00:00Z],
      to: ~U[2026-07-21 08:30:15Z],
      quotes_count: 300,
      transact_time: ~U[2026-07-21 09:00:00.000Z]
    )
  end
end
