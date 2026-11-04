# Security analysis: magic-link auth (Approach B)

Analyzed 2026-11-04 against ash_authentication 4.15.1, AAP 2.17.4, phoenix 1.8.16, plug 1.20.3.
`AA` = `deps/ash_authentication/lib/ash_authentication`, `AAP` = `deps/ash_authentication_phoenix/lib/ash_authentication_phoenix`.

No Critical findings. The library gets the core primitives right: session renewal, atomic single-use
revocation, an `act` claim check, and secure remember-me cookie flags. The risks are in the glue Approach B adds:
client-IP derivation, logging, config defaults, and the rate-limit design.

## Verified OK (no plan task needed beyond "keep using the library helper")

- **Session fixation.** `store_in_session/2` calls `Conn.configure_session(conn, renew: true)` before writing the subject (`AA/plug/helpers.ex:17-28`). The remember-me sign-in also goes through `store_in_session` (`AA/plug/helpers.ex:84-110`). **Don't add a manual `put_session`** in AuthController. `store_in_session(conn, nil)` is a no-op (`helpers.ex:44`), so the only bug with the `{:magic_link, :request}` path is the misleading flash.
- **Single use under concurrency.** `TokenResource.revoke(..., single_use?: true)` does a conditional upsert (`purpose != "revocation"`, `return_skipped_upsert?`). Exactly one concurrent caller wins (`AA/token_resource/actions.ex:268-349`). `SignInChange` checks the signature, the `act == sign_in_with_magic_link` claim, and the subject, then revokes in `before_action` (`AA/strategies/magic_link/sign_in_change.ex:23-38, 64-91`). Session JWTs and remember-me tokens can't be replayed as magic-link tokens.
- **Policy-bypass context can't be injected from outside.** On the Plug path, the Dispatcher *replaces* the Ash context with server-derived `ash_authentication_request` only (`AA/plug/dispatcher.ex:74-90`). `Actions.request` adds `private.ash_authentication?` itself (`AA/strategies/magic_link/actions.ex:43-46`). HTTP params never reach the context. User and Token aren't exposed via AshJsonApi: the Accounts domain has only AshAdmin, and the admin route is dev-only (`lib/mam_code/accounts.ex:6`, `router.ex:117-125`).
- **Remember-me cookie flags.** `http_only: true, secure: true, same_site: "Lax"` (`AA/strategies/remember_me/plug/helpers.ex:87-95`). The default lifetime is 30 days.
- **Sign-out already clears remember-me.** AAP `clear_session/2` calls `delete_all_remember_me_cookies`, `revoke_bearer_tokens`, `revoke_session_tokens`, and then `Plug.Conn.clear_session` (`AAP/controller.ex:273-278`). The codebase-scan claim that sign-out doesn't delete the cookies is **wrong**. Only add the `sign_in_with_remember_me` plug, and add a test that sign-out removes the cookie. Sign-out is `DELETE` and CSRF-protected (`AAP/router.ex:500`).
- **The library accept page** (`GET /auth/user/magic_link?token=`) HTML-escapes the token and path (`AA/strategies/magic_link/sign_in_form.html.eex:10-11`). It has no `_csrf_token`, so its POST fails `protect_from_forgery`. That makes it unusable but not exploitable.
- **Email links use the configured endpoint host**, not the request `Host` header (`url/1`). There's no host-header injection.
- **The Referer leaks only the origin today.** `put_secure_browser_headers` sets `referrer-policy: strict-origin-when-cross-origin` (`deps/phoenix/lib/phoenix/controller.ex:1412`). The Google Fonts `@import` (`assets/css/app.css:1`) is requested with the stylesheet as its referrer, not the page URL.
- **Removing `magic_sign_in_route` is safe.** Nothing in AA or AAP resolves it by name. Only the installer and the require-interaction warning text mention it (`AA/strategies/magic_link/transformer.ex:191-215`, which fires only when `require_interaction?` is false). The sender uses the verified route `~p"/magic_link/#{token}"` (`send_magic_link_email.ex:36`), so the custom LiveView **must mount exactly `live "/magic_link/:token"`** or `--warnings-as-errors` fails. The sign-in POST target is the `auth_routes` match, not `magic_sign_in_route`.

---

## High

