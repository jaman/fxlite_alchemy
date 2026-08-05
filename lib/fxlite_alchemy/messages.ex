defmodule FxliteAlchemy.Messages do
  @moduledoc """
  Outbound PDAS message construction.

  Builders render the XML for the two-step `BE` logon, the `U54` long poll,
  and the `V` price-history request. All inputs (sequence numbers, request
  ids, timestamps) are supplied by the caller.
  """

  alias FxliteAlchemy.Fxmsg
  alias FxliteAlchemy.Hosts.Terminal

  @interval_codes %{
    "1t" => 0,
    "1m" => 1,
    "5m" => 2,
    "15m" => 3,
    "30m" => 4,
    "1h" => 5,
    "1d" => 6,
    "1w" => 7,
    "1M" => 8,
    "1Y" => 9,
    "1y" => 9
  }

  @candle_entry_types ~w(4 5 D E B C F G H)

  @spec login(Terminal.t(), keyword()) :: String.t()
  def login(%Terminal{} = terminal, opts) do
    username = Keyword.fetch!(opts, :username)
    password_hash = Keyword.fetch!(opts, :password_hash)
    request_id = Keyword.fetch!(opts, :request_id)
    seq = Keyword.fetch!(opts, :seq)
    client_ip = Keyword.fetch!(opts, :client_ip)
    app_name = Keyword.get(opts, :app_name, "FxliteAlchemy")

    params = [
      {"aClientTransport", "1.0", nil},
      {"aRemoteAddress", client_ip, nil},
      {"aRemoteAppName", app_name, nil},
      {"aRemoteAppCode", app_name, nil},
      {"MessageFlags", "0", "l"},
      {"EXTRA", "3,5,166", nil},
      {"TokenKeyRequired", "true", nil},
      {"asynch", "yes", nil}
    ]

    envelope(
      ~s(<m t="BE" s="#{seq}" q="0">) <>
        field("112", request_id) <>
        field("336", terminal.id) <>
        field("35", "BE") <>
        field("553", username) <>
        field("554", password_hash) <>
        field("625", terminal.subid) <>
        param_list(params) <>
        field("923", request_id) <>
        ~s(<f n="924" t="i">1</f>) <>
        field("SID", "") <> "</m>"
    )
  end

  @spec get_session(Terminal.t(), keyword()) :: String.t()
  def get_session(%Terminal{} = terminal, opts) do
    username = Keyword.fetch!(opts, :username)
    session_id = Keyword.fetch!(opts, :session_id)
    seq = Keyword.fetch!(opts, :seq)
    request_id = "#{session_id}-#{seq}"

    envelope(
      ~s(<m t="BE" s="#{seq}" q="0">) <>
        field("112", request_id) <>
        field("336", terminal.id) <>
        field("35", "BE") <>
        field("553", username) <>
        field("625", terminal.subid) <>
        field("923", request_id) <>
        ~s(<f n="924" t="i">0</f>) <>
        field("SID", session_id) <> "</m>"
    )
  end

  @spec wait_poll(Terminal.t(), keyword()) :: String.t()
  def wait_poll(%Terminal{} = terminal, opts) do
    session_id = Keyword.fetch!(opts, :session_id)
    seq = Keyword.fetch!(opts, :seq)
    message_flags = Keyword.get(opts, :message_flags, 1)
    timeout = Keyword.get(opts, :timeout, 30_000)
    request_id = "#{session_id}-#{seq}"

    params = [
      {"BrcastID", "0", nil},
      {"MsgID", "0", nil},
      {"MailID", "0", nil},
      {"TimeOut", to_string(timeout), "i"},
      {"MessageFlags", to_string(message_flags), "l"}
    ]

    envelope(
      ~s(<m t="U54" s="#{seq}" q="0">) <>
        field("112", request_id) <>
        field("336", terminal.id) <>
        field("35", "U54") <>
        field("625", terminal.subid) <>
        param_list(params) <>
        field("9028", "0") <>
        field("SID", session_id) <>
        ~s(<f n="WaitTime" t="i">3000</f>) <> "</m>"
    )
  end

  @spec price_history(Terminal.t(), keyword()) :: String.t()
  def price_history(%Terminal{} = terminal, opts) do
    session_id = Keyword.fetch!(opts, :session_id)
    seq = Keyword.fetch!(opts, :seq)
    request_number = Keyword.fetch!(opts, :request_number)
    symbol = Keyword.fetch!(opts, :symbol)
    timeframe = Keyword.fetch!(opts, :timeframe)
    from = Keyword.fetch!(opts, :from)
    to = Keyword.fetch!(opts, :to)
    quotes_count = Keyword.get(opts, :quotes_count, 0)
    include_weekends = Keyword.get(opts, :include_weekends, false)
    transact_time = Keyword.fetch!(opts, :transact_time)

    request_id = "#{session_id}-#{request_number}"
    symbol_list = list("146", [group([field("55", symbol)])])
    entry_types = list("267", Enum.map(@candle_entry_types, &group([field("269", &1)])))

    envelope(
      ~s(<m t="V" s="#{seq}" q="0">) <>
        symbol_list <>
        field("262", request_id) <>
        field("263", "0") <>
        long_field_if_positive("264", quotes_count) <>
        symbol_list <>
        entry_types <>
        field("336", terminal.id) <>
        field("35", "V") <>
        list("386", [group([field("336", terminal.id), field("625", "PriceServer")])]) <>
        field("60", format_timestamp(transact_time)) <>
        field("625", terminal.subid) <>
        interval_fields(timeframe) <>
        field("9012", format_date(from)) <>
        field("9013", format_time(from)) <>
        field("9014", format_date(to)) <>
        field("9015", format_time(to)) <>
        long_field_if_positive("9021", quotes_count) <>
        field("9074", "U55") <>
        field("9100", to_string(include_weekends)) <>
        ~s(<f n="9101" t="l">0</f>) <>
        field("SID", session_id) <> "</m>"
    )
  end

  @spec interval_code(String.t()) :: {:ok, integer()} | :error
  def interval_code(timeframe) do
    case Map.fetch(@interval_codes, timeframe) do
      {:ok, code} -> {:ok, code}
      :error -> :error
    end
  end

  defp interval_fields(timeframe) do
    case interval_code(timeframe) do
      {:ok, code} ->
        ~s(<f n="9011" t="l">#{code}</f>)

      :error ->
        composite_interval_fields(timeframe)
    end
  end

  defp composite_interval_fields(timeframe) do
    with {size, unit} when size > 1 and unit in ~w(m h d w M) <- parse_composite(timeframe),
         {:ok, base_code} <- interval_code("1#{unit}") do
      ~s(<f n="9011" t="l">#{base_code}</f>) <> field("9075", "#{unit}#{size}")
    else
      _other -> raise ArgumentError, "unsupported timeframe: #{inspect(timeframe)}"
    end
  end

  defp parse_composite(timeframe) do
    case Integer.parse(timeframe) do
      {size, unit} -> {size, unit}
      :error -> :error
    end
  end

  defp envelope(body) do
    ~s(<?xml version="1.0" encoding="UTF-8"?><fxmsg v="pdas">) <> body <> "</fxmsg>"
  end

  defp field(name, nil), do: field(name, "")
  defp field(name, value), do: ~s(<f n="#{name}">#{Fxmsg.escape(value)}</f>)

  defp long_field_if_positive(_name, count) when count <= 0, do: ""
  defp long_field_if_positive(name, count), do: ~s(<f n="#{name}" t="l">#{count}</f>)

  defp list(name, groups),
    do: ~s(<l n="#{name}" s="#{length(groups)}">) <> Enum.join(groups) <> "</l>"

  defp group(fields), do: ~s(<g s="#{length(fields)}">) <> Enum.join(fields) <> "</g>"

  defp param_list(params) do
    groups =
      Enum.map(params, fn {name, value, type} ->
        group([field("9017", name), typed_field("9018", value, type)])
      end)

    list("9016", groups)
  end

  defp typed_field(name, value, nil), do: field(name, value)

  defp typed_field(name, value, type),
    do: ~s(<f n="#{name}" t="#{type}">#{Fxmsg.escape(value)}</f>)

  defp format_timestamp(%DateTime{} = datetime) do
    millis = datetime.microsecond |> elem(0) |> div(1000)
    "#{format_date(datetime)}-#{format_time(datetime)}.#{pad3(millis)}"
  end

  defp format_date(%DateTime{year: year, month: month, day: day}) do
    "#{year}#{pad2(month)}#{pad2(day)}"
  end

  defp format_time(%DateTime{hour: hour, minute: minute, second: second}) do
    "#{pad2(hour)}:#{pad2(minute)}:#{pad2(second)}"
  end

  defp pad2(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")
  defp pad3(number), do: number |> Integer.to_string() |> String.pad_leading(3, "0")
end
