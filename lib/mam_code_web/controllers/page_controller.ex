defmodule MamCodeWeb.PageController do
  use MamCodeWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
