defmodule FxliteAlchemy.Auth do
  @moduledoc """
  Credential hashing for fxlite terminal logins.

  Each trading terminal advertises a base64 salt in the Hosts.jsp response
  (`S` attribute). The login password is sent as
  `Base64(SHA1(password <> Base64Decode(salt)))`.
  """

  @spec salted_password(String.t(), String.t()) :: String.t() | {:error, :invalid_salt}
  def salted_password(password, terminal_salt)
      when is_binary(password) and is_binary(terminal_salt) do
    case Base.decode64(terminal_salt) do
      {:ok, salt_bytes} ->
        :sha
        |> :crypto.hash(password <> salt_bytes)
        |> Base.encode64()

      :error ->
        {:error, :invalid_salt}
    end
  end
end
