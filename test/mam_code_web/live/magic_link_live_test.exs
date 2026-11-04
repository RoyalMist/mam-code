defmodule MamCodeWeb.MagicLinkLiveTest do
  use MamCodeWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias MamCode.Accounts.User

  setup %{conn: conn} do
    %{conn: put_unique_peer(conn)}
  end

  # follow_trigger_action/2 shallow-merges form/3 values over the DOM values,
  # which would drop the hidden user[token]. Submit with the values, then
  # follow the trigger using the re-rendered DOM only.
  defp click_sign_in(lv, conn, remember_me) do
    lv |> form("#magic-link-sign-in-form", user: %{remember_me: remember_me}) |> render_submit()
    follow_trigger_action(form(lv, "#magic-link-sign-in-form"), conn)
  end

  test "a valid link signs the user in with a real POST", %{conn: conn} do
    email = unique_email()
    Ash.Seed.seed!(User, %{email: email})
    token = magic_link_token(email)

    {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
    render_async(lv)

    assert has_element?(lv, "#magic-link-sign-in-form[action='/auth/user/magic_link']")
    assert has_element?(lv, "#magic-link-sign-in-form input[name='_csrf_token']")
    assert identity_text(lv) == String.downcase(email)
    assert has_element?(lv, "h1", "Welcome to")
    assert has_element?(lv, "#magic-link-use-different-email[href='/sign-in']")

    conn = click_sign_in(lv, conn, "true")

    assert conn.method == "POST"
    assert conn.request_path == "/auth/user/magic_link"
    assert redirected_to(conn) == ~p"/"
    assert get_session(conn, "user_token")
    assert conn.resp_cookies["remember_me"]
  end

  test "the identity is lowercased so ASCII look-alikes stand out", %{conn: conn} do
    n = System.unique_integer([:positive])
    token = magic_link_token("Mia#{n}@GmaiI.example")

    {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
    render_async(lv)

    assert identity_text(lv) == "mia#{n}@gmaii.example"
  end

  test "before the token check answers, the page is neutral and still works", %{conn: conn} do
    token = magic_link_token(unique_email())

    html = conn |> get(~p"/magic_link/#{token}") |> html_response(200)
    document = LazyHTML.from_document(html)

    assert document |> LazyHTML.query("#magic-link-sign-in-form[method='post']") |> Enum.count() ==
             1

    assert document |> LazyHTML.query("#magic-link-identity") |> Enum.empty?()
    assert document |> LazyHTML.query("h1") |> LazyHTML.text() =~ "Sign in to"
  end

  test "malformed sign_in events are ignored", %{conn: conn} do
    token = magic_link_token(unique_email())
    {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
    render_async(lv)

    render_hook(lv, "sign_in", %{"user" => "x"})
    render_hook(lv, "sign_in", %{})
    render_hook(lv, "unknown", %{})

    assert has_element?(lv, "#magic-link-sign-in-form:not([phx-trigger-action])")
  end

  test "a signed-in user is redirected away", %{conn: conn} do
    conn = sign_in(conn, unique_email())
    token = magic_link_token(unique_email())

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/magic_link/#{token}")
  end

  test "unchecking remember me sets no remember-me cookie", %{conn: conn} do
    token = magic_link_token(unique_email())

    {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
    conn = click_sign_in(lv, conn, "false")

    assert get_session(conn, "user_token")
    refute conn.resp_cookies["remember_me"]
  end

  test "a brand-new email gets an account on first sign-in", %{conn: conn} do
    email = unique_email("new")
    token = magic_link_token(email)

    conn = post(conn, ~p"/auth/user/magic_link", user: %{token: token})

    assert redirected_to(conn) == ~p"/"
    assert {:ok, %User{}} = Ash.get(User, %{email: email}, authorize?: false)
  end

  test "a used link fails with a friendly message", %{conn: conn} do
    token = magic_link_token(unique_email())
    _ = post(conn, ~p"/auth/user/magic_link", user: %{token: token})

    {:ok, lv, _html} = live(put_unique_peer(build_conn()), ~p"/magic_link/#{token}")
    render_async(lv)
    assert has_element?(lv, "#magic-link-invalid")

    {conn, log} =
      with_log(fn ->
        post(put_unique_peer(build_conn()), ~p"/auth/user/magic_link", user: %{token: token})
      end)

    assert log =~ "Magic link sign_in failed: AshAuthentication.Errors.AuthenticationFailed"
    refute log =~ token

    assert redirected_to(conn) == ~p"/sign-in"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "expired or was already used"
    refute get_session(conn, "user_token")
  end

  defp identity_text(lv) do
    lv
    |> element("#magic-link-identity")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  test "a garbage token shows the invalid state", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/magic_link/not-a-real-token")
    render_async(lv)

    assert has_element?(lv, "#magic-link-invalid")
    refute has_element?(lv, "#magic-link-sign-in-form")
  end
end
