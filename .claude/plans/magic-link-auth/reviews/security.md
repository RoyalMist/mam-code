# Security review: magic-link auth (implementation on feat/magic-link-auth)

Reviewed 2026-11-04 against the uncommitted diff vs `main` and the untracked files. Library claims were checked in `deps/`
(ash_authentication 4.15.1, ash_authentication_phoenix, phoenix, phoenix_live_view, plug, ash, swoosh 1.29.3, hammer).
This was a read-only review: no source files were changed.

**Verdict:** there are no BLOCKERs. The prior H/M findings are implemented and the code matches the claims. There are 4 WARNINGs.
Two are deploy and availability problems in the rate-limit and IP-resolution design. One leaves the M4 mitigation weaker than intended.
One is a token leak through crash reports.

---

## Prior findings: status

| ID | Status | Evidence / note |
|----|--------|-----------------|
| H1 client IP | ADDRESSED (see W2, S1) | `client_ip.ex:19-37` takes the Nth-from-right XFF entry. `:62-66` handles IPv4-mapped addresses and the IPv6 /64. Both paths use it: the LV via `sign_in_live.ex:18-24` and `endpoint.ex:15-17` connect_info, and the Plug via `request_magic_link.ex:68-69` and dispatcher `remote_ip` / `x_forwarded_for` (`AA/plug/dispatcher.ex:74-90`). `Plug.RewriteOn` isn't used. The default of 0 and the fail-open nil path are covered in W2 and S1. |
| H2 tokens in logs | ADDRESSED (residual: W4) | `config.exs` sets `filter_parameters ["password","token","secret"]`. `endpoint.ex:51,65-66` has `log_level(["magic_link"\|_]) -> false`. Every LV log call site uses `filter_values` (MOUNT, HANDLE PARAMS, and the event logs in `phoenix_live_view/logger.ex`), and so does the router dispatch log. `filter_values` recurses, so `user[token]` on the POST is filtered. LV join payloads (`url`, `_live_referer`) are never logged on the happy path, because `Phoenix.LiveView.Channel` doesn't go through `Phoenix.Channel.Server`'s `channel_joined` log. The test covers only the dead render (`magic_link_logging_test.exs`). |
| H3 PHX_HOST fallback | ADDRESSED | `runtime.exs:74` uses `System.fetch_env!("PHX_HOST")`. `RESEND_API_KEY` and `MAILER_FROM` also use `fetch_env!` (`:138-142`). |
| M1 rate-limit design | ADDRESSED (new issue: W1) | The order is IP → global → email with short-circuit (`request_magic_link.ex:29-41`). The global ceiling is 300/min. The email key is trimmed and downcased (`:62`). Keys are tuples `{:magic_link, bucket, key}`. `clean_period` is 1 min (`application.ex`). The "use the most recent link" hint is present. Tests cover ordering, variants, and global. A global deny produces only `Logger.warning`, with no telemetry or alerting. |
| M2 email HTML injection / validation | ADDRESSED | The address is no longer echoed. The href is HTML-escaped (`send_magic_link_email.ex:65`). There's a `text_body`. `string_length` (254) and `match` run on `ActionInput` (`ash/.../match.ex:54`, `string_length.ex:73`) before `run`. `ci_string` trims by default, so `$` can't be bypassed with a trailing `\n`. The single-`@` regex blocks multi-recipient injection. |
| M3 trigger-action CSRF | ADDRESSED | `<.form action=… method="post">` emits `_csrf_token`. The test asserts it (`magic_link_live_test.exs:28`). The token hidden input comes from the server assign (`magic_link_live.ex:100`), not from event params. |
| M4 login CSRF / account swap | PARTIAL (see W3) | The masked identity is shown, but `m•••@gmail.com` gives almost no assurance on shared mail providers. |
| M5 session cookie | PARTIAL (encryption DEFERRED) | `secure: compile_env(...)` (`endpoint.ex:12`), true in `prod.exs`. The same options go to LV connect_info. `encryption_salt` is deferred in the scratchpad. |
| L1 timing / Oban | ADDRESSED | Sending is synchronous with non-bang `Mailer.deliver/1`. The error log is reduced to `{:http_status, n}` or the exception module (`send_magic_link_email.ex:37-49`). Existing and new addresses both mint and send (`AA/strategies/magic_link/request.ex:33-72`), so timing doesn't reveal existence. |
| L2 unused Plug endpoints | PARTIAL (shadowing DEFERRED) | Neutral `{:magic_link, :request}` success and failure clauses are in place and tested (`auth_controller.ex:9,23`). The `GET /auth/user/magic_link` accept page is still routed; it's deferred. |
| L3 blanket bypass in LV | ADDRESSED | The bypass is built in one private function, hard-coded to `:request_magic_link` (`sign_in_live.ex:54-71`). The moduledoc documents the public events. Params can't reach the context (AshPhoenix only takes action params; there are no nested forms). |
| L4 live_no_user | ADDRESSED | `ash_authentication_live_session` with `on_mount: [{LiveUserAuth, :live_no_user}]` (`router.ex:63-67`). AAP prepends `LiveSession`, which assigns `current_user`. Tested at `sign_in_live_test.exs:79`. |
| L5 pre-validate token | ADDRESSED (residual: W4) | Runs only on the connected mount and is advisory. `Jwt.verify` swallows all failures into `:error` (`AA/jwt.ex:201-210`). The `act` and `sub` checks are in `magic_link_token.ex:20-28`. It never consumes the token. |
| L6 open redirect | ADDRESSED | `safe_return_to` (`auth_controller.ex:53-57`), with Phoenix's `classify_local_path` as a second layer (`phoenix/url.ex:20-30`, which raises on `\\`, `/%`, `/\t`). Nothing sets `:return_to` today. |
| L7 referrer / cache | PARTIAL (`no-store` DEFERRED) | `<meta name="referrer" content="no-referrer">` is in `Layouts.auth`. It sits in the body, which browsers honour on insertion. `cache-control: no-store` is deferred. |
| L8 fixed-window burst | ADDRESSED | Documented in the `RateLimit` moduledoc. |

