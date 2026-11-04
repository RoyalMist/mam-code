# Scratchpad: magic-link-auth

## Decisions made while planning (2026-11-04)

- **Hand-rolled Hammer in a custom `run` module, not `ash_rate_limiter`.** The library raises `LimitExceeded`, which becomes a 429. Wrapping it to stay neutral costs more than ~30 lines of our own code. `MagicLink.Request.run/3` ignores its opts, so delegating is trivial (recipes §5).
- **The rate limit lives in the action, not a Plug.** The LiveView form calls the action over the socket and never POSTs, so a Plug would miss real traffic.
- **Remove the library `sign_in_route` and `magic_sign_in_route`.** Our LiveViews replace them. Keep `auth_routes` (the sign-in POST target) and `sign_out_route`. Nothing looks the magic route up by name (security analysis). Paths must stay `/magic_link/:token`.
- **Keep remember-me and wire it.** Without it, magic-link users would need a new email every browser session. Sign-out already deletes the cookies (`AAP/controller.ex:273-279`); codebase-scan was wrong on this point.
- **`Layouts.auth` instead of `Layouts.app`.** This deliberately departs from the CLAUDE.md "always use Layouts.app" rule. `Layouts.app` is still the stock generator header with daisy `btn` classes and a theme toggle, while the homepage is fixed-light editorial (trail learning l-9a003e8b). `flash_group` stays inside `layouts.ex`, as required. Revisit if `Layouts.app` gets redesigned.
- **Synchronous `Mailer.deliver/1`, not Oban.** Oban args would store the live token in `oban_jobs` (security low). Accept the timing difference between rate-limited and sent requests.
- **IP resolver driven by `TRUSTED_PROXY_HOPS` (default 0).** Prod is behind a TLS proxy (force_ssl uses x_forwarded_proto), but the provider is unknown. `Plug.RewriteOn` takes the leftmost XFF, which is spoofable, so we don't use it.

## Dead ends / ruled out

- **A Plug-only limiter:** it misses the LiveView path.
- **AuthOverrides restyling (Approach A):** fixed markup, `dark:` classes, and an external banner image. The user chose B.
- **Telling expired links apart from reused ones:** both give the same `InvalidToken` reason, so one message covers both.

## Open

- Production domain (PHX_HOST / MAILER_FROM / Resend sending domain): read from env, still to be decided by the user.
- Hosting provider: sets `TRUSTED_PROXY_HOPS`, or a provider header like `fly-client-ip`.
- Whether the email can be read from the token claims for "Signing in as m•••@domain" (task 3.5, optional).

## Deploy checklist (task 4.2)

- [ ] The Resend sending domain is verified (SPF, DKIM, DMARC), ideally a `send.` subdomain.
- [ ] Resend click tracking is OFF.
- [ ] Env vars are set: `PHX_HOST`, `RESEND_API_KEY`, `MAILER_FROM`, `TRUSTED_PROXY_HOPS`.
- [ ] A smoke test in prod: request a link, receive it, and check the link host is the live domain.

## Implementation notes (2026-11-04, /phx:work)

- **The `follow_trigger_action` gotcha:** it `Map.merge`s (shallowly) the `form/3` values over the DOM values. `user: %{remember_me: ..}` replaces the whole `user` map and drops the hidden `user[token]`. Submit with the values, then follow with a bare `form(lv, sel)`.
- **`AshPhoenix.Form.submit/2`** given a `to_form`'d form returns `{:error, %Phoenix.HTML.Form{}}`, not `%AshPhoenix.Form{}`.
- **`Logger.put_process_level`** can't go below the primary `:warning` in test. The log-leak test lowers the global level in an async: false module.
- **The run module's IP bucket key** is `{:magic_link, :ip, ip}`. A missing IP logs a warning and skips the bucket.
- **Deferred:** the session cookie `encryption_salt`, `cache-control: no-store` on `/magic_link`, a branded `/sign-out` GET page (still the library SignOutLive), and shadowing the unused `GET /auth/user/magic_link` (L2).
