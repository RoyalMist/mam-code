defmodule MamCodeWeb.MagicLinkLoggingTest do
  # Lowers the global log level, so it cannot run alongside other tests.
  use MamCodeWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  @moduletag :capture_log

  setup do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "the magic-link token never reaches the logs", %{conn: conn} do
    token = magic_link_token(unique_email())

    log =
      capture_log([level: :debug], fn ->
        conn |> put_unique_peer() |> get(~p"/magic_link/#{token}") |> html_response(200)
      end)

    assert log =~ "MagicLinkLive"
    refute log =~ token
  end

  test "the connected mount, events and sign-in POST keep the token out of the logs",
       %{conn: conn} do
    token = magic_link_token(unique_email())
    conn = put_unique_peer(conn)

    log =
      capture_log([level: :debug], fn ->
        {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
        render_async(lv)

        # A malformed event must be dropped, not crash the process holding the token.
        render_hook(lv, "sign_in", %{"user" => "x"})

        lv |> form("#magic-link-sign-in-form", user: %{remember_me: "false"}) |> render_submit()
        conn = follow_trigger_action(form(lv, "#magic-link-sign-in-form"), conn)
        assert get_session(conn, "user_token")
      end)

    assert log =~ "HANDLE EVENT"
    assert log =~ "POST /auth/user/magic_link"
    refute log =~ token
  end
end
