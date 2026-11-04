## Requirements Coverage

**Summary: 31 MET, 1 PARTIAL, 0 UNMET, 0 UNCLEAR** (26 plan tasks + 6 Goal statements)

Verification run by this reviewer (read-only):
- `mix compile --warnings-as-errors` is clean, and `mix format --check-formatted` passes.
- `mix test` on the feature files (client_ip, request_magic_link, live/*, controllers/*): 39 passed.
- `mix phx.routes`: no `/register`, `/reset`, `/password-reset`, `/confirm_new_user` routes remain.
- `Config.Reader.read!("config/runtime.exs", env: :prod)` with the env vars set gives the Resend adapter, `{"Mam", MAILER_FROM}` and hops 0.
- Dependency source checked:
  - The AshAuthentication dispatcher puts `ash_authentication_request.remote_ip` / `x_forwarded_for` into the context (deps/ash_authentication/lib/ash_authentication/plug/dispatcher.ex:74-89). No "no client IP" warning appeared during the no-JS POST tests, so the Plug path resolves the IP.
  - LiveViewTest passes the conn as `connect_info`, so `put_peer_data` really reaches `get_connect_info(:peer_data)` (phoenix_live_view.ex:1361-1380). The per-IP test isolation is real.
  - The remember_me default lifetime is `{30, :days}`, which matches the "For 30 days on this device" copy.

### Goal statements

| Requirement | Status | Evidence | Notes |
|---|---|---|---|
| G1. Branded `/sign-in`: enter email, get a one-time link valid 10 min | MET | router.ex:63-67; sign_in_live.ex:74-161; send_magic_link_email.ex:27,58,82; user.ex:27-33 (no `token_lifetime`, so the 10-min default applies) | Copy says 10 min in the page, the email HTML and the text. |
| G2. Link opens a branded "Sign in" page; clicking signs in or registers | MET | magic_link_live.ex:56-141; magic_link_live_test.exs:20-38 (existing user, real POST), :40-48 (unseeded email via the LV click, so registers), :50-58 | The heading is "Welcome to Mam" and the button is "Sign in". This fits the intent. |
| G3. No password anywhere | MET | router.ex:53-68 (only auth_routes, sign_out, the 2 LVs); user.ex:13-37 (only magic_link + remember_me); `apply_on_password_change?` removed (user.ex:15); auth_controller.ex has no password clauses | `grep password lib/` only hits pre-existing generic Mishka/core components. |
| G4. Link requests are rate-limited | MET | request_magic_link.ex:24-60; config.exs (ip 10/min, global 300/min, email 3/10min); application.ex (RateLimit before Endpoint); request_magic_link_test.exs:43-110 | It's in the action, so both the LV and the no-JS POST are covered. |
| G5. Every response is neutral (no enumeration) | MET | request_magic_link.ex:33-41 (denied → `:ok`); auth_controller.ex:9,23 (request success and failure → same flash); sign_in_live_test.exs:36-50 (identical `#sign-in-sent` HTML, known vs unknown), :52-67 (throttled); auth_controller_test.exs:9-26 | Timing side channel accepted (plan Risks). A malformed email shows an input error on the LV, which is format-only and not enumeration. |
| G6. Production sends through Resend | MET | runtime.exs:136-142 (`Swoosh.Adapters.Resend`, `fetch_env!` for RESEND_API_KEY and MAILER_FROM); prod.exs `Swoosh.ApiClient.Req` (pre-existing) | Verified via Config.Reader. |

### Plan tasks

| Requirement | Status | Evidence | Notes |
|---|---|---|---|
| 1.1 Hammer dep, RateLimit module, supervised before Endpoint | MET | mix.exs:96; mix.lock:46 (7.5.1); rate_limit.ex:9; application.ex:23 | |
| 1.2 ClientIP resolver (hops, IPv4-mapped, /64, nil) | MET | client_ip.ex:19-70 | Deviation: `from_connect_info/2` instead of `from_socket/1` (see Deviations). |
| 1.3 ClientIP tests | MET | client_ip_test.exs:6-63 (peer only :7, spoofed leftmost XFF hops=1 :22, /64 :42, mapped :51, nil :15) | Tests pass `hops` explicitly. The `Application.get_env` default path isn't exercised, which is trivial. |
| 1.4 connect_info on websocket + longpoll | MET | endpoint.ex:15-17 | |
| 1.5 Tokens out of logs | MET | config.exs `filter_parameters ["password","token","secret"]`; endpoint.ex:51,63-66 | |
| 1.6 Session cookie secure in prod | MET | endpoint.ex:11-12 (`same_site: "Lax"`, `secure: compile_env`); prod.exs `:secure_session_cookie, true` | `encryption_salt` deferred (scratchpad). |
| 1.7 Remove misplaced `return_error_on_invalid_magic_link_token?` | MET | config.exs diff (key removed) | |
| 2.1 Custom `run` module (normalize, IP from LV/Plug context, IP→global→email, deny → `:ok`, opts over config) | MET | request_magic_link.ex:24-71 | The denied log has no PII (bucket name only). A missing IP gives a warning and skips the bucket. |
| 2.2 user.ex: run module, email validations, `log_out_everywhere` cleanup | MET | user.ex:87-98, :15 | Stricter regex than planned (excludes `<>"`), in line with security M2. |
| 2.3 Sender rewrite (deliver/1, log w/o token, always `:ok`, escape/drop email, branded HTML + text, copy, subject) | MET | send_magic_link_email.ex:20-103 | Echoed email is dropped, not escaped; the href is escaped (:65). The error log only has the status or exception module (:47-49). |
| 2.4 Domain tests | MET | request_magic_link_test.exs (9 tests) | Covers every planned case. "Body escaped" became "does not echo the address" (:125-133), which matches the 2.3 choice. Unique keys replace the ETS clear. |
| 3.1 Router: delete library routes, add live_session with `:live_no_user`, remember-me plug | MET | router.ex:16-17, :59-67 | `sign_out_route` kept, as planned. The library `GET /auth/user/magic_link :accept` still exists (L2 deferred in scratchpad). |
| 3.2 `Layouts.auth` (paper shell, no toggle/dark, flash_group in layouts.ex) | MET | layouts.ex:75-115; both LVs start with `<Layouts.auth flash={@flash}>` (sign_in_live.ex:76, magic_link_live.ex:59) | Recorded deviation from the CLAUDE.md `Layouts.app` rule (scratchpad decision). Hand-styled inputs instead of `<.input>`, also recorded. |
| 3.3 SignInLive (IP only when connected, single form fn with hard-coded bypass, validate/submit, sent state, DOM ids) | MET | sign_in_live.ex:17-71, ids :78,93,110,116,139,148 | Uses `from_connect_info` (see 1.2). Matches `{:error, %Phoenix.HTML.Form{}}` explicitly (Iron Law #4 spirit). |
| 3.4 MagicLinkToken.status via Jwt.verify + act check | MET | magic_link_token.ex:18-33 | Returns `{:valid, identity}`. Also checks that the `sub` path is `"user"`. Revocation detection proven by magic_link_live_test.exs:60-65. |
| 3.5 MagicLinkLive (checking/valid form POST with hidden token + remember_me default checked; invalid state + link; ids; optional M4) | MET | magic_link_live.ex:15-141 | M4 is implemented (`#magic-link-identity`). DB check only when connected (:26-37). |
| 3.6 AuthController clauses, return_to, store_in_session | MET | auth_controller.ex:9-57 | Adds a catch-all failure clause and validates `return_to` (L6). |
| 3.7 Home CTAs → `/sign-in`; test updated | MET | home.html.heex:43,64; page_controller_test.exs:9-10 | Ids kept. |
| 3.8 SignInLive tests | MET | sign_in_live_test.exs (6 tests) | The rate-limited case checks presence, not HTML equality. That's acceptable because the sent markup is static. |
| 3.9 MagicLinkLive tests (real POST with CSRF, reuse, garbage, new email) | MET | magic_link_live_test.exs:20-79 | Also tests remember-me opt-out. |
| 3.10 Controller tests (no-JS neutral, log leak, sign-out) | MET | auth_controller_test.exs:8-38; magic_link_logging_test.exs:15-25 | The log test is in its own async:false file. It covers the HTTP GET (disconnected render) only. The connected LV mount relies on `filter_parameters`. |
| 4.1 runtime.exs prod (PHX_HOST fetch!, Resend, mailer_from, hops) | MET | runtime.exs:73-74, :136-148 | A negative `TRUSTED_PROXY_HOPS` would cause a FunctionClauseError in `ClientIP.resolve` (client_ip.ex:22-24); only a misconfiguration risk. |
| 4.2 Deploy checklist | MET | README.md "Production configuration"; scratchpad "Deploy checklist" | Covers the Resend domain, click tracking off, all 4 env vars and the smoke test. |
| 5.1 Compile/format/precommit | MET | Reviewer re-ran compile (no warnings) + format check (ok) + 39 feature tests (pass) | Full `mix precommit`/credo not re-run by the reviewer. |
| 5.2 Manual dev flow for existing **and** new email, plus the reused-link message | PARTIAL | Implementer note only (can't be verified statically) | By the implementer's own account the manual run covered the new email only. The existing-user path is covered by the automated test magic_link_live_test.exs:20-38. The reused link was checked manually. |
| 5.3 Old routes 404 | MET | `mix phx.routes` shows none of `/register`, `/reset`, `/password-reset/:t`, `/confirm_new_user/:t` | |

### Deviations

1. **`ClientIP.from_connect_info/2` instead of `from_socket/1`** (client_ip.ex:42-48, sign_in_live.ex:18-24). The LV calls `get_connect_info` itself and passes the raw `peer_data`/`x_headers`. This keeps the domain module free of Phoenix and makes it purely testable. It satisfies the intent, because the IP is still only read when `connected?`, and it's tested at client_ip_test.exs:57-63.
2. **`MagicLinkToken.status/1` returns `{:valid, identity | nil} | :invalid`, not `:valid | :invalid`** (magic_link_token.ex:18). This enables optional M4 (masked identity). It's still a hint only, and the POST is authoritative. It satisfies the intent. It also adds a `sub`-path check, which hardens against tokens for other resources.
3. **The sender drops the echoed email instead of escaping it** (send_magic_link_email.ex:64-103). The plan explicitly allowed "or drop it". The href is escaped. This is stronger than escaping, and the test was adapted (request_magic_link_test.exs:125-133).
4. **Stricter email regex** (`[^\s@<>"]`) than in the plan. Security-positive. It rejects `<a href=x>@evil.com` (test :116).
5. **Rate-limit tests use unique keys instead of `:ets.delete_all_objects`.** This is needed for async safety and meets the intent (isolated tests).
6. **The log-leak test moved to `magic_link_logging_test.exs` (async: false).** It's needed because it lowers the global Logger level. It meets the intent.
7. **`Layouts.auth` instead of `Layouts.app`, and hand-styled inputs instead of `<.input>`.** These deviate from the CLAUDE.md rules but are recorded in scratchpad Decisions with a rationale. `flash_group` stays in layouts.ex as required.
8. **`<meta name="referrer" content="no-referrer">` is rendered in the body (inside the LV layout), not in `<head>`** (layouts.ex:92). It's an unplanned L7 extra. Browsers generally honor a dynamically inserted referrer meta, but this hasn't been verified here. Low impact: the pages load no third-party resources apart from the CSS-imported Google Font.

### Scope creep (all small, mostly security-positive; none problematic)

- `safe_return_to/1` open-redirect guard (L6), also applied to `sign_out` (auth_controller.ex:52-57).
- Catch-all `failure/3` clause, "Something went wrong" (auth_controller.ex:31-35).
- Referrer meta (L7), the `animate-fade-up` theme token (app.css), and the `#auth-home-link` logo link.
- Extra DOM ids: `#sign-in-reset`, `#sign-in-email-error`, `#magic-link-request-new`, `#magic-link-identity`. Also a "Not you? Use a different email" link and "Requested more than one? Use the most recent email" copy.
- `MagicLinkToken.mask_email/1`.
- Extra tests: case/whitespace bucket sharing, IP-deny doesn't spend the email budget, global ceiling, remember-me opt-out, malformed email in the LV.
- ConnCase helpers: `put_unique_peer/1`, `unique_email/1`, `magic_link_token/1`, `sign_in/3`.

### Deferred / known gaps (recorded in scratchpad, not plan violations)

- Library `GET /auth/user/magic_link` (`:accept`) still routed (L2). The token would be in the query string. Plug.Telemetry logs the path without the query, and params are filtered.
- `GET /sign-out` still renders the unbranded library `SignOutLive`.
- No `cache-control: no-store` on `/magic_link`, and no session `encryption_salt`.
- Per-node ETS limits; timing side channel between throttled and sent requests.
