defmodule FxliteAlchemy.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Registry, keys: :unique, name: FxliteAlchemy.Registry},
      {DynamicSupervisor, strategy: :one_for_one, name: FxliteAlchemy.SessionSupervisor}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: FxliteAlchemy.Supervisor)
  end
end