### H1. Client IP is spoofable or collapsed behind a proxy, so the IP limit can be bypassed or become a global DoS
- **Evidence:**
  - The Dispatcher uses socket `peer_data` (`AA/plug/dispatcher.ex:74-78`), which is the proxy IP behind a load balancer.
  - `Plug.RewriteOn :x_forwarded_for` takes the **leftmost** XFF entry (`deps/plug/lib/plug/rewrite_on.ex:133-137`), and that entry is client-controlled when the proxy appends.
  - LiveView `x_headers` has the same problem.
  - prod already sits behind something that sets `x-forwarded-proto` (`config/prod.exs:15`).
  - **Failure modes:**
    - (a) Using peer_data behind a proxy puts every user in one 10/min bucket, so an attacker can lock out sign-in for everyone.
    - (b) Using the leftmost XFF lets an attacker rotate a fake IP per request and gives unlimited sends.
- **Plan tasks:**
  1. Write one pure function `MamCode.ClientIP.resolve(peer_ip, forwarded_for_headers)`.
     - Drive it from runtime config `:trusted_proxy_hops` (env `TRUSTED_PROXY_HOPS`, default `0`). With 0, ignore XFF and use the peer.
     - With N, take the **Nth-from-right** entry.
     - Or read a provider header the edge overwrites, such as `fly-client-ip` or `cf-connecting-ip`, chosen by config.
  2. Use it on **both** paths:
     - In the run module, from `context.ash_authentication_request.{remote_ip, x_forwarded_for}`.
     - In SignInLive, from `get_connect_info(socket, :peer_data)` and `:x_headers`. Endpoint: `websocket: [connect_info: [:peer_data, :x_headers, session: @session_options]]`, and the same for longpoll.
  3. **Don't** use `Plug.RewriteOn, [:x_forwarded_for]`.
  4. Normalize the format: `:inet.ntoa |> to_string`. Map IPv4-mapped IPv6 `::ffff:a.b.c.d` to IPv4. **Bucket IPv6 by /64** (an attacker can trivially own 2^64 addresses).
  5. If no IP is available (iex or a future entry point), skip the IP bucket and log a warning. Never bucket on a shared `"nil"` key.
  6. Unit-test the resolver against spoofed-leftmost XFF.

### H2. Magic-link tokens are written to production logs
- **Evidence:**
  - `Phoenix.Logger.phoenix_endpoint_start` logs `"GET " <> conn.request_path` at `:info` (`deps/phoenix/lib/phoenix/logger.ex:240-248`). prod's level is `:info` (`config/prod.exs:29`), so every `GET /magic_link/<jwt>` lands in the logs.
  - `filter_parameters` isn't configured anywhere (the Phoenix default is `["password"]`). That means the `"token"` param shows in the router "Parameters:" line and the LiveView MOUNT log (`deps/phoenix_live_view/lib/phoenix_live_view/logger.ex:81`) whenever the level is `:debug`.
  - Because of `require_interaction?`, a user who opens the page and doesn't click leaves a live token (up to 10 min) in the logs. Anyone with log access can then sign in as that user.
- **Plan tasks:**
  1. In `config/config.exs`, set `config :phoenix, :filter_parameters, ["password", "token", "secret"]`.
  2. In `endpoint.ex`, use `plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint], log: {__MODULE__, :log_level, []}` with:
     - `def log_level(%{path_info: ["magic_link" | _]}), do: false`
     - `def log_level(_), do: :info`

     Optionally emit a redacted line yourself.
  3. Add a test with `ExUnit.CaptureLog` showing that a GET to `/magic_link/<token>` doesn't log the token.

### H3. `PHX_HOST` falls back to `example.com`, so live tokens could be mailed to a third-party domain
- **Evidence:** `config/runtime.exs:73`, `host = System.get_env("PHX_HOST") || "example.com"`. That host builds `url(~p"/magic_link/#{token}")` in the email. A missed env var sends real, valid tokens to `example.com` when users click, and it breaks `check_origin` for the LV socket.
- **Plan task:** Use `System.fetch_env!("PHX_HOST")` in the `:prod` block, so the release fails to boot if it's unset. Do the same for `RESEND_API_KEY` and `MAILER_FROM`. Keep Resend click tracking **off**, because its link rewriting would route tokens through a tracking domain. Add this to the deploy checklist.

