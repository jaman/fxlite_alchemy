defmodule FxliteAlchemy.Http do
  @moduledoc """
  Transport contract for fxlite HTTP exchanges.

  Sessions are configured with `{module, state}`; the state value is passed
  back on every call so test transports can carry scripted responses.
  """

  @type state :: term()

  @callback get(url :: String.t(), state()) :: {:ok, binary()} | {:error, term()}
  @callback post(url :: String.t(), body :: binary(), state()) ::
              {:ok, binary()} | {:error, term()}
end
