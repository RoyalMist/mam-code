defmodule MamCodeWeb.SignInLiveTest do
  use MamCodeWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias MamCode.Accounts.User

  setup %{conn: conn} do
    %{conn: put_unique_peer(conn)}
  end

  defp submit(lv, email) do
    lv |> form("#sign-in-form", user: %{email: email}) |> render_submit()
  end

  test "renders the request form", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    assert has_element?(lv, "#sign-in-form")
    # Without JS (or before connect) the browser posts to the neutral endpoint.
    assert has_element?(
             lv,
             "#sign-in-form[action='/auth/user/magic_link/request'][method='post']"
           )

    assert has_element?(lv, "#sign-in-form input[name='_csrf_token']")
    assert has_element?(lv, "#sign-in-email[type='email'][maxlength='254']")
    assert has_element?(lv, "#sign-in-submit")
    refute has_element?(lv, "#sign-in-sent")
  end

  test "an existing user gets a link and sees the confirmation", %{conn: conn} do
    email = unique_email()
    Ash.Seed.seed!(User, %{email: email})
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    submit(lv, email)

    assert has_element?(lv, "#sign-in-sent")
    assert_received {:email, %{to: [{_, ^email}]}}
  end

  test "sent, unknown and throttled requests see the identical confirmation", %{conn: conn} do
    known = unique_email()
    Ash.Seed.seed!(User, %{email: known})
    {:ok, lv, _html} = live(conn, ~p"/sign-in")
    submit(lv, known)
    assert_received {:email, %{to: [{_, ^known}]}}
    sent_html = render(element(lv, "#sign-in-sent"))

    unknown = unique_email("new")
    {:ok, lv, _html} = live(put_unique_peer(build_conn()), ~p"/sign-in")
    submit(lv, unknown)
    assert_received {:email, %{to: [{_, ^unknown}]}}
    assert render(element(lv, "#sign-in-sent")) == sent_html

    throttled = unique_email()
    {:ok, lv, _html} = live(put_unique_peer(build_conn()), ~p"/sign-in")

    for _ <- 1..3 do
      submit(lv, throttled)
      lv |> element("#sign-in-reset") |> render_click()
    end

    flush_emails()
    submit(lv, throttled)
    refute_received {:email, _}
    assert render(element(lv, "#sign-in-sent")) == sent_html
  end

  test "a rate-limited request sees the identical confirmation and gets no email",
       %{conn: conn} do
    email = unique_email()
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    for _ <- 1..3 do
      submit(lv, email)
      assert_received {:email, _}
      lv |> element("#sign-in-reset") |> render_click()
    end

    submit(lv, email)

    assert has_element?(lv, "#sign-in-sent")
    refute_received {:email, _}
  end

  test "typing an invalid email shows no error until submit", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    lv |> form("#sign-in-form", user: %{email: "not-an"}) |> render_change()

    assert has_element?(lv, "#sign-in-email[value='not-an']")
    refute has_element?(lv, "#sign-in-email-error")
  end

  test "malformed events are ignored", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    render_hook(lv, "request", %{"user" => "x"})
    render_hook(lv, "validate", %{})
    render_hook(lv, "unknown", %{})

    assert has_element?(lv, "#sign-in-form")
    refute_received {:email, _}
  end

  test "a non-ASCII email shows the ASCII error", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    submit(lv, "mia@gm\u0430il.com")

    assert has_element?(lv, "#sign-in-email-error p", "must use only plain (ASCII) characters")
    refute_received {:email, _}
  end

  test "a malformed email shows an input error and sends nothing", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    submit(lv, "not-an-email")

    assert has_element?(lv, "#sign-in-email-error p", "Email must be a valid email address")
    assert has_element?(lv, "#sign-in-email[aria-invalid='true']")
    refute has_element?(lv, "#sign-in-sent")
    refute_received {:email, _}
  end

  test "a signed-in user is redirected home", %{conn: conn} do
    conn = sign_in(conn, unique_email())

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/sign-in")
  end

  defp flush_emails do
    receive do
      {:email, _} -> flush_emails()
    after
      0 -> :ok
    end
  end
end
