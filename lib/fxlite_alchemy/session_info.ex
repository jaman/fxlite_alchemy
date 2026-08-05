defmodule FxliteAlchemy.SessionInfo do
  @moduledoc """
  Interpretation of `BF` logon responses.

  Session state travels in field `927`: a status line (`0` on success)
  followed by a semicolon-separated record whose first position is the
  session id and third position the trader id. Field `926` set to `2`
  marks a failure, with `927` carrying the reason text.
  """

  alias FxliteAlchemy.Fxmsg.Message

  @type info :: %{session_id: String.t(), trader_id: String.t() | nil}

  @spec from_bf(Message.t()) :: {:ok, info()} | :pending | {:error, String.t()}
  def from_bf(%Message{fields: %{"926" => "2"} = fields}) do
    {:error, fields["927"] || "login failed"}
  end

  def from_bf(%Message{fields: fields}) do
    parse_status(fields["927"])
  end

  defp parse_status("0\n" <> record) do
    case record |> String.split("\n", parts: 2) |> hd() |> String.split(";") do
      [session_id | rest] when session_id != "" ->
        {:ok, %{session_id: session_id, trader_id: presence(Enum.at(rest, 1))}}

      _other ->
        :pending
    end
  end

  defp parse_status(_other), do: :pending

  defp presence(nil), do: nil
  defp presence(""), do: nil
  defp presence(value), do: value
end
