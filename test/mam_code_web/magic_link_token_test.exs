defmodule MamCodeWeb.MagicLinkTokenTest do
  use MamCodeWeb.ConnCase, async: true

  alias MamCodeWeb.MagicLinkToken

  test "a fresh magic-link token is valid and carries the email" do
    email = unique_email()
    token = magic_link_token(email)

    assert MagicLinkToken.status(token) == {:valid, email}
  end

  test "garbage and non-binary input are invalid" do
    assert MagicLinkToken.status("not-a-token") == :invalid
    assert MagicLinkToken.status("") == :invalid
    assert MagicLinkToken.status(nil) == :invalid
    assert MagicLinkToken.status(%{"token" => "x"}) == :invalid
  end

  test "a session token is not accepted as a magic link", %{conn: conn} do
    conn = conn |> put_unique_peer() |> sign_in(unique_email()) |> get(~p"/")
    session_token = get_session(conn, "user_token")

    assert is_binary(session_token)
    assert MagicLinkToken.status(session_token) == :invalid
  end

  test "a used token is invalid", %{conn: conn} do
    token = magic_link_token(unique_email())
    conn |> put_unique_peer() |> post(~p"/auth/user/magic_link", user: %{token: token})

    assert MagicLinkToken.status(token) == :invalid
  end
end
