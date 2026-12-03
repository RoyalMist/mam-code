import Config

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "Idgsyg1fEHIjL5GWpXJG7l/y8RUPCBPdF3MgSMFOQvM"

config :mam_code, MamCode.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "mam_code_dev",
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  pool_size: 10

config :mam_code, MamCodeWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  secret_key_base: "sZxc3RtvRQBeK5u43HRtDy/ksqM8L1JykXpGCzFd+n6K/0MJZv7bAgdoieh6zgUq",
  watchers: [
    esbuild: {Esbuild, :install_and_run, [:mam_code, ~w(--sourcemap=inline --watch)]},
    tailwind: {Tailwind, :install_and_run, [:mam_code, ~w(--watch)]}
  ]

config :mam_code, dev_routes: true, token_signing_secret: "g+6ixpfO31QReCVKqzqVJL2fAd1KoZBk"

config :logger, :default_formatter, format: "[$level] $message\n"

config :phoenix, :stacktrace_depth, 20

config :phoenix, :plug_init_mode, :runtime

config :phoenix_live_view,
  debug_heex_annotations: true,
  debug_attributes: true,
  enable_expensive_runtime_checks: true

config :swoosh, :api_client, false
