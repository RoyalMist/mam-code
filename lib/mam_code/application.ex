defmodule MamCode.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      MamCodeWeb.Telemetry,
      MamCode.Repo,
      {Oban,
       AshOban.config(
         Application.fetch_env!(:mam_code, :ash_domains),
         Application.fetch_env!(:mam_code, Oban)
       )},
      # Start a worker by calling: MamCode.Worker.start_link(arg)
      # {MamCode.Worker, arg},
      # Start to serve requests, typically the last entry
      {DNSCluster, query: Application.get_env(:mam_code, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: MamCode.PubSub},
      {MamCode.RateLimit, clean_period: :timer.minutes(1)},
      MamCodeWeb.Endpoint,
      {AshAuthentication.Supervisor, [otp_app: :mam_code]}
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: MamCode.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    MamCodeWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
