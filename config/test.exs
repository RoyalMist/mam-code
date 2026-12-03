import Config

config :mam_code, Oban, testing: :manual
config :mam_code, token_signing_secret: "dn55ALlftoTpGkq8SC/Mlr+g6rlxxIwf"
config :bcrypt_elixir, log_rounds: 1

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "hv1SF6/gaiEClcy3ccKWrGvErzrC6a8bP7RVPADOmlE",
  disable_async?: true

config :mam_code, MamCode.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "mam_code_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :mam_code, MamCodeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "t1DFqKzOAAYLvDc8QuL826ETXvzkIOn2A7+2LRnTlU8g/xToIwfzvgYyU5UKErc0",
  server: false

config :mam_code, :magic_link_rate_limits,
  ip: {10, :timer.hours(24)},
  global: {100_000, :timer.minutes(1)},
  email: {3, :timer.hours(24)}

config :mam_code, MamCode.Mailer, adapter: Swoosh.Adapters.Test

config :swoosh, :api_client, false

config :logger, level: :warning

config :phoenix, :plug_init_mode, :runtime

config :phoenix_live_view,
  enable_expensive_runtime_checks: true

config :phoenix,
  sort_verified_routes_query_params: true
