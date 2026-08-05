defmodule FxliteAlchemy.Hosts do
  @moduledoc """
  Terminal discovery via the fxlite Hosts.jsp endpoint.

  The response lists a trading terminal (carrying the login salt and PDAS
  servlet URL) and price terminals grouped by price stream id. Terminal URLs
  use a `pdas:` scheme prefix plus a `http-servlet-path` parameter; `parse/1`
  resolves both into a ready-to-use HTTPS servlet URL.
  """

  defmodule Terminal do
    @moduledoc """
    One trading or price terminal from the Hosts.jsp response.
    """
    @enforce_keys [:name, :servlet_url]
    defstruct [:name, :id, :subid, :salt, :servlet_url, streams: []]

    @type t :: %__MODULE__{
            name: String.t(),
            id: String.t() | nil,
            subid: String.t() | nil,
            salt: String.t() | nil,
            servlet_url: String.t(),
            streams: [String.t()]
          }
  end

  @default_servlet_path "/servlet/pdas"

  @type terminals :: %{trading: Terminal.t(), price_by_stream: %{String.t() => Terminal.t()}}

  @spec url(String.t(), String.t(), String.t()) :: String.t()
  def url(base_url, connection_name, username) do
    id = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
    base = base_url |> String.trim_trailing("/") |> String.trim_trailing("/Hosts.jsp")

    "#{base}/Hosts.jsp?ID=#{id}&PN=#{URI.encode_www_form(connection_name)}&SN=FxliteAlchemy&MV=6&LN=#{URI.encode_www_form(username)}&AT=PLAIN"
  end

  @spec parse(binary()) :: {:ok, terminals()} | {:error, term()}
  def parse(xml) when is_binary(xml) do
    {document, _rest} =
      xml
      |> :binary.bin_to_list()
      |> :xmerl_scan.string(quiet: true)

    case trading_terminal(document) do
      nil -> {:error, :no_trading_terminal}
      trading -> {:ok, %{trading: trading, price_by_stream: price_terminals(document)}}
    end
  catch
    :exit, reason -> {:error, {:xml_parse_error, reason}}
  end

  defp trading_terminal(document) do
    ~c"/hosts/host[@type='trading']"
    |> :xmerl_xpath.string(document)
    |> Enum.find_value(&build_terminal/1)
  end

  defp price_terminals(document) do
    ~c"/hosts/hosts/host[@type='price']"
    |> :xmerl_xpath.string(document)
    |> Enum.flat_map(fn element ->
      case build_terminal(element) do
        nil -> []
        terminal -> Enum.map(terminal.streams, &{&1, terminal})
      end
    end)
    |> Map.new()
  end

  defp build_terminal(element) do
    case servlet_url(element) do
      nil ->
        nil

      servlet_url ->
        %Terminal{
          name: attribute(element, :name),
          id: attribute(element, :id),
          subid: attribute(element, :subid),
          salt: attribute(element, :S),
          servlet_url: servlet_url,
          streams: parse_streams(attribute(element, :stream))
        }
    end
  end

  defp servlet_url(element) do
    ~c"./urls/url"
    |> :xmerl_xpath.string(element)
    |> Enum.find_value(fn url_element ->
      url_string = attribute(url_element, :urlString)

      with true <- is_binary(url_string),
           "pdas:" <> base_url <- url_string do
        params = parse_params(attribute(url_element, :params))
        secure = attribute(url_element, :secure) == "true"
        path = Map.get(params, "http-servlet-path", @default_servlet_path)

        base_url
        |> ensure_https(secure)
        |> String.trim_trailing("/")
        |> Kernel.<>(path)
      else
        _other -> nil
      end
    end)
  end

  defp ensure_https("http://" <> rest, true), do: "https://" <> rest
  defp ensure_https(base_url, _secure), do: base_url

  defp parse_params(nil), do: %{}

  defp parse_params(params) do
    params
    |> String.split(";", trim: true)
    |> Enum.flat_map(fn pair ->
      case String.split(pair, "=", parts: 2) do
        [key, value] -> [{key, value}]
        _other -> []
      end
    end)
    |> Map.new()
  end

  defp parse_streams(nil), do: []
  defp parse_streams(streams), do: String.split(streams, ",", trim: true)

  defp attribute(element, name) do
    element
    |> elem(7)
    |> Enum.find_value(fn attr ->
      if elem(attr, 1) == name, do: to_string(elem(attr, 8))
    end)
  end
end