---

## New findings

### BLOCKER
None.

### WARNING

**W1. The global ceiling is a cheap, silent sign-in DoS for every user.** `config/config.exs` (`global: {300, 1 min}`), `request_magic_link.ex:29-36`
- **Attack:** 30 IPv4 addresses, or 30 IPv6 /64s, each send 10 requests/min. Any VPS with a routed /56 has 256 /64s. That drains the 300/min global bucket. Every legitimate user then sees "Check your inbox" and gets no email, indefinitely. They get no error and no retry hint.
- **Related abuse:** combined with `+tag` variants (`victim+1@…`, `victim+2@…`, each its own email bucket), the same budget becomes a mail-bomb aimed at one inbox, which also burns Resend reputation.
- **Impact:** a total outage of sign-in (availability) at a cost of about 30 addresses. The only signal is a `Logger.warning`.
- **Fix (pick one or more):**
  - Exempt requests for **existing** users from the global bucket. The global cap mainly protects against registration-spam and ETS growth.
  - Raise the global cap to match the real Resend quota.
  - Bucket IPv6 at /56 or /48 for the IP limit.
  - Strip `+tag` and lowercase the domain **for the email bucket key only**.
  - Emit `:telemetry` on deny and alert on it.

**W2. `TRUSTED_PROXY_HOPS` defaults to 0 in prod, and a bad value crashes every sign-in at runtime.** `config/runtime.exs:145-148`, `client_ip.ex:19-24`
- **Default of 0:** prod runs behind a TLS proxy (`prod.exs:13-20` rewrites `x_forwarded_proto`). With the default, `peer_data` is the proxy address, so **every user shares one 10/min IP bucket**. That's the H1(a) global lockout the analysis warned about. It happens silently if the deploy checklist step is missed, which contradicts the fail-closed treatment H3 gave to PHX_HOST.
- **Negative value:** `TRUSTED_PROXY_HOPS=-1` parses to `-1`, and `resolve/3` has clauses only for `0` and `> 0`. That raises `FunctionClauseError` in `SignInLive.mount` (connected) and in the run module. Every sign-in page then crashes, each with an error-level crash report.
- **Non-integer value:** a non-integer value raises a bare `ArgumentError` at boot. That fails closed, which is acceptable, but the message is cryptic.
- **Fix:**
  - Use `System.fetch_env!("TRUSTED_PROXY_HOPS")` in prod, so it must be chosen explicitly.
  - Parse with `Integer.parse` and require `>= 0`, raising a descriptive message at boot.
  - Add a catch-all `resolve/3` clause, or a guard at config load.

