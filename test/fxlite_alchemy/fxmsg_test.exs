defmodule FxliteAlchemy.FxmsgTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Fxmsg
  alias FxliteAlchemy.Fxmsg.{Group, Message}

  @bf_login_response """
  <fxmsg v="pdas"><m t="BF" s="11" q="0"><f n="9102">fxcorp1x443</f><f n="35">BF</f><f n="112">NewSession--1-233174448454d220</f><f n="553">vp_tsm4</f><f n="336">FXCM</f><f n="625">100KREAL</f><f n="923">NewSession--1-233174448454d220</f><f n="924" t="i">0</f><f n="926" t="i">0</f><f n="927">0
  1768186885193-291;</f></m></fxmsg>
  """

  @bf_session_response """
  <fxmsg v="pdas"><m t="BF" s="13" q="0"><f n="9102">fxcorp1x443</f><f n="35">BF</f><l n="9016" s="1"><g><f n="9018">1768186885193-291</f><f n="9017">SID</f></g></l><f n="SID">1768186885193-291</f><l n="386" s="1"><g s="3"><f n="9018"></f><f n="336">FXCM</f><f n="625">100KREAL</f></g></l><f n="112">1768186885193-291-2</f><f n="553">vp_tsm4</f><f n="336">FXCM</f><f n="625">100KREAL</f><f n="923">1768186885193-291-2</f><f n="924" t="i">0</f><f n="926" t="i">0</f><f n="927">0
  ABC_1;20;96282;16;104.1.2.2455.96282;-76767676767676;20314;N;</f></m></fxmsg>
  """

  @u54_batch_response """
  <fxmsg v="pdas"><m t="U54.Batch" s="11" q="0"><l n="9036" s="1"><g s="8"><f n="35">U55</f><f n="112">req-2</f><l n="9016" s="2"><g><f n="9018">67269</f><f n="9017">AcctID</f></g><g><f n="9018">1,2,5</f><f n="9017">OfferIDs</f></g></l></g></l></m></fxmsg>
  """

  describe "parse/1" do
    test "parses a flat BF message into fields" do
      assert {:ok, [%Message{type: "BF", seq: 11, fields: fields}]} =
               Fxmsg.parse(@bf_login_response)

      assert fields["553"] == "vp_tsm4"
      assert fields["926"] == "0"
      assert fields["625"] == "100KREAL"
    end

    test "preserves newlines in field values" do
      assert {:ok, [%Message{fields: fields}]} = Fxmsg.parse(@bf_login_response)
      assert fields["927"] =~ "0\n"
      assert fields["927"] =~ "1768186885193-291;"
    end

    test "parses lists of groups" do
      assert {:ok, [%Message{lists: lists}]} = Fxmsg.parse(@bf_session_response)

      assert [%Group{fields: %{"9017" => "SID", "9018" => "1768186885193-291"}}] =
               lists["9016"]

      assert [%Group{fields: %{"336" => "FXCM", "625" => "100KREAL"}}] = lists["386"]
    end

    test "parses lists nested inside groups" do
      assert {:ok, [%Message{type: "U54.Batch", lists: lists}]} =
               Fxmsg.parse(@u54_batch_response)

      assert [%Group{fields: %{"35" => "U55"}, lists: inner_lists}] = lists["9036"]

      assert [%Group{fields: %{"9017" => "AcctID", "9018" => "67269"}} | _rest] =
               inner_lists["9016"]
    end

    test "parses an empty fxmsg to no messages" do
      assert {:ok, []} = Fxmsg.parse(~s(<fxmsg v="pdas"></fxmsg>))
    end

    test "parses multiple messages in one envelope" do
      xml =
        ~s(<fxmsg v="pdas"><m t="0" s="1" q="0"><f n="35">0</f></m>) <>
          ~s(<m t="U55" s="2" q="0"><f n="35">U55</f></m></fxmsg>)

      assert {:ok, [%Message{type: "0"}, %Message{type: "U55"}]} = Fxmsg.parse(xml)
    end

    test "unescapes XML entities in values" do
      xml =
        ~s(<fxmsg v="pdas"><m t="BF" s="1" q="0"><f n="58">a &amp; b &lt;ok&gt;</f></m></fxmsg>)

      assert {:ok, [%Message{fields: %{"58" => "a & b <ok>"}}]} = Fxmsg.parse(xml)
    end

    test "parses non-ASCII field values" do
      xml = ~s(<fxmsg v="pdas"><m t="BF" s="1" q="0"><f n="58">¥ JPY — closed</f></m></fxmsg>)
      assert {:ok, [%Message{fields: %{"58" => "¥ JPY — closed"}}]} = Fxmsg.parse(xml)
    end

    test "returns an error for malformed XML" do
      assert {:error, _reason} = Fxmsg.parse("<fxmsg v=\"pdas\"><m t=")
    end
  end

  describe "param/2" do
    test "reads a named parameter from the 9016 list" do
      {:ok, [message]} = Fxmsg.parse(@bf_session_response)
      assert Fxmsg.param(message, "SID") == "1768186885193-291"
      assert Fxmsg.param(message, "missing") == nil
    end

    test "reads parameters from a group's nested 9016 list" do
      {:ok, [message]} = Fxmsg.parse(@u54_batch_response)
      [group] = message.lists["9036"]
      assert Fxmsg.param(group, "AcctID") == "67269"
      assert Fxmsg.param(group, "OfferIDs") == "1,2,5"
    end
  end

  describe "escape/1" do
    test "escapes XML special characters" do
      assert Fxmsg.escape("a & b <c> \"d\"") == "a &amp; b &lt;c&gt; &quot;d&quot;"
    end

    test "passes plain values through" do
      assert Fxmsg.escape("EUR/USD") == "EUR/USD"
    end
  end
end
