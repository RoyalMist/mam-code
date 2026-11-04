defmodule MamCodeWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use MamCodeWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint MamCodeWeb.Endpoint

      use MamCodeWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import MamCodeWeb.ConnCase
      import MamCode.Unique
    end
  end

  setup tags do
    MamCode.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  Gives the conn a unique peer IP, so per-IP rate-limit buckets (shared
  global ETS state) never collide between tests.
  """
  def put_unique_peer(conn) do
    Plug.Test.put_peer_data(conn, %{
      address: MamCode.Unique.unique_ip_tuple(),
      port: 1,
      ssl_cert: nil
    })
  end

  @doc """
  Requests a magic link for `email` through the domain action and returns the
  token from the delivered email. The email is consumed from the mailbox.
  """
  def magic_link_token(email) do
    :ok =
      MamCode.Accounts.User
      |> Ash.ActionInput.for_action(:request_magic_link, %{email: email},
        context: %{
          private: %{ash_authentication?: true, mam_client_ip: MamCode.Unique.unique_ip()}
        }
      )
      |> Ash.run_action()

    receive do
      {:email, %{html_body: html}} ->
        [_, token] = Regex.run(~r{/magic_link/([^"<\s]+)}, html)
        token
    after
      0 -> raise "no magic link email was sent to #{email}"
    end
  end

  @doc """
  Signs `email` in through the real magic-link sign-in POST and returns a
  recycled conn carrying the session cookie.
  """
  def sign_in(conn, email, params \\ %{}) do
    token = magic_link_token(email)

    conn
    |> Phoenix.ConnTest.dispatch(
      MamCodeWeb.Endpoint,
      :post,
      "/auth/user/magic_link",
      %{"user" => Map.put(params, "token", token)}
    )
    |> Phoenix.ConnTest.recycle()
  end
end
