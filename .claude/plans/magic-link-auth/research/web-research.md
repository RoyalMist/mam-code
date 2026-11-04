# Web research summary (2026-11-04)

Versions installed: ash 3.37.2, ash_authentication 4.15.1, ash_authentication_phoenix 2.17.4, swoosh 1.29.3. Hammer is not installed (latest is 7.5.1).

## Hammer v7
- Define `defmodule MamCode.RateLimit do use Hammer, backend: :ets end` and supervise `{MamCode.RateLimit, clean_period: :timer.minutes(1)}`.
- `hit(key, scale_ms, limit)` returns `{:allow, count}` or `{:deny, retry_after_ms}`. The default algorithm is fixed window.
- ETS counters are per node.
- https://hammer.hexdocs.pm/readme.html

## Where to rate-limit
- The default MagicLink component uses `phx-submit` and calls `AshPhoenix.Form.submit` on `:request_magic_link` inside the LiveView. Real users never send an HTTP POST, so a Plug-only limit misses them.
- The LiveView path swallows errors and always shows the neutral flash.
- The HTTP path (`POST /auth/user/magic_link/request`) goes through AuthController success/failure, which needs a neutral `{:magic_link, :request}` clause.
- Getting the IP into the action: a plug calls `Ash.PlugHelpers.set_context(conn, %{remote_ip: ...})`, and `sign_in_route` copies that context into the LiveView session.
- `ash_rate_limiter` 2.0.1 (built on Hammer) exists, but it raises `LimitExceeded`, which becomes a 429. That isn't neutral by default.
- https://ash-rate-limiter.hexdocs.pm/readme.html

## Resend
- `adapter: Swoosh.Adapters.Resend, api_key: ...`. The adapter needs an api_client, and prod.exs already sets Req.
- DNS: SPF and DKIM, plus DMARC. Use a sending subdomain.
- Keep click tracking off. It rewrites links, which is bad for login links.
- The AshAuthentication guide suggests sending asynchronously (e.g. Oban) to avoid timing-based enumeration.
- https://swoosh.hexdocs.pm/Swoosh.Adapters.Resend.html, https://resend.com/docs/dashboard/domains/introduction, https://ash-authentication.hexdocs.pm/magic-links.html

## UI
- Overrides change CSS classes and text only; the markup structure is fixed.
- A custom LiveView (`AshPhoenix.Form.for_action(User, :request_magic_link)`) gives full control and the real socket IP via connect_info.
- An ElixirForum thread recommends a custom LiveView for the magic-link landing page.

## UX and security
- `require_interaction?` protects links from email scanners.
- Defaults: `single_use_token?` true, `prevent_hijacking?` true.
- Use neutral copy, and the same response when rate-limited.
- Same-device binding isn't built in and hurts users who open the email on their phone.
- Unverified: the agent cited a CVE (token replay) fixed in ash_authentication 4.15.0, from a lesser-known source. We're on 4.15.1 either way.
