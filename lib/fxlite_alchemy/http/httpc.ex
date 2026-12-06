defmodule FxliteAlchemy.Http.Httpc do
  @moduledoc """
  Default `FxliteAlchemy.Http` transport built on OTP's `:httpc`.
  """

  @behaviour FxliteAlchemy.Http

  @request_timeout_ms 45_000

  @impl true
  def get(url, _state) do
    :get
    |> :httpc.request({String.to_charlist(url), []}, http_opts(), body_format: :binary)
    |> handle_response()
  end

  @impl true
  def post(url, body, _state) do
    request = {String.to_charlist(url), [], ~c"application/xml", body}

    :post
    |> :httpc.request(request, http_opts(), body_format: :binary)
    |> handle_response()
  end

  defp http_opts do
    [
      timeout: @request_timeout_ms,
      ssl: [
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        depth: 3,
        supported_groups: key_exchange_groups(),
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ]
      ]
    ]
  end

  defp key_exchange_groups, do: [:x25519 | :ssl.groups(:default) -- [:x25519]]

  defp handle_response({:ok, {{_version, status, _reason}, _headers, body}})
       when status in 200..299 do
    {:ok, body}
  end

  defp handle_response({:ok, {{_version, status, _reason}, _headers, body}}) do
    {:error, {:http_status, status, body}}
  end

  defp handle_response({:error, reason}), do: {:error, reason}
end
