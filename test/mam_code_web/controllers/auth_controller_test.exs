defmodule MamCodeWeb.AuthControllerTest do
  use MamCodeWeb.ConnCase, async: true

  import ExUnit.CaptureLog

  alias MamCodeWeb.AuthController

  @check_inbox "Check your inbox. If that address can sign in, a link is on its way."

  setup %{conn: conn} do
    %{conn: put_unique_peer(conn)}
  end

  defp request_link(conn, email) do
    post(conn, ~p"/auth/user/magic_link/request", user: %{email: email})
  end

  defp count_emails(count \\ 0) do
    receive do
      {:email, _} -> count_emails(count + 1)
    after
      0 -> count
    end
  end

  defp with_peer(conn, address),
    do: Plug.Test.put_peer_data(conn, %{address: address, port: 1, ssl_cert: nil})

  describe "no-JS request endpoint" do
    test "a valid request gets the neutral flash and no session", %{conn: conn} do
      email = unique_email()

      conn = request_link(conn, email)

      assert redirected_to(conn) == ~p"/sign-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == @check_inbox
      refute get_session(conn, "user_token")
      assert_received {:email, %{to: [{_, ^email}]}}
    end

    test "an invalid request gets the identical flash and sends nothing", %{conn: conn} do
      conn = request_link(conn, "nope")

      assert redirected_to(conn) == ~p"/sign-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == @check_inbox
      refute_received {:email, _}
    end

    test "the IP limit applies to direct posts", %{conn: conn} do
      for _ <- 1..11, do: request_link(conn, unique_email("plug"))

      assert count_emails() == 10
    end

    test "a spoofed X-Forwarded-For doesn't escape the IP limit", %{conn: conn} do
      for _ <- 1..11 do
        conn
        |> put_req_header("x-forwarded-for", unique_ip())
        |> request_link(unique_email("spoof"))
      end

      assert count_emails() == 10
    end

    test "IPv6 peers in one /56 share an IP bucket", %{conn: conn} do
      prefix = rem(System.unique_integer([:positive]), 65_536)

      for i <- 0..10 do
        conn
        |> with_peer({0x2001, 0xDB8, prefix, 0x0100 + i, 0, 0, 0, 1})
        |> request_link(unique_email("v6"))
      end

      assert count_emails() == 10

      conn
      |> with_peer({0x2001, 0xDB8, prefix, 0x0200, 0, 0, 0, 1})
      |> request_link(unique_email("v6"))

      assert count_emails() == 1
    end
  end

  describe "remember me" do
    test "the cookie alone signs the user in on a fresh browser session", %{conn: conn} do
      email = unique_email()

      remember_me =
        conn
        |> sign_in(email, %{"remember_me" => "true"})
        |> fetch_cookies()
        |> Map.fetch!(:req_cookies)
        |> Map.fetch!("remember_me")

      conn = build_conn() |> put_req_cookie("remember_me", remember_me) |> get(~p"/")

      assert to_string(conn.assigns.current_user.email) == email
    end

    test "sign-out clears the session and the remember-me cookie", %{conn: conn} do
      conn = sign_in(conn, unique_email(), %{"remember_me" => "true"})
      assert get(conn, ~p"/").assigns.current_user

      conn = delete(conn, ~p"/sign-out")

      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "signed out"
      assert %{max_age: 0} = conn.resp_cookies["remember_me"]

      refute conn |> recycle() |> get(~p"/") |> Map.fetch!(:assigns) |> Map.get(:current_user)
    end
  end

  describe "return_to" do
    @unsafe ["//evil.example", "/\\evil.example", "https://evil.example", "evil.example"]

    test "sign-in honors a same-origin path and rejects anything else", %{conn: conn} do
      for {return_to, expected} <- [{"/library", "/library"} | Enum.map(@unsafe, &{&1, "/"})] do
        token = magic_link_token(unique_email())

        conn =
          conn
          |> init_test_session(return_to: return_to)
          |> post(~p"/auth/user/magic_link", user: %{token: token})

        assert redirected_to(conn) == expected, "return_to #{inspect(return_to)}"
        assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You're signed in."
        refute get_session(conn, :return_to)
      end
    end

    test "sign-out honors a same-origin path and rejects anything else", %{conn: conn} do
      for {return_to, expected} <- [{"/library", "/library"} | Enum.map(@unsafe, &{&1, "/"})] do
        conn = conn |> init_test_session(return_to: return_to) |> delete(~p"/sign-out")

        assert redirected_to(conn) == expected, "return_to #{inspect(return_to)}"
      end
    end
  end

  test "an unexpected auth failure redirects and logs only module names", %{conn: conn} do
    conn = conn |> init_test_session(%{}) |> fetch_flash()
    reason = %RuntimeError{message: "tok-SECRET"}

    log =
      capture_log(fn ->
        conn = AuthController.failure(conn, {:remember_me, :sign_in}, reason)

        assert redirected_to(conn) == ~p"/sign-in"
        assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Something went wrong"
      end)

    assert log =~ "RuntimeError"
    refute log =~ "tok-SECRET"
  end

  describe "response headers" do
    test "magic-link pages are never cached or sent as a referrer", %{conn: conn} do
      conn = get(conn, ~p"/magic_link/not-a-real-token")

      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "other pages keep the default policy", %{conn: conn} do
      conn = get(conn, ~p"/sign-in")

      refute get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      refute get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end
end
