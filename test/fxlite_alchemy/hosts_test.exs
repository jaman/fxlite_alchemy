defmodule FxliteAlchemy.HostsTest do
  use ExUnit.Case, async: true

  alias FxliteAlchemy.Hosts
  alias FxliteAlchemy.Hosts.Terminal

  @fixture File.read!(Path.join([__DIR__, "..", "fixtures", "hosts_qa.xml"]))

  describe "parse/1" do
    test "extracts the trading terminal with salt and servlet url" do
      assert {:ok, %{trading: %Terminal{} = trading}} = Hosts.parse(@fixture)

      assert trading.name == "100KREAL"
      assert trading.id == "FXCM"
      assert trading.subid == "100KREAL"
      assert trading.salt == "UmlXbXF1WmFRbXhYY212UWdtcFp4WXVQQWJLRHhC"
      assert trading.servlet_url == "https://fxcorp1x.fxcorporate.com/pdas/servlet"
    end

    test "extracts price terminals keyed by stream" do
      assert {:ok, %{price_by_stream: price_by_stream}} = Hosts.parse(@fixture)

      assert %Terminal{name: "mdtqa", subid: "mdtqa"} = price_by_stream["1"]
      assert price_by_stream["101"].name == "mdtqa"

      assert price_by_stream["1"].servlet_url ==
               "https://mdt1prices1x.fxcorporate.com/pdas/servlet"
    end

    test "skips price terminals without a pdas url" do
      assert {:ok, %{price_by_stream: price_by_stream}} = Hosts.parse(@fixture)
      refute Map.has_key?(price_by_stream, "103")
    end

    test "returns an error when no trading terminal exists" do
      assert {:error, :no_trading_terminal} =
               Hosts.parse(~s(<?xml version='1.0'?><hosts version="6.0"></hosts>))
    end

    test "parses host lists containing non-ASCII text" do
      xml = """
      <?xml version='1.0'?><hosts version="6.0">
      <host name="JMINI6" id="FXCM" subid="JMINI6" type="trading" description="¥ 100k — real" S="c2FsdA==">
      <urls><url name="pdas" urlString="pdas:http://preal1.fxcorporate.com" secure="true" params="http-servlet-path=/pdas/servlet"/></urls>
      </host></hosts>
      """

      assert {:ok, %{trading: %Terminal{name: "JMINI6"} = trading}} = Hosts.parse(xml)
      assert trading.servlet_url == "https://preal1.fxcorporate.com/pdas/servlet"
    end

    test "returns an error for malformed XML" do
      assert {:error, {:xml_parse_error, _reason}} = Hosts.parse("<hosts")
    end
  end

  describe "url/3" do
    test "builds the discovery url" do
      url = Hosts.url("https://www.fxcorporate.com", "Demo", "someuser")

      assert url =~ "https://www.fxcorporate.com/Hosts.jsp?ID="
      assert url =~ "&PN=Demo&"
      assert url =~ "&LN=someuser&"
      assert url =~ "&AT=PLAIN"
    end

    test "strips a trailing Hosts.jsp path from the base url" do
      url = Hosts.url("https://fxcorpx.fxcorporate.com/Hosts.jsp", "QAReal", "vp_tsm4")

      assert url =~ "https://fxcorpx.fxcorporate.com/Hosts.jsp?ID="
      refute url =~ "Hosts.jsp/Hosts.jsp"
    end
  end
end
