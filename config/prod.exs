import Config

config :mam_code, MamCodeWeb.Endpoint, cache_static_manifest: "priv/static/cache_manifest.json"

config :mam_code, MamCodeWeb.Endpoint,
  force_ssl: [
    rewrite_on: [:x_forwarded_proto],
    exclude: [
      hosts: ["localhost", "127.0.0.1"]
    ]
  ]

config :mam_code, :secure_session_cookie, true

config :swoosh, api_client: Swoosh.ApiClient.Req

config :swoosh, local: false

config :logger, level: :info
