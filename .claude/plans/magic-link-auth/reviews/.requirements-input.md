# Plan: Magic-link-only sign-in (Approach B)

Task board: mam #1 · Input: `interview.md` (brainstorm complete) · Depth: standard (auth → security-reviewed)

Research (read the referenced section before each task, it has verified snippets):
- `research/codebase-scan.md`: current wiring, file:line facts, gotchas
- `research/implementation-recipes.md`: §1–§9 verified code recipes (form, IP, landing POST, token check, run module, Hammer, remember-me, controller, tests)
- `research/security-analysis.md`: H1–H3, M1–M5, low findings
- `research/web-research.md`: Hammer, Resend, UX notes

## Goal

Users enter their email on a branded `/sign-in` page and get a one-time link (valid for 10 minutes). Opening it shows a branded "Sign in" page, and clicking signs them in or registers them. There is no password anywhere. Link requests are rate-limited, every response is neutral (no email enumeration), and production sends through Resend.

## System map

```
/sign-in  MamCodeWeb.SignInLive  (live_session, on_mount :live_no_user)
  └─ phx-submit → AshPhoenix.Form.submit(:request_magic_link, context: bypass + client_ip)
       └─ RequestMagicLink.run  (validate email → Hammer ip/global/email buckets)
            ├─ denied  → :ok (nothing sent)
            └─ allowed → MagicLink.Request.run → SendMagicLinkEmail (Swoosh → Resend)
                                                   link = url(~p"/magic_link/#{token}")
/magic_link/:token  MamCodeWeb.MagicLinkLive  (connected: token status hint)
  └─ "Sign in" → phx-trigger-action POST /auth/user/magic_link (user[token], user[remember_me], CSRF)
       └─ AshAuthentication plug → AuthController.success/4 | failure/3
            ├─ success → store_in_session (renews session) + remember-me cookie → redirect "/"
            └─ failure → "That link has expired or was already used" → /sign-in

POST /auth/user/magic_link/request (no-JS/bots) → same action → AuthController neutral clause
```

## Decisions (details and rationale in `scratchpad.md`)