## Medium

### M1. The rate-limit design: victim lockout, check ordering, and unbounded key cardinality
- **Evidence:** This is the planned run module wrapping `MagicLink.Request.run/3` (`user.ex:89-95`).
  - **Lockout:** an attacker can stay under the IP limit and spend `email:victim` 3 times per 10 min forever. The victim then gets a neutral "we sent a link" and no email. The limit is mitigated by the fact that those 3 attacker-triggered requests *did* send valid links to the victim's inbox, and old tokens aren't invalidated by new requests.
  - **Cardinality:** each distinct email creates an ETS key. Many IPs (or IPv6 without /64 bucketing) × 10/min × a 10-min window can mean millions of keys.
- **Plan tasks:**
  1. Order the checks as **IP → global → email**, short-circuiting on the first deny, so denied IPs don't spend victims' email budgets.
  2. Add a **global ceiling** bucket, for example `{"ml:global"}` at 300/min. It caps ETS growth and the Resend quota and reputation. Emit `:telemetry`/`Logger.warning` on deny so lockouts and floods are visible.
  3. Normalize the email key: `to_string |> String.trim |> String.downcase`. Ash `:ci_string` trims but **preserves case** unless `casing:` is set (`deps/ash/lib/ash/type/ci_string.ex:150-172`), so `Foo@x` and `foo@x` would otherwise be separate buckets.
     - Optionally, also strip a `+tag` **for the bucket key only**. Never strip it for the identity.
  4. Prefix keys (`"ml:ip:"`, `"ml:email:"`) and bound key size via M2's length validation.
  5. Configure the Hammer ETS `clean_period` explicitly, for example 1 min.
  6. Put the "use the most recent link in your inbox" hint in the neutral message.
  7. Tests: case variants and whitespace variants share a bucket; a denied IP doesn't increment the email bucket; denied requests send no email and still return `:ok`.

### M2. HTML injection into a legitimately sent email, and no email format validation
- **Evidence:**
  - The sender interpolates `params[:email]` raw into `html_body` (`send_magic_link_email.ex:31-38`).
  - `:ci_string` doesn't validate format (`user.ex:91`).
  - Quoted local parts can carry `<a href=...>` markup into a mail sent from our verified domain. That's a phishing-content injection.
- **Plan tasks:**
  1. Don't echo the address in the body, or escape it with `Phoenix.HTML.html_escape/1 |> Phoenix.HTML.safe_to_string/1`. Escape the URL too.
  2. Add a `text_body`.
  3. Add `validate match(:email, ~r/^[^\s@<>"]+@[^\s@<>"]+\.[^\s@<>"]+$/)` and `string_length(:email, max: 254)` to `:request_magic_link`. Run the validation **before** the limiter so invalid input doesn't create buckets.
  4. Make sure both the LV and the Plug `failure/3` `{:magic_link, :request}` clause render the same neutral message on validation errors.

### M3. The phx-trigger-action CSRF token must be present, and tests won't catch it if it's missing
- **Evidence:**
  - `auth_routes` sits inside the `:browser` pipe with `protect_from_forgery` (`router.ex:9-17, 53-56`).
  - `<.form action=... method="post">` emits `_csrf_token` automatically, and the LiveView loads CSRF state from the session.
  - `Phoenix.ConnTest` sets `:plug_skip_csrf_protection`, so a missing token passes tests and fails in prod with a 403.
- **Plan tasks:**
  1. Build the landing form with `<.form for={@form} action={~p"/auth/user/magic_link"} method="post" phx-submit="submit" phx-trigger-action={@trigger_action}>`. **Never** set `csrf_token={false}`.
  2. Render the token hidden input from the server assign, not from event params.
  3. Test: `assert has_element?(view, "#magic-link-form input[name='_csrf_token']")`, then use `follow_trigger_action/2` to drive the POST.

### M4. Login CSRF / account swap via a forwarded magic link
- **Evidence:** This is inherent to magic links. An attacker requests a link for `attacker@evil`, sends the victim `/magic_link/<attacker-token>`, and the victim clicks "Sign in". The victim is now in the attacker's account and may enter data there. `require_interaction?` adds a click but no context.
- **Plan task:** On MagicLinkLive (connected mount only), `AshAuthentication.Jwt.peek/1` the token and show "Signing in as `m***@domain`" using the `identity` claim. This leaks nothing new, because the token holder can already sign in. Optional and stronger: bind the request to the browser with a nonce cookie. The trade-off is that this breaks cross-device sign-in, so record it as deferred.

