defmodule FxliteAlchemy.ScriptedTransport do
  @moduledoc """
  Test transport that plays a scripted fxlite server.

  Answers Hosts.jsp discovery with a fixture, walks the two-step login, and
  turns each `V` price-history request into a queued `U55` (or `Y`) that the
  next `U54` poll delivers, mirroring the asynchronous server behaviour.
  """

  @behaviour FxliteAlchemy.Http

  alias FxliteAlchemy.Fxmsg

  @hosts_fixture File.read!(Path.join([__DIR__, "..", "fixtures", "hosts_qa.xml"]))

  @spec start_link(keyword()) :: {:ok, pid()}
  def start_link(opts) do
    Agent.start_link(fn ->
      %{
        das_batches: Keyword.get(opts, :das_batches, []),
        reject: Keyword.get(opts, :reject),
        fail_login: Keyword.get(opts, :fail_login, false),
        unanswered: Keyword.get(opts, :unanswered, false),
        u55_queue: [],
        requests: []
      }
    end)
  end

  @spec requests(pid()) :: [String.t()]
  def requests(agent), do: Agent.get(agent, &Enum.reverse(&1.requests))

  @impl true
  def get(_url, _agent), do: {:ok, @hosts_fixture}

  @impl true
  def post(_url, body, agent) do
    Agent.update(agent, &%{&1 | requests: [body | &1.requests]})
    {:ok, [message]} = Fxmsg.parse(body)
    respond(message, agent)
  end

  defp respond(%{type: "BE", fields: %{"924" => "1"}}, agent) do
    if Agent.get(agent, & &1.fail_login) do
      {:ok,
       bf(~s(<f n="926" t="i">2</f><f n="927">Login failed. Incorrect user name or password</f>))}
    else
      {:ok, bf(~s(<f n="926" t="i">0</f><f n="927">0\nTMP-1;</f>))}
    end
  end

  defp respond(%{type: "BE", fields: %{"924" => "0"}}, agent) do
    if Agent.get(agent, & &1.fail_login) do
      {:ok,
       bf(~s(<f n="926" t="i">2</f><f n="927">Login failed. Incorrect user name or password</f>))}
    else
      {:ok,
       bf(~s(<f n="926" t="i">0</f><f n="927">0\nTRADE_1;20;96282;16;104.1.2.2455.96282;</f>))}
    end
  end

  defp respond(%{type: "V"} = message, agent) do
    Agent.update(agent, &queue_answer(&1, message))
    {:ok, empty()}
  end

  defp respond(%{type: "U54"}, agent) do
    queued =
      Agent.get_and_update(agent, fn state ->
        {state.u55_queue, %{state | u55_queue: []}}
      end)

    if queued == [] do
      Process.sleep(20)
      {:ok, empty()}
    else
      {:ok, ~s(<fxmsg v="pdas">) <> Enum.join(queued) <> "</fxmsg>"}
    end
  end

  defp bf(inner) do
    ~s(<fxmsg v="pdas"><m t="BF" s="1" q="0"><f n="35">BF</f>) <> inner <> "</m></fxmsg>"
  end

  defp u55(request_id, symbol, das) do
    ~s(<m t="U55" s="9" q="0"><f n="35">U55</f><f n="372">V</f><f n="9028">#{request_id}</f>) <>
      ~s(<l n="9016" s="4"><g><f n="9017">55</f><f n="9018">#{symbol}</f></g>) <>
      ~s(<g><f n="9017">DAS</f><f n="9018">#{das}</f></g>) <>
      ~s(<g><f n="9017">9072</f><f n="9018">1</f></g>) <>
      ~s(<g><f n="9017">9011</f><f n="9018">1</f></g></l></m>)
  end

  defp queue_answer(%{unanswered: true} = state, _message), do: state

  defp queue_answer(state, message) do
    request_id = message.fields["262"]
    symbol = message.lists["146"] |> hd() |> Map.fetch!(:fields) |> Map.fetch!("55")

    case state.das_batches do
      [das | rest] ->
        %{
          state
          | das_batches: rest,
            u55_queue: state.u55_queue ++ [u55(request_id, symbol, das)]
        }

      [] ->
        reason = state.reject || "No data found"
        %{state | u55_queue: state.u55_queue ++ [reject(request_id, reason)]}
    end
  end

  defp reject(request_id, reason) do
    ~s(<m t="Y" s="9" q="0"><f n="35">Y</f><f n="262">#{request_id}</f><f n="58">#{reason}</f></m>)
  end

  defp empty, do: ~s(<fxmsg v="pdas"></fxmsg>)
end