**W3. The masked identity barely mitigates M4 (login CSRF / account swap).** `magic_link_token.ex:39-47`, `magic_link_live.ex:84-86`
- **Attack:** the victim is `mia@gmail.com`. The attacker requests a link for their own `mallory@gmail.com` and forwards it to the victim. The page reads "You're signing in as **m•••@gmail.com**", which is identical to what the victim would see for their own account. "Keep me signed in" is pre-checked (`magic_link_live.ex:23`), so the victim stays in the attacker's account for 30 days and may enter data there.
- **Second gap:** the regex allows non-ASCII, so an attacker with a homoglyph IDN domain (`gmаil.com`, Cyrillic а) can match even custom domains.
- **Impact:** the M4 mitigation gives little assurance for the most common mail providers.
- **Fix:**
  - Show more of the local part, such as `mi•••a@gmail.com` or the full address. Per the prior analysis, the link holder can already sign in, so displaying it leaks nothing new.
  - Render non-ASCII domains as punycode, or restrict emails to ASCII.
  - Consider defaulting remember-me to unchecked.

**W4. Live tokens reach error logs via LiveView crash reports.** `magic_link_live.ex:15-50`, `sign_in_live.ex:35-52`; `phoenix_live_view/lib/phoenix_live_view/channel.ex:99-105,476-478`
- **How it leaks:** `Phoenix.LiveView.Channel.format_status(:terminate, …)` returns the **full state**, and the crash report's "Last message" for a mount is the join payload. Both are unfiltered by `filter_parameters`, and both carry the token:
  - `assigns.token`
  - `url: …/magic_link/<jwt>`
  - after a live navigation from the landing page, `_live_referer: …/magic_link/<jwt>` in `connect_params`, also inside `SignInLive`'s state

  Any crash in these LVs therefore writes a live token at `:error`, and to any error tracker.
- **Triggers:**
  - A malformed client event crashes the LV: `handle_event("sign_in", %{"user" => "x"})` → `get_in` on a binary raises, and `handle_event("validate"/"request")` has no fallback clause for a missing or non-map `"user"`. This only leaks the sender's own token.
  - Any infrastructure fault during the connected mount (`MagicLinkToken.status` → DB) or `request`.
- **Impact:** with log access, someone can sign in as the user within the 10-minute window. The exposure is narrow, but it defeats the purpose of H2.
- **Fix:**
  - Run `MagicLinkToken.status/1` in `assign_async` / `start_async`. A task crash logs the closure, not its captured values.
  - Make the event heads total: pattern-match `%{"user" => %{} = params}` and add a catch-all `handle_event/3` that ignores anything else.
  - Optionally, keep the token out of assigns on the server and render it only once. This is hard with LV re-renders, so the first two items are the practical fix.
  - Configure the error tracker or log filter to scrub `/magic_link/` URLs.

### SUGGESTION

- **S1. The nil-IP path fails open.** `client_ip.ex:32-35,54-58`; `request_magic_link.ex:44-47`
  - If the trusted Nth-from-right entry doesn't parse, `resolve` returns `nil` and the IP limit is skipped for that request, with a warning per request. Formats that cause this include `ip:port`, `[v6]`, `unknown`, `for=` style headers, or a zone id. If the proxy writes such a format, the IP limit is silently off for all traffic.
  - **Fix:** fall back to the normalized peer, or to a single low-limit `:unknown_ip` bucket. Strip `:port` and brackets before parsing. Rate-limit the warning.
- **S2. Direct exposure bypasses XFF trust.**
  - The Dockerfile `EXPOSE 4000` and runtime bind to `::` (`runtime.exs:85`). If the app port is reachable without the proxy and hops is `>0`, a client sends `X-Forwarded-For: <random>` and the hops-th-from-right entry is client-controlled. That gives unlimited IP rotation.
  - The same applies to `force_ssl rewrite_on: x_forwarded_proto`, which is pre-existing.
  - **Fix:** add a deploy-checklist item saying the app port must be private (only the proxy can reach it). Optionally also check that `peer` is in a trusted-proxy CIDR before honouring XFF.
