defmodule FxliteAlchemy.SessionPool do
  @moduledoc """
  Shared logged-in sessions keyed by server, username, and connection name.

  Callers check a session out of the pool instead of logging in per request.
  Sessions are supervised as temporary children: a dead session is replaced
  on the next checkout.
  """

  alias FxliteAlchemy.Session

  @spec checkout(keyword()) :: {:ok, pid()} | {:error, term()}
  def checkout(opts) do
    key = pool_key(opts)

    case Registry.lookup(FxliteAlchemy.Registry, key) do
      [{pid, _value}] -> await_existing(pid, opts)
      [] -> start_session(key, opts)
    end
  end

  @spec release(keyword()) :: :ok
  def release(opts) do
    case Registry.lookup(FxliteAlchemy.Registry, pool_key(opts)) do
      [{pid, _value}] -> GenServer.stop(pid)
      [] -> :ok
    end
  end

  defp await_existing(pid, opts) do
    case Session.await_login(pid, login_timeout(opts)) do
      :ok ->
        {:ok, pid}

      {:error, reason} ->
        GenServer.stop(pid)
        {:error, reason}
    end
  catch
    :exit, _reason -> start_session(pool_key(opts), opts)
  end

  defp start_session(key, opts) do
    name = {:via, Registry, {FxliteAlchemy.Registry, key}}

    spec = %{
      id: Session,
      start: {Session, :start_link, [Keyword.put(opts, :name, name)]},
      restart: :temporary
    }

    case DynamicSupervisor.start_child(FxliteAlchemy.SessionSupervisor, spec) do
      {:ok, pid} -> await_existing(pid, opts)
      {:error, {:already_started, pid}} -> await_existing(pid, opts)
      {:error, reason} -> {:error, reason}
    end
  end

  defp pool_key(opts) do
    {:fxlite_session, Keyword.fetch!(opts, :url), Keyword.fetch!(opts, :username),
     Keyword.fetch!(opts, :connection_name)}
  end

  defp login_timeout(opts), do: Keyword.get(opts, :login_timeout, 30_000)
end
