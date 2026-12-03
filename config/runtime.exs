import Config

if System.get_env("PHX_SERVER") do
  config :mam_code, MamCodeWeb.Endpoint, server: true
end

config :mam_code, MamCodeWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :dev do
  config :mam_code, MamCodeWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        ~r"priv/gettext/.*\.po$"E,
        ~r"lib/mam_code_web/router\.ex$"E,
        ~r"lib/mam_code_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :mam_code, MamCode.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    socket_options: maybe_ipv6

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.fetch_env!("PHX_HOST")

  config :mam_code, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :mam_code, MamCodeWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  config :ash,
    keyset_signing_secret:
      :crypto.mac(
        :hmac,
        :sha256,
        System.get_env("SECRET_KEY_BASE") ||
          raise("environment variable SECRET_KEY_BASE is missing"),
        "ash keyset signing"
      )

  config :mam_code,
    token_signing_secret:
      System.get_env("TOKEN_SIGNING_SECRET") ||
        raise("Missing environment variable `TOKEN_SIGNING_SECRET`!")

  config :mam_code, MamCode.Mailer,
    adapter: Swoosh.Adapters.Resend,
    api_key: System.fetch_env!("RESEND_API_KEY")

  config :mam_code, :mailer_from, {"Mam", System.fetch_env!("MAILER_FROM")}

  trusted_proxy_hops =
    with value when is_binary(value) <- System.get_env("TRUSTED_PROXY_HOPS"),
         {hops, ""} when hops >= 0 <- Integer.parse(String.trim(value)) do
      hops
    else
      _ ->
        raise """
        environment variable TRUSTED_PROXY_HOPS is missing or invalid.
        Set it to the number of reverse proxies in front of the app that append
        to X-Forwarded-For (an integer >= 0), e.g. 1 behind a single load
        balancer, or 0 when clients connect directly.
        """
    end

  config :mam_code, :trusted_proxy_hops, trusted_proxy_hops
end
