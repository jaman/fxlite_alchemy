defmodule FxliteAlchemy.SessionInfoTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Fxmsg.Message
  alias FxliteAlchemy.SessionInfo

  describe "from_bf/1" do
    test "extracts a temp session id" do
      message = %Message{type: "BF", fields: %{"926" => "0", "927" => "0\n1768186885193-291;"}}

      assert {:ok, %{session_id: "1768186885193-291", trader_id: nil}} =
               SessionInfo.from_bf(message)
    end

    test "extracts a trading session id and trader id" do
      status = "0\nABC_1;20;96282;16;104.1.2.2455.96282;-76767676767676;20314;N;"
      message = %Message{type: "BF", fields: %{"926" => "0", "927" => status}}

      assert {:ok, %{session_id: "ABC_1", trader_id: "96282"}} = SessionInfo.from_bf(message)
    end

    test "reports a pending session when the status body is empty" do
      assert SessionInfo.from_bf(%Message{type: "BF", fields: %{"926" => "0"}}) == :pending
      assert SessionInfo.from_bf(%Message{type: "BF", fields: %{"927" => ""}}) == :pending
    end

    test "surfaces login failures" do
      message = %Message{
        type: "BF",
        fields: %{"926" => "2", "927" => "Login failed. Incorrect user name or password"}
      }

      assert {:error, "Login failed. Incorrect user name or password"} =
               SessionInfo.from_bf(message)
    end
  end
end
