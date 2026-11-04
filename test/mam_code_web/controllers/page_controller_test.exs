defmodule MamCodeWeb.PageControllerTest do
  use MamCodeWeb.ConnCase

  test "GET / renders the landing page with sign-up actions", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    document = LazyHTML.from_document(html)

    assert LazyHTML.query(document, "#hero-cta[href='/sign-in']") |> Enum.count() == 1
    assert LazyHTML.query(document, "#register-link[href='/sign-in']") |> Enum.count() == 1
    assert LazyHTML.query(document, "#sign-in-link[href='/sign-in']") |> Enum.count() == 1
    assert LazyHTML.query(document, "#open-app-link") |> Enum.count() == 0
  end
end
