defmodule MamCodeWeb.PageController do
  use MamCodeWeb, :controller

  def home(conn, _params) do
    render(conn, :home, current_user: conn.assigns[:current_user])
  end
end