- Custom LiveViews replace the library `sign_in_route` and `magic_sign_in_route`. Keep `auth_routes` (it serves the sign-in POST) and `sign_out_route`.
- Rate limiting: a hand-rolled custom `run` module with Hammer 7.5 + ETS (not `ash_rate_limiter`, which raises a 429 and isn't neutral). Buckets: IP 10/min, global ceiling, email 3/10 min. Denied requests return `:ok` and send nothing.
- Client IP: a single `MamCode.ClientIP` resolver driven by `TRUSTED_PROXY_HOPS` (default 0 = peer IP). IPv6 is bucketed by /64. If no IP is known, the IP bucket is skipped. Never use `Plug.RewriteOn :x_forwarded_for`.
- Remember-me: keep it. Add the `sign_in_with_remember_me` plug; sign-out already clears it.
- Sending stays synchronous with `Mailer.deliver/1` + logging. Oban is deferred, because it would put the token in job args.
- Production domain is unknown, so `PHX_HOST`, `MAILER_FROM` and `RESEND_API_KEY` use `System.fetch_env!`.

---

## Phase 1: Infrastructure (deps, IP, logging)

- [x] **1.1 [deps]** Add `{:hammer, "~> 7.5"}` to `mix.exs`. Create `lib/mam_code/rate_limit.ex` with `use Hammer, backend: :ets`. Add `{MamCode.RateLimit, clean_period: :timer.minutes(1)}` to `application.ex` children **before** `MamCodeWeb.Endpoint`. (recipes §6)
- [x] **1.2 [elixir]** `lib/mam_code/client_ip.ex`: pure `resolve(peer_ip, forwarded_for_headers)` plus `from_socket/1` for LiveView connect_info.
  - Reads `Application.get_env(:mam_code, :trusted_proxy_hops, 0)`. With 0, use the peer. With N, take the Nth-from-right XFF entry.
  - Normalizes to a string. Maps `::ffff:a.b.c.d` to IPv4. Truncates IPv6 to /64.
  - Returns `nil` when nothing is known. (security H1, recipes §2)
  - _Done: hammer 7.5.1. `from_connect_info(peer_data, x_headers)` is pure, so it lives in the same domain module with no Phoenix dependency, and the LV calls `get_connect_info` itself._
- [x] **1.3 [test]** `test/mam_code/client_ip_test.exs`: peer only; hops=1 with spoofed leftmost XFF; IPv6 /64 grouping; IPv4-mapped; nil.
- [x] **1.4 [phoenix]** `endpoint.ex`: add `connect_info: [:peer_data, :x_headers, session: @session_options]` to both websocket and longpoll.
- [x] **1.5 [phoenix]** Keep tokens out of logs (security H2):
  - `config :phoenix, :filter_parameters, ["password", "token", "secret"]` in `config/config.exs`.
  - `Plug.Telemetry` `log: {__MODULE__, :log_level, []}` in `endpoint.ex`, returning `false` for `path_info: ["magic_link" | _]`.
- [x] **1.6 [phoenix]** Session cookie: add `secure: true` in prod (security M5). Make `@session_options` config-driven, or add `same_site`/`secure` via a compile-time env check. Note this in the scratchpad if deferred.
  - _Done: `secure: Application.compile_env(:mam_code, :secure_session_cookie, false)`, set to true in `prod.exs`. Encryption salt is not added. Rate limits are in `config :mam_code, :magic_link_rate_limits`._
- [x] **1.7 [config]** Remove the misplaced `return_error_on_invalid_magic_link_token?` key at `config/config.exs:96`, which does nothing there.

## Phase 2: Domain (User action, sender)

- [x] **2.1 [ash]** `lib/mam_code/accounts/user/actions/request_magic_link.ex`: a custom `run` module (recipes §5).
  - Normalizes the email: trim + downcase for the bucket key.
  - Resolves the IP from `source_context[:client_ip]` (LiveView) or from `source_context[:ash_authentication_request]` via `ClientIP.resolve` (Plug path).
  - Checks the buckets in order IP → global → email, stopping at the first deny. Denied → `Logger.info` without PII, then `:ok`. Allowed → `AshAuthentication.Strategy.MagicLink.Request.run(input, [], context)`.
  - Limits come from opts and default to app config (`config :mam_code, :magic_link_rate_limits`), so tests can tune them.
  - _Done: keys are `{:magic_link, bucket, key}`. Opts are merged over app config. A missing IP logs a warning and skips the IP bucket. test.exs raises the global limit to 100k/min._
- [x] **2.2 [ash]** In `user.ex`:
  - `:request_magic_link` gets `run {RequestMagicLink, []}`.
  - Add email format and length validation (≤254, `~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/`) via `validate` on the generic action. If generic `validate` isn't supported in this Ash version, do the check inside the run module and return `{:error, ...}` as an input error (security M2).
  - _Done: generic actions accept `validate`, and it runs before `run`. Used the stricter security regex `~r/^[^\s@<>"]+@[^\s@<>"]+\.[^\s@<>"]+$/`. `log_out_everywhere()` is now argument-less._
  - Remove `apply_on_password_change? true` from `log_out_everywhere`.
- [x] **2.3 [elixir]** Rewrite `SendMagicLinkEmail`:
  - `Mailer.deliver/1` (no bang) and `Logger.error` on `{:error, reason}` without the token; always return `:ok`.
  - HTML-escape any echoed email (`Phoenix.HTML.html_escape/1`), or drop it.
  - Branded HTML body (paper/ink, indigo CTA button, inline styles) plus a `text_body`.
  - Copy: "This link expires in 10 minutes and can be used once" and "Didn't request this? You can ignore this email."
  - Subject: "Your sign-in link".
  - _Done: the address is not echoed at all, and the href is escaped. Brand indigo is `#6366f1` (hex for oklch 58% .233 277), with a Georgia fallback for the serif. On delivery failure it logs only the HTTP status or exception module._
- [x] **2.4 [test]** `test/mam_code/accounts/request_magic_link_test.exs` (`import Swoosh.TestAssertions`; context `%{private: %{ash_authentication?: true}, client_ip: unique_ip}`):
  - Existing user → one email to the right address.
  - New email → one email.
  - The 4th request for the same email within the window → `:ok` with no 4th email.
  - The IP limit hits across different emails.
  - An invalid email format → error, no email.
  - The email body is escaped.
  - Clear buckets with `:ets.delete_all_objects(MamCode.RateLimit)` in setup, and use unique IPs and emails per test.
  - _Done: 9 tests. Not clearing ETS (async tests would race), so keys are unique per test. Also covers case/whitespace sharing, a denied IP not spending the email budget, and the global ceiling._

## Phase 3: Web (router, LiveViews, controller)

- [x] **3.1 [phoenix]** `router.ex`:
  - Delete `sign_in_route` (incl. `register_path`/`reset_path`), `reset_route`, `confirm_route` (which currently 500s) and `magic_sign_in_route`.
  - Add `ash_authentication_live_session :unauthenticated_routes, on_mount: [{MamCodeWeb.LiveUserAuth, :live_no_user}]` with `live "/sign-in", SignInLive` and `live "/magic_link/:token", MagicLinkLive`. The path must stay exactly `/magic_link/:token`, because the sender uses that verified route.
  - Add `plug :sign_in_with_remember_me` before `:load_from_session` in `:browser`. (recipes §7, security low: `:live_no_user` only works inside `ash_authentication_live_session`)
  - _Done: `sign_out_route` is kept. GET `/sign-out` still renders the library SignOutLive page (out of scope)._
- [x] **3.2 [liveview]** `Layouts.auth` function component in `layouts.ex`: a fixed-light paper shell (logo mark from the homepage, centered card, `flash_group`, no theme toggle, no `dark:` classes), reusing the homepage tokens (`bg-paper text-ink`, `font-display`, `text-brand`, ink pill button). Both auth LiveViews start with `<Layouts.auth flash={@flash}>`.
  - _Done: also emits `<meta name="referrer" content="no-referrer">` (security L7). Added an `animate-fade-up` token to `@theme`. The inputs are hand-styled, because the imported `<.input>` is Mishka's themed field._
- [x] **3.3 [liveview]** `lib/mam_code_web/live/sign_in_live.ex` (recipes §1):
  - `client_ip` from `ClientIP.from_socket/1` only when `connected?`.
  - A form for `:request_magic_link` built in **one** private function that hard-codes the bypass context (security low).
  - `phx-change` validate and `phx-submit` request.
  - On `:ok` → the sent state "Check your inbox. If that address can sign in, a link is on its way. It expires in 10 minutes", with a "use a different email" reset. On `{:error, form}` → input errors only.
  - DOM ids: `#sign-in-form`, `#sign-in-email`, `#sign-in-submit`, `#sign-in-sent`.
  - _Done: `AshPhoenix.Form.submit/2` returns `{:error, %Phoenix.HTML.Form{}}` when given a `to_form`'d form, not `%AshPhoenix.Form{}`. Also added `#sign-in-reset` and `#sign-in-email-error`._
- [x] **3.4 [elixir]** `lib/mam_code_web/magic_link_token.ex`: `status(token)` → `:valid | :invalid` via `AshAuthentication.Jwt.verify(token, MamCode.Accounts.User)`, checking `act == "sign_in_with_magic_link"`. It's a hint only; the POST is the real check. (recipes §4)
  - _Done: returns `{:valid, identity | nil} | :invalid` (not a bare `:valid`) so 3.5 can show the masked email. Also has `mask_email/1`._
- [x] **3.5 [liveview]** `lib/mam_code_web/live/magic_link_live.ex` (recipes §3):
  - Mount assigns the token form and `status: :checking`. When connected, it runs `MagicLinkToken.status/1`.
  - `:valid`/`:checking` → a `<.form action={~p"/auth/user/magic_link"} method="post" phx-submit="sign_in" phx-trigger-action={@trigger_submit}>` with hidden `user[token]` and a `user[remember_me]` checkbox (default checked, "Keep me signed in").
  - `:invalid` → "This link has expired or was already used", plus `<.link navigate={~p"/sign-in"}>` "Send a new link".
  - DOM ids: `#magic-link-sign-in-form`, `#magic-link-sign-in-button`, `#magic-link-invalid`.
  - Optional (security M4): show "Signing in as m•••@domain" if the email can be read from the token claims. Skip it if not, and note that in the scratchpad.
  - _Done: M4 implemented: `#magic-link-identity` shows `m•••@domain` from the verified `identity` claim. Remember-me defaults to checked._
- [x] **3.6 [phoenix]** `AuthController` (recipes §8):
  - `success/4` `{:magic_link, :request}` → neutral "Check your inbox…" flash → redirect `/sign-in`, with no `store_in_session`.
  - `{:magic_link, _}` success → "Welcome back" → `return_to` or `/`.
  - `failure/3` `{:magic_link, :request}` → the same neutral flash. `{:magic_link, :sign_in}` → "That link has expired or was already used. Request a new one." → `/sign-in`.
  - Remove the dead `confirm_new_user`/`password` clauses.
  - Keep `store_in_session` (it renews the session id), and don't write the session by hand.
  - _Done: flash is "Welcome back!". A catch-all failure says "Something went wrong". `return_to` is validated (L6: must start with `/`, not `//` or `/\`)._
- [x] **3.7 [phoenix]** `home.html.heex:43,64`: both `/register` CTAs → `~p"/sign-in"` (keep the ids `#register-link` and `#hero-cta`, or rename and update the test). Update `page_controller_test.exs:9-10`.
  - _Done: kept the ids. The test asserts both CTAs point at `/sign-in`._
- [x] **3.8 [test]** `test/mam_code_web/live/sign_in_live_test.exs`:
  - The page renders `#sign-in-form`.
  - Submit → `#sign-in-sent` + `assert_email_sent`.
  - An unknown email shows the identical `#sign-in-sent` state.
  - A rate-limited submit shows the identical state with no email.
  - A signed-in user gets redirected to `/`.
  - Use `Plug.Test.put_peer_data` for a unique IP per test (recipes §9).
  - _Done: 6 tests. The "identical state" test compares the rendered `#sign-in-sent` HTML for an unknown and a known email. ConnCase gained `put_unique_peer/1`, `unique_email/1`, `magic_link_token/1` and `sign_in/3`._
- [x] **3.9 [test]** `test/mam_code_web/live/magic_link_live_test.exs` (recipes §9):
  - Extract the token from the sent email → mount → `#magic-link-sign-in-form` present, with the `_csrf_token` input present (security M3) → `render_submit` + `follow_trigger_action` → session has the user, redirect `/`.
  - Reuse of the same token → failure flash + `/sign-in`.
  - A garbage token → `#magic-link-invalid`.
  - Brand-new email → user created.
  - _Done: 5 tests. Gotcha: `follow_trigger_action` shallow-merges `form/3` values over the DOM, so `user: %{remember_me: ..}` drops the hidden `user[token]`. Submit with the values, then follow the trigger with a bare `form(lv, sel)`._
- [x] **3.10 [test]** `test/mam_code_web/controllers/auth_controller_test.exs`:
  - A no-JS `POST /auth/user/magic_link/request` → neutral flash, no session user.
  - `GET /magic_link/<token>` with `capture_log` → the token isn't in the logs (security H2).
  - Sign-out clears the session.
  - _Done: the log test lives in `magic_link_logging_test.exs` (async: false, because it lowers the global Logger level). Sabotage-checked: it fails if the endpoint logs `/magic_link`._

## Phase 4: Production config

- [x] **4.1 [config]** `config/runtime.exs` `:prod` block:
  - `host = System.fetch_env!("PHX_HOST")` (security H3).
  - `config :mam_code, MamCode.Mailer, adapter: Swoosh.Adapters.Resend, api_key: System.fetch_env!("RESEND_API_KEY")`.
  - `config :mam_code, :mailer_from, {"Mam", System.fetch_env!("MAILER_FROM")}`.
  - `config :mam_code, :trusted_proxy_hops, String.to_integer(System.get_env("TRUSTED_PROXY_HOPS", "0"))`.
  - _Done: verified with `Config.Reader.read!(..., env: :prod)`. Note that `TOKEN_SIGNING_SECRET` was already required._
- [x] **4.2 [docs]** Deploy checklist in `scratchpad.md`, or in the README if one is used:
  - Verify the sending domain in Resend (SPF, DKIM, DMARC; use a subdomain).
  - Keep click tracking **off**.
  - Set the four env vars.
  - Set `TRUSTED_PROXY_HOPS` to match the host's proxy chain.
  - _Done: added a "Production configuration" section to README.md. The scratchpad checklist is unchanged._

## Phase 5: Verification

- [x] **5.1** Run `mix compile --warnings-as-errors && mix format --check-formatted` after each phase, and `mix precommit` at the end.
  - _Done: precommit is green, 39 tests. Credo --strict shows no new issues (5 pre-existing)._
- [x] **5.2** Manual dev flow (task #1 item 1): `/sign-in` → `/dev/mailbox` → open the link → Sign in → `/`, signed in. Do it for an existing user and a brand-new email. Check that a reused link shows the friendly expired message.
  - _Done in the browser (dev server restarted for the new dep): new email → sent state → local mailbox → landing shows `e•••@example.com` → Sign in (real CSRF POST) → `/` signed in, "Welcome back!". Sign out → the same link shows `#magic-link-invalid`. No token in the dev logs. The existing-user path is covered by tests only._
- [x] **5.3** Check that `/register`, `/reset`, `/password-reset/x` and `/confirm_new_user/x` now return 404.
  - _Done: all four return 404._

## Iron Law check

- **LV #1** No DB queries in a disconnected mount: the token check and IP lookup only run when `connected?`. Form building has no DB query.
- **Sec #9** Every `handle_event` is authorized: the only events are pre-auth by design. Authorization is the AshAuthentication bypass, built server-side in one function, never from params.
- **Sec #10** No `raw/1`. The email HTML escapes user input.
- **OTP #11** The Hammer ETS process exists for shared counter state, which is a real runtime reason.
- **Ecto/Ash:** no `Repo` calls; everything goes through Ash actions.

## Risks

- **Hosting proxy unknown:** if `TRUSTED_PROXY_HOPS` is wrong, the IP limit either bunches everyone into one bucket (0 behind a proxy) or can be spoofed (too high). The global and email buckets still cap abuse. Confirm the value at deploy time.
- **Per-node ETS:** with DNSCluster and more than one node, limits are per node. That's acceptable for now.
- **Remember-me cookie is `secure: true`:** Safari drops it on `http://localhost`, so test remember-me in Chrome or Firefox locally.
- **Timing side channel:** rate-limited requests return faster than ones that send mail. This was accepted at these limits; Oban would remove it later.
- **Library drift:** custom LiveViews don't get ash_authentication_phoenix UI updates. The security logic stays in the library actions.

## Out of scope

- The stock `Layouts.app` header and theme toggle.
- Account settings.
- Changing email address.
- Oban async sending.
- A distributed rate-limit backend.
- `ash_rate_limiter`.