### M5. The session cookie lacks `secure` and isn't encrypted
- **Evidence:** `endpoint.ex:7-12` has only `same_site: "Lax"`. `force_ssl` with HSTS (`prod.exs:13-21`) doesn't protect the very first `http://` request, and the cookie carries the session JWT (`require_token_presence_for_authentication? true`).
- **Plan task:** Add `secure: Application.compile_env(:mam_code, :secure_session_cookie, false)` and set it to true in `prod.exs`. Consider adding `encryption_salt`. Pass the same options to the LV socket `connect_info`.

## Low

- **L1. Timing enumeration.** The existing-user and new-user paths both mint a token and send synchronously (`AA/strategies/magic_link/request.ex:16-74`), so latency is dominated by the Resend call. A denied request returns faster but doesn't correlate with whether the account exists. **Task:** use `Mailer.deliver/1` (non-bang) and log `{:error, reason}` without the token or email body. If you choose Oban, **don't put the token in args**. Args persist in `oban_jobs` and are logged by `Oban.Telemetry`'s default logger if it's attached (`deps/oban/lib/oban/telemetry.ex:298, 524`). The job should receive `%{"email" => normalized}` and mint and send inside the worker (the planner must verify how to invoke `MagicLink.Request` without re-running the limiter), or accept synchronous sending.
- **L2. Reduce the attack surface of the unused Plug request endpoint.** The custom LV never uses `POST /auth/user/magic_link/request` or `GET /auth/user/magic_link`. `auth_routes` defines individual `match` routes (`AAP/router.ex:164-167`), so a route declared **above** `auth_routes` shadows them. **Task:** either shadow both with a 404 controller action (cheaper for bots than an LV socket), or keep them and rely on H1 plus an explicit neutral `{:magic_link, :request}` clause in `success/4` and `failure/3`. If you keep them, add a test for each.
- **L3. Blanket policy bypass in a LiveView.** `private.ash_authentication?: true` authorizes **every** action on User and Token (`user.ex:98-102`, `token.ex:81-86`). **Tasks:**
  - Build the context in one private function in SignInLive that hard-codes `:request_magic_link`.
  - Never derive the action name or context from params or session.
  - Document in the module that `handle_event("request" | "validate")` is intentionally public. Authorization there is `:live_no_user` plus the action-level rate limit, which satisfies Iron Law 9.
  - MagicLinkLive's `"submit"` only flips `trigger_action` and runs no action.
- **L4. `live_no_user` only works if `current_user` is assigned.** `LiveUserAuth` reads `socket.assigns[:current_user]` (`live_user_auth.ex:32-38`). Mount the custom LVs inside `ash_authentication_live_session`, or prepend `{LiveUserAuth, :current_user}`, or signed-in users won't be redirected.
- **L5. Pre-validating the token on mount.**
  - It doesn't leak anything: tokens are unguessable, and expired and reused tokens are indistinguishable anyway (one message).
  - But `Jwt.verify/2` hits the DB (revocation check), so do it **only when `connected?(socket)`**, or with `assign_async`, per Iron Law 1. Treat the result as advisory, because the POST is authoritative.
  - Never call the sign-in action to "check", since that consumes the token.
  - Don't log the token on failure.
- **L6. Open redirect.** `return_to` is read only from the session (`auth_controller.ex:6, 57`), and nothing sets it today. If the plan adds `return_to`, store only server-derived `conn.request_path` and validate it on read: it must start with `/`, must not start with `//` or `/\`, and falls back to `~p"/"`.
- **L7. Referrer hardening.** Set `referrer-policy: no-referrer` on `/magic_link/*` (via `put_resp_header` in a route-scoped plug, or a `<meta name="referrer">` in the auth layout) as a guard against external links or images added later. Also send `cache-control: no-store`.
- **L8. The fixed-window burst.** Hammer's default fixed window allows up to 2× the limit at a window boundary. That's acceptable at these limits. Note it in the module doc.
