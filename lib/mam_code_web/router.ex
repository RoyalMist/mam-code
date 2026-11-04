defmodule MamCodeWeb.Router do
  use MamCodeWeb, :router

  import Oban.Web.Router
  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MamCodeWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :put_magic_link_headers
    plug :sign_in_with_remember_me
    plug :load_from_session
  end

  # /magic_link/:token URLs are live credentials: never send them as a
  # Referer, and never let a shared cache store the page.
  defp put_magic_link_headers(%Plug.Conn{path_info: ["magic_link" | _]} = conn, _opts) do
    conn
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("cache-control", "no-store")
  end

  defp put_magic_link_headers(conn, _opts), do: conn

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  scope "/", MamCodeWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes do
      # in each liveview, add one of the following at the top of the module:
      #
      # If an authenticated user must be present:
      # on_mount {MamCodeWeb.LiveUserAuth, :live_user_required}
      #
      # If an authenticated user *may* be present:
      # on_mount {MamCodeWeb.LiveUserAuth, :live_user_optional}
      #
      # If an authenticated user must *not* be present:
      # on_mount {MamCodeWeb.LiveUserAuth, :live_no_user}
    end
  end

  scope "/api/json" do
    pipe_through [:api]

    forward "/swaggerui", OpenApiSpex.Plug.SwaggerUI,
      path: "/api/json/open_api",
      default_model_expand_depth: 4

    forward "/", MamCodeWeb.AshJsonApiRouter
  end

  scope "/", MamCodeWeb do
    pipe_through :browser

    get "/", PageController, :home
    auth_routes AuthController, MamCode.Accounts.User, path: "/auth"

    sign_out_route AuthController, "/sign-out",
      overrides: [MamCodeWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]

    # The magic-link email links to exactly /magic_link/:token (see SendMagicLinkEmail).
    ash_authentication_live_session :unauthenticated_routes,
      on_mount: [{MamCodeWeb.LiveUserAuth, :live_no_user}] do
      live "/sign-in", SignInLive
      live "/magic_link/:token", MagicLinkLive
    end
  end

  # Other scopes may use custom stacks.
  # scope "/api", MamCodeWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:mam_code, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: MamCodeWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    scope "/" do
      pipe_through :browser

      oban_dashboard("/oban")
    end
  end

  if Application.compile_env(:mam_code, :dev_routes) do
    import AshAdmin.Router

    scope "/admin" do
      pipe_through :browser

      ash_admin "/"
    end
  end
end
