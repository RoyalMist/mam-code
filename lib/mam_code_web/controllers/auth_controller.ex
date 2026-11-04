defmodule MamCodeWeb.AuthController do
  use MamCodeWeb, :controller
  use AshAuthentication.Phoenix.Controller

  require Logger

  @check_inbox "Check your inbox. If that address can sign in, a link is on its way."

  # Reached by the sign-in form before its socket connects (or without JS), and
  # by bots hitting the request endpoint directly.
  # Success and failure must look identical so the response reveals nothing.
  def success(conn, {:magic_link, :request}, _user, _token), do: check_inbox(conn)

  def success(conn, _activity, user, _token) do
    return_to = safe_return_to(get_session(conn, :return_to))

    conn
    |> delete_session(:return_to)
    # store_in_session/2 renews the session id before writing the user token.
    |> store_in_session(user)
    |> assign(:current_user, user)
    |> put_flash(:info, "You're signed in.")
    |> redirect(to: return_to)
  end

  def failure(conn, {:magic_link, :request}, reason) do
    # Mostly malformed addresses, so not worth a warning.
    Logger.info("Magic link request failed: #{error_modules(reason)}")
    check_inbox(conn)
  end

  def failure(conn, {:magic_link, :sign_in}, reason) do
    Logger.warning("Magic link sign_in failed: #{error_modules(reason)}")

    conn
    |> put_flash(:error, "That link has expired or was already used. Request a new one.")
    |> redirect(to: ~p"/sign-in")
  end

  def failure(conn, activity, reason) do
    Logger.warning("Auth #{inspect(activity)} failed: #{error_modules(reason)}")

    conn
    |> put_flash(:error, "Something went wrong. Please try again.")
    |> redirect(to: ~p"/sign-in")
  end

  def sign_out(conn, _params) do
    return_to = safe_return_to(get_session(conn, :return_to))

    conn
    |> clear_session(:mam_code)
    |> put_flash(:info, "You are now signed out")
    |> redirect(to: return_to)
  end

  defp check_inbox(conn) do
    conn
    |> put_flash(:info, @check_inbox)
    |> redirect(to: ~p"/sign-in")
  end

  # Module names only: error structs and their fields can carry the token or params.
  defp error_modules(%{__struct__: module, caused_by: %{__struct__: cause}}),
    do: "#{inspect(module)} (caused by #{inspect(cause)})"

  defp error_modules(%{__struct__: module}), do: inspect(module)
  defp error_modules(_reason), do: "unknown reason"

  # Only same-origin paths; rejects "//host" and "/\host" open redirects.
  defp safe_return_to("/" <> rest = path) do
    if String.starts_with?(rest, ["/", "\\"]), do: ~p"/", else: path
  end

  defp safe_return_to(_return_to), do: ~p"/"
end
