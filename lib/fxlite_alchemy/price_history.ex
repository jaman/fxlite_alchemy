defmodule FxliteAlchemy.PriceHistory do
  @moduledoc """
  Price-history response handling for the PDAS `V`/`U55` exchange.

  A `V` request is answered asynchronously by a `U55` whose `9016` parameter
  list carries the candles as newline-separated `DAS` CSV lines:
  `timestamp;bidOpen;bidClose;bidHigh;bidLow;askOpen;askClose;askHigh;askLow;volume`.
  Servers cap each response near 300 candles, so callers walk backwards from
  the requested end using `next_window_to/2` until `window_complete?/3`.
  """

  alias FxliteAlchemy.Fxmsg
  alias FxliteAlchemy.Fxmsg.Message

  defmodule Candle do
    @moduledoc """
    One historical candle with bid and ask OHLC plus tick volume.
    """
    defstruct [
      :timestamp,
      :bid_open,
      :bid_close,
      :bid_high,
      :bid_low,
      :ask_open,
      :ask_close,
      :ask_high,
      :ask_low,
      volume: 0
    ]

    @type t :: %__MODULE__{
            timestamp: DateTime.t(),
            bid_open: float() | nil,
            bid_close: float() | nil,
            bid_high: float() | nil,
            bid_low: float() | nil,
            ask_open: float() | nil,
            ask_close: float() | nil,
            ask_high: float() | nil,
            ask_low: float() | nil,
            volume: non_neg_integer()
          }
  end

  @type response :: %{request_id: String.t(), symbol: String.t(), candles: [Candle.t()]}
  @type reject :: %{request_id: String.t(), reason: String.t()}

  @timeframe_units %{
    "m" => 60,
    "h" => 3600,
    "d" => 86_400,
    "w" => 604_800,
    "M" => 2_592_000,
    "y" => 31_536_000
  }

  @spec from_message(Message.t()) :: {:ok, response()} | {:error, reject()} | :ignore
  def from_message(%Message{type: "U55", fields: %{"372" => "V"}} = message) do
    with request_id when is_binary(request_id) <- message.fields["9028"],
         symbol when is_binary(symbol) <- Fxmsg.param(message, "55"),
         das when is_binary(das) <- Fxmsg.param(message, "DAS") do
      {:ok, %{request_id: request_id, symbol: symbol, candles: parse_das(das)}}
    else
      _missing -> :ignore
    end
  end

  def from_message(%Message{type: "Y"} = message) do
    {:error,
     %{
       request_id: message.fields["262"] || "",
       reason: message.fields["58"] || "market data request rejected"
     }}
  end

  def from_message(%Message{}), do: :ignore

  @spec parse_das(String.t()) :: [Candle.t()]
  def parse_das(das) when is_binary(das) do
    das
    |> String.split("\n", trim: true)
    |> Enum.flat_map(&parse_line/1)
  end

  @spec timeframe_seconds(String.t()) :: pos_integer()
  def timeframe_seconds(timeframe) do
    case Integer.parse(timeframe) do
      {size, unit} when size > 0 and is_map_key(@timeframe_units, unit) ->
        size * Map.fetch!(@timeframe_units, unit)

      _other ->
        raise ArgumentError, "unsupported timeframe: #{inspect(timeframe)}"
    end
  end

  @spec next_window_to([Candle.t()], String.t()) :: DateTime.t()
  def next_window_to(candles, timeframe) do
    candles
    |> Enum.map(& &1.timestamp)
    |> Enum.min(DateTime)
    |> DateTime.add(-timeframe_seconds(timeframe), :second)
  end

  @spec window_complete?(DateTime.t(), DateTime.t(), String.t()) :: boolean()
  def window_complete?(from, next_to, timeframe) do
    DateTime.compare(next_to, from) != :gt or
      DateTime.diff(next_to, from, :second) < timeframe_seconds(timeframe)
  end

  defp parse_line(line) do
    with [
           timestamp_str,
           bid_open,
           bid_close,
           bid_high,
           bid_low,
           ask_open,
           ask_close,
           ask_high,
           ask_low | rest
         ] <- String.split(String.trim(line), ";"),
         {:ok, timestamp} <- parse_timestamp(timestamp_str) do
      [
        %Candle{
          timestamp: timestamp,
          bid_open: parse_price(bid_open),
          bid_close: parse_price(bid_close),
          bid_high: parse_price(bid_high),
          bid_low: parse_price(bid_low),
          ask_open: parse_price(ask_open),
          ask_close: parse_price(ask_close),
          ask_high: parse_price(ask_high),
          ask_low: parse_price(ask_low),
          volume: parse_volume(rest)
        }
      ]
    else
      _other -> []
    end
  end

  defp parse_timestamp(
         <<year::binary-size(4), month::binary-size(2), day::binary-size(2), "-",
           hour::binary-size(2), ":", minute::binary-size(2), ":", second::binary-size(2),
           _rest::binary>>
       ) do
    with {:ok, date} <- Date.new(int(year), int(month), int(day)),
         {:ok, time} <- Time.new(int(hour), int(minute), int(second)) do
      DateTime.new(date, time, "Etc/UTC")
    end
  rescue
    ArgumentError -> :error
  end

  defp parse_timestamp(_other), do: :error

  defp int(string), do: String.to_integer(string)

  defp parse_price(string) do
    case Float.parse(string) do
      {price, _rest} -> price
      :error -> nil
    end
  end

  defp parse_volume([volume | _rest]) do
    case Integer.parse(volume) do
      {parsed, _rest} -> parsed
      :error -> 0
    end
  end

  defp parse_volume([]), do: 0
end
