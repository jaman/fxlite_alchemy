defmodule FxliteAlchemy.SessionPoolTest do
  use ExUnit.Case, async: false

  alias FxliteAlchemy.ScriptedTransport
  alias FxliteAlchemy.SessionPool

  defp config(transport, overrides \\ []) do
    Keyword.merge(
      [
        url: "https://fxcorpx.fxcorporate.com",
        username: "vp_tsm4",
        password: "qauat",
        connection_name: "QAReal",
        http: {ScriptedTransport, transport}
      ],
      overrides
    )
  end

  test "starts a session on first checkout and reuses it afterwards" do
    {:ok, transport} = ScriptedTransport.start_link([])

    assert {:ok, session} = SessionPool.checkout(config(transport))
    assert {:ok, ^session} = SessionPool.checkout(config(transport))
    assert Process.alive?(session)

    SessionPool.release(config(transport))
    refute Process.alive?(session)
  end

  test "does not cache failed logins" do
    {:ok, failing} = ScriptedTransport.start_link(fail_login: true)
    failing_config = config(failing, username: "wrong_user")

    assert {:error, reason} = SessionPool.checkout(failing_config)
    assert reason =~ "Login failed"

    {:ok, working} = ScriptedTransport.start_link([])

    assert {:ok, session} =
             SessionPool.checkout(config(working, username: "wrong_user"))

    assert Process.alive?(session)
    SessionPool.release(config(working, username: "wrong_user"))
  end

  test "starts a fresh session after the cached one dies" do
    {:ok, transport} = ScriptedTransport.start_link([])

    assert {:ok, session} = SessionPool.checkout(config(transport))
    GenServer.stop(session)

    assert {:ok, replacement} = SessionPool.checkout(config(transport))
    assert replacement != session
    assert Process.alive?(replacement)
    SessionPool.release(config(transport))
  end
end
