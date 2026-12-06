defmodule FxliteAlchemy.Session do
  @moduledoc """
  One logged-in fxlite trading-terminal session.

  Owns the whole session lifecycle: Hosts.jsp terminal discovery, the
  two-step `BE` logon, a continuous `U54` long poll that receives
  asynchronous server messages, and correlation of `V` price-history
  requests with their `U55`/`Y` responses. Historical windows larger than
  one server batch are walked backwards transparently until the requested
  range or count is satisfied.

  A session that stops answering closes itself: when a request goes
  unanswered for `:request_timeout`, or five polls in a row fail, every
  pending request gets `{:error, :session_unresponsive}`, the unanswered one
  `{:error, :timeout}`, and the process stops with reason `:normal`, so a
  linked caller is not taken down with it. `FxliteAlchemy.SessionPool` logs in
  afresh on the next checkout.

  ## Examples

      {:ok, session} =
        FxliteAlchemy.Session.start_link(
          url: "https://www.fxcorporate.com",
          username: "demo_user",
          password: "secret",
          connection_name: "Demo"
        )

      :ok = FxliteAlchemy.Session.await_login(session)

      {:ok, candles} =
        FxliteAlchemy.Session.get_candles(session, "EUR/USD", "1h",
          from: ~U[2026-07-01 00:00:00Z],
          to: ~U[2026-07-21 00:00:00Z]
        )
  """

  use GenServer
  require Logger

  alias FxliteAlchemy.Auth
  alias FxliteAlchemy.Hosts
  alias FxliteAlchemy.Messages
  alias FxliteAlchemy.PriceHistory
  alias FxliteAlchemy.SessionInfo

  @session_poll_retries 15
  @session_poll_delay_ms 200
  @default_request_timeout_ms 40_000
  @default_poll_timeout_ms 3_000
  @default_call_timeout_ms 120_000
  @max_poll_failures 5
  @batch_size 300

  defstruct [
    :config,
    :http,
    :request_timeout,
    :poll_timeout,
    :terminal,
    :session_id,
    :trader_id,
    :poll_task_ref,
    status: :connecting,
    seq: 0,
    poll_failures: 0,
    awaiting: [],
    pending: %{}
  ]

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name_opts, opts} = Keyword.split(opts, [:name])
    GenServer.start_link(__MODULE__, opts, name_opts)
  end

  @spec await_login(GenServer.server(), timeout()) :: :ok | {:error, term()}
  def await_login(session, timeout \\ 30_000) do
    GenServer.call(session, :await_login, timeout)
  end

  @spec info(GenServer.server()) :: %{session_id: String.t(), trader_id: String.t() | nil}
  def info(session) do
    GenServer.call(session, :info)
  end

  @doc """
  Fetch historical candles for a symbol.

  ## Options

    * `:from` - Window start (required, `DateTime`)
    * `:to` - Window end (required, `DateTime`)
    * `:quotes_count` - Maximum number of candles, `0` for the whole window (default: `0`)
    * `:include_weekends` - Ask the server for weekend data (default: `false`)
    * `:timeout` - Overall call timeout in milliseconds (default: `120_000`)
  """
  @spec get_candles(GenServer.server(), String.t(), String.t(), keyword()) ::
          {:ok, [PriceHistory.Candle.t()]} | {:error, term()}
  def get_candles(session, symbol, timeframe, opts) do
    call_timeout = Keyword.get(opts, :timeout, @default_call_timeout_ms)
    GenServer.call(session, {:get_candles, symbol, timeframe, opts}, call_timeout)
  end

  @impl true
  def init(opts) do
    config = %{
      url: Keyword.fetch!(opts, :url),
      username: Keyword.fetch!(opts, :username),
      password: Keyword.fetch!(opts, :password),
      connection_name: Keyword.fetch!(opts, :connection_name),
      app_name: Keyword.get(opts, :app_name, "FxliteAlchemy"),
      client_ip: Keyword.get_lazy(opts, :client_ip, &detect_client_ip/0)
    }

    state = %__MODULE__{
      config: config,
      http: Keyword.get(opts, :http, {FxliteAlchemy.Http.Httpc, nil}),
      request_timeout: Keyword.get(opts, :request_timeout, @default_request_timeout_ms),
      poll_timeout: Keyword.get(opts, :poll_timeout, @default_poll_timeout_ms)
    }

    {:ok, state, {:continue, :login}}
  end

  @impl true
  def handle_continue(:login, state) do
    case run_login(state) do
      {:ok, logged_in_state} ->
        {:noreply, logged_in_state |> notify_awaiting(:ok) |> start_poll()}

      {:error, reason} ->
        Logger.warning("fxlite login failed: #{inspect(reason)}")
        {:noreply, notify_awaiting(%{state | status: {:error, reason}}, {:error, reason})}
    end
  end

  @impl true
  def handle_call(:await_login, from, %{status: :connecting} = state) do
    {:noreply, %{state | awaiting: [from | state.awaiting]}}
  end

  def handle_call(:await_login, _from, %{status: :logged_in} = state) do
    {:reply, :ok, state}
  end

  def handle_call(:await_login, _from, %{status: {:error, reason}} = state) do
    {:reply, {:error, reason}, state}
  end

  def handle_call(:info, _from, state) do
    {:reply, %{session_id: state.session_id, trader_id: state.trader_id}, state}
  end

  def handle_call({:get_candles, symbol, timeframe, opts}, from, %{status: :logged_in} = state) do
    request = %{
      caller: from,
      symbol: symbol,
      timeframe: timeframe,
      window_from: Keyword.fetch!(opts, :from),
      quotes_count: Keyword.get(opts, :quotes_count, 0),
      include_weekends: Keyword.get(opts, :include_weekends, false),
      acc: %{}
    }

    case send_batch(state, request, Keyword.fetch!(opts, :to)) do
      {:ok, new_state} -> {:noreply, new_state}
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:get_candles, _symbol, _timeframe, _opts}, _from, state) do
    {:reply, {:error, :not_logged_in}, state}
  end

  @impl true
  def handle_info({ref, poll_result}, %{poll_task_ref: ref} = state) do
    Process.demonitor(ref, [:flush])
    state |> handle_poll_result(poll_result) |> continue_polling()
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{poll_task_ref: ref} = state) do
    Logger.warning("fxlite poll task exited: #{inspect(reason)}")
    continue_polling(%{state | poll_failures: state.poll_failures + 1})
  end

  def handle_info({:request_timeout, request_id}, state) do
    case Map.pop(state.pending, request_id) do
      {nil, _pending} ->
        {:noreply, state}

      {request, pending} ->
        GenServer.reply(request.caller, {:error, :timeout})
        stop_unresponsive(%{state | pending: pending})
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp run_login(state) do
    with {:ok, terminals} <- discover_terminals(state),
         state = %{state | terminal: terminals.trading},
         {:ok, password_hash} <- hash_password(state),
         {:ok, state, temp_info} <- request_temp_session(state, password_hash),
         {:ok, state, session_info} <- request_trading_session(state, temp_info.session_id) do
      {:ok,
       %{
         state
         | status: :logged_in,
           session_id: session_info.session_id,
           trader_id: session_info.trader_id
       }}
    end
  end

  defp discover_terminals(state) do
    url = Hosts.url(state.config.url, state.config.connection_name, state.config.username)

    with {:ok, body} <- http_get(state, url) do
      Hosts.parse(body)
    end
  end

  defp hash_password(state) do
    case state.terminal.salt do
      nil ->
        {:error, :missing_terminal_salt}

      salt ->
        case Auth.salted_password(state.config.password, salt) do
          {:error, reason} -> {:error, reason}
          hash -> {:ok, hash}
        end
    end
  end

  defp request_temp_session(state, password_hash) do
    {seq, state} = next_seq(state)
    request_id = "NewSession--#{seq}-#{random_suffix()}"

    xml =
      Messages.login(state.terminal,
        username: state.config.username,
        password_hash: password_hash,
        request_id: request_id,
        seq: seq,
        client_ip: state.config.client_ip,
        app_name: state.config.app_name
      )

    with {:ok, body} <- http_post(state, xml),
         {:ok, info} <- first_session_info(body) do
      {:ok, state, info}
    end
  end

  defp request_trading_session(state, temp_session_id) do
    request_trading_session(state, temp_session_id, @session_poll_retries)
  end

  defp request_trading_session(_state, _temp_session_id, 0) do
    {:error, :trading_session_unavailable}
  end

  defp request_trading_session(state, temp_session_id, retries) do
    {seq, state} = next_seq(state)

    xml =
      Messages.get_session(state.terminal,
        username: state.config.username,
        session_id: temp_session_id,
        seq: seq
      )

    with {:ok, body} <- http_post(state, xml) do
      case first_session_info(body) do
        {:ok, %{trader_id: trader_id} = info} when not is_nil(trader_id) ->
          {:ok, state, info}

        {:error, reason} ->
          {:error, reason}

        _temp_or_pending ->
          Process.sleep(@session_poll_delay_ms)
          request_trading_session(state, temp_session_id, retries - 1)
      end
    end
  end

  defp first_session_info(body) do
    with {:ok, messages} <- FxliteAlchemy.Fxmsg.parse(body) do
      messages
      |> Enum.filter(&(&1.type == "BF"))
      |> Enum.reduce_while(:pending, &first_resolved_session/2)
    end
  end

  defp first_resolved_session(message, acc) do
    case SessionInfo.from_bf(message) do
      {:ok, info} -> {:halt, {:ok, info}}
      {:error, reason} -> {:halt, {:error, reason}}
      :pending -> {:cont, acc}
    end
  end

  defp send_batch(state, request, batch_to) do
    {seq, state} = next_seq(state)
    request_id = "#{state.session_id}-#{seq}"

    xml =
      Messages.price_history(state.terminal,
        session_id: state.session_id,
        seq: seq,
        request_number: seq,
        symbol: request.symbol,
        timeframe: request.timeframe,
        from: request.window_from,
        to: batch_to,
        quotes_count: batch_quotes_count(request),
        include_weekends: request.include_weekends,
        transact_time: DateTime.utc_now()
      )

    with {:ok, _body} <- http_post(state, xml) do
      timer = Process.send_after(self(), {:request_timeout, request_id}, state.request_timeout)
      pending = Map.put(state.pending, request_id, Map.put(request, :timer, timer))
      {:ok, %{state | pending: pending}}
    end
  end

  defp batch_quotes_count(%{quotes_count: 0}), do: @batch_size

  defp batch_quotes_count(%{quotes_count: quotes_count, acc: acc}) do
    min(@batch_size, max(quotes_count - map_size(acc), 1))
  end

  defp handle_poll_result(state, {:ok, body}) do
    case FxliteAlchemy.Fxmsg.parse(body) do
      {:ok, messages} ->
        Enum.reduce(messages, %{state | poll_failures: 0}, &route_message/2)

      {:error, reason} ->
        Logger.warning("fxlite poll parse error: #{inspect(reason)}")
        state
    end
  end

  defp handle_poll_result(state, {:error, reason}) do
    Logger.warning("fxlite poll failed: #{inspect(reason)}")
    Process.sleep(@session_poll_delay_ms)
    %{state | poll_failures: state.poll_failures + 1}
  end

  defp route_message(message, state) do
    case PriceHistory.from_message(message) do
      {:ok, response} -> handle_candles(state, response)
      {:error, reject} -> handle_reject(state, reject)
      :ignore -> state
    end
  end

  defp handle_candles(state, response) do
    case Map.pop(state.pending, response.request_id) do
      {nil, _pending} ->
        state

      {request, pending} ->
        Process.cancel_timer(request.timer)
        state = %{state | pending: pending}
        request = accumulate(request, response.candles)
        continue_or_reply(state, request, response.candles)
    end
  end

  defp handle_reject(state, reject) do
    case Map.pop(state.pending, reject.request_id) do
      {nil, _pending} ->
        state

      {request, pending} ->
        Process.cancel_timer(request.timer)
        state = %{state | pending: pending}

        if map_size(request.acc) > 0 do
          reply_with_candles(request)
        else
          GenServer.reply(request.caller, {:error, reject.reason})
        end

        state
    end
  end

  defp accumulate(request, candles) do
    acc =
      Enum.reduce(candles, request.acc, fn candle, acc ->
        Map.put_new(acc, candle.timestamp, candle)
      end)

    %{request | acc: acc}
  end

  defp continue_or_reply(state, request, [] = _batch_candles) do
    reply_with_candles(request)
    state
  end

  defp continue_or_reply(state, request, batch_candles) do
    next_to = PriceHistory.next_window_to(batch_candles, request.timeframe)

    cond do
      count_satisfied?(request) ->
        reply_with_candles(request)
        state

      PriceHistory.window_complete?(request.window_from, next_to, request.timeframe) ->
        reply_with_candles(request)
        state

      true ->
        case send_batch(state, request, next_to) do
          {:ok, new_state} ->
            new_state

          {:error, reason} ->
            Logger.warning("fxlite batch continuation failed: #{inspect(reason)}")
            reply_with_candles(request)
            state
        end
    end
  end

  defp count_satisfied?(%{quotes_count: 0}), do: false

  defp count_satisfied?(%{quotes_count: quotes_count, acc: acc}) do
    map_size(acc) >= quotes_count
  end

  defp reply_with_candles(request) do
    candles =
      request.acc
      |> Map.values()
      |> Enum.sort_by(& &1.timestamp, DateTime)
      |> trim_to_count(request.quotes_count)

    GenServer.reply(request.caller, {:ok, candles})
  end

  defp trim_to_count(candles, 0), do: candles

  defp trim_to_count(candles, quotes_count) do
    candles
    |> Enum.take(-quotes_count)
  end

  defp start_poll(%{status: :logged_in} = state) do
    {seq, state} = next_seq(state)

    xml =
      Messages.wait_poll(state.terminal,
        session_id: state.session_id,
        seq: seq,
        timeout: state.poll_timeout,
        message_flags: 1
      )

    servlet_url = state.terminal.servlet_url
    {http_module, http_state} = state.http

    task =
      Task.async(fn ->
        http_module.post(servlet_url, xml, http_state)
      end)

    %{state | poll_task_ref: task.ref}
  end

  defp start_poll(state), do: state

  defp continue_polling(%{poll_failures: failures} = state)
       when failures >= @max_poll_failures,
       do: stop_unresponsive(state)

  defp continue_polling(state), do: {:noreply, start_poll(state)}

  defp stop_unresponsive(state) do
    Enum.each(state.pending, fn {_request_id, request} ->
      Process.cancel_timer(request.timer)
      GenServer.reply(request.caller, {:error, :session_unresponsive})
    end)

    Logger.warning("fxlite session stopped answering; closing it")
    {:stop, :normal, %{state | pending: %{}}}
  end

  defp notify_awaiting(state, reply) do
    Enum.each(state.awaiting, &GenServer.reply(&1, reply))
    %{state | awaiting: []}
  end

  defp next_seq(state) do
    seq = state.seq + 1
    {seq, %{state | seq: seq}}
  end

  defp http_get(state, url) do
    {http_module, http_state} = state.http
    http_module.get(url, http_state)
  end

  defp http_post(state, xml) do
    {http_module, http_state} = state.http
    http_module.post(state.terminal.servlet_url, xml, http_state)
  end

  defp random_suffix do
    :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
  end

  defp detect_client_ip do
    case :inet.getif() do
      {:ok, interfaces} -> Enum.find_value(interfaces, "127.0.0.1", &public_interface_ip/1)
      _error -> "127.0.0.1"
    end
  end

  defp public_interface_ip({ip, _broadcast, _mask}) do
    if public_ip?(ip), do: to_string(:inet.ntoa(ip))
  end

  defp public_ip?({127, _b, _c, _d}), do: false
  defp public_ip?({10, _b, _c, _d}), do: false
  defp public_ip?({192, 168, _c, _d}), do: false
  defp public_ip?({172, second, _c, _d}) when second in 16..31, do: false
  defp public_ip?({_a, _b, _c, _d}), do: true
  defp public_ip?(_ip), do: false
end