- **S3. `client_ip` lives in the top-level action context.** `request_magic_link.ex:65`
  - Any future caller that forwards user-influenced context (a JSON API route, an AshAi tool, a new form) could choose its own bucket key. Today no such path exists: the Dispatcher replaces the context, and Accounts has only AshAdmin, which is dev-only.
  - **Fix:** namespace it, for example `private: %{mam_client_ip: ip}`, and document that only `SignInLive` sets it.
- **S4. The log-leak test covers only the dead render.** `test/mam_code_web/controllers/magic_link_logging_test.exs:15-26`
  - Extend it to the connected `live/2` mount, the `"sign_in"` event, and the `POST /auth/user/magic_link`, all at `:debug`. Assert that the token is absent in each.
- **S5. Proxy, CDN and Resend logs see the full path.**
  - The edge's access logs, and Resend if click tracking is ever turned on (it rewrites links), will contain `/magic_link/<jwt>`. That's outside the app. Open tracking is a pixel and doesn't carry the link.
  - **Fix:** add a checklist line to disable or trim path logging on the edge, or accept the risk.

### Verified OK (new code)

- **Enumeration:**
  - The LV path renders the same `#sign-in-sent` for sent, unknown, and throttled requests.
  - The Plug path redirects with the same flash for success and failure.
  - Validation errors depend only on the format, not on whether the account exists.
  - DB errors from `Request.run` return `{:error, _}` independent of the account.
  - The existing-user and new-address branches do the same work: a read, a token insert, and a synchronous send.
- **Policy bypass:** on the Plug path the Dispatcher overwrites the context (`AA/plug/dispatcher.ex:74-90`), and `Actions.request` adds `private` itself (`AA/strategies/magic_link/actions.ex:42-47`). On the LV path the context is fixed in `assign_form/1`.
- **XSS:** `{@identity}` and `value={@token}` are HEEx-escaped. The identity comes from a signed claim that passed the request-time regex. The email href is escaped.
- **CSRF / session:**
  - The trigger-action POST carries `_csrf_token`.
  - `store_in_session` renews the session (`AA/plug/helpers.ex:17-28`).
  - The remember-me cookie is `http_only`, `secure`, and `SameSite=Lax` (`AA/strategies/remember_me/plug/helpers.ex:87-95`).
  - Sign-out clears the cookies, which is tested.
- **Secure cookie at compile time:** `Application.compile_env` in the endpoint, with `prod.exs` read at release build. A runtime mismatch raises at boot. The Dockerfile copies `_build/prod/rel`.
- **Resend:** `Swoosh.Adapters.Resend` requires only `:api_key` (`swoosh/adapters/resend.ex:102`). The Req client is set in `prod.exs`. `MAILER_FROM` uses `fetch_env!`.
- **Removed config:** the dropped `config :mam_code, ash_authentication: [return_error_on_invalid_magic_link_token?: true]` was dead config. It was under the wrong app, and the flag only affects read-style sign-in (`sign_in_preparation.ex:100-102`), while ours is the create action with `SignInChange`.
- **Sign-in page DoS:**
  - `validate` runs no action and doesn't touch the limiter.
  - `request` is rate-limited.
  - `MagicLinkToken.status` hits the DB only after signature verification succeeds.
- **ETS cardinality:** email keys are created only after the IP and global checks pass, so they're bounded by about 300/min × 10 min. IP keys are bounded by the attacker's address space and expire with a 1-minute `clean_period`.

### Pre-existing (one line each)

- The Dockerfile `HEALTHCHECK` uses `curl`, which isn't installed in the image, so the healthcheck always fails.
- `force_ssl rewrite_on: [:x_forwarded_proto]` trusts the header from any peer (see S2).
- The LV MOUNT debug log prints the LV `Session` unfiltered. It's debug-only.
- The library `GET /auth/user/magic_link` accept page is still reachable. It's harmless because its POST has no CSRF token (L2, deferred).
