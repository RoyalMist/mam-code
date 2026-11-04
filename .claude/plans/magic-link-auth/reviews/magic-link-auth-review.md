# Review: magic-link-auth

**Verdict: PASS WITH WARNINGS**

- No blockers.
- 9 warnings and about 12 suggestions, after removing duplicates.
- Requirements: 1 PARTIAL, 0 UNMET.

Reviewed 2026-11-04. The branch is `feat/magic-link-auth`, uncommitted, compared with `main`.

Five general-purpose agents acted as the specialist roles: elixir, iron-laws, security plus deploy, testing, and requirements. Raw output is in `reviews/{elixir,iron-laws,security,testing,requirements}.md`. The `phx:*` agent types weren't installed, so the orchestrator did the consolidation itself instead of `context-supervisor`.

## Requirements Coverage

**31 MET, 1 PARTIAL, 0 UNMET, 0 UNCLEAR** (26 plan tasks and 6 Goal statements). The full table is in `requirements.md`.

- **PARTIAL 5.2:** the manual dev flow was run only for a brand-new email. The existing-user path is covered by `magic_link_live_test.exs:20-38` but wasn't run by hand.
- **Deviations:** all of them still meet the intent of the requirement.
  - `ClientIP.from_connect_info/2` is used instead of `from_socket/1`.
  - `MagicLinkToken.status/1` returns `{:valid, identity}`.
  - The email drops the address instead of escaping it.
  - The email regex is stricter than planned.
  - The tests use unique keys instead of clearing ETS.
- **Prior security findings:**
  - H1, H2, H3, M1, M2, M3, L1, L3, L4, L5, L6 and L8 are ADDRESSED. The security reviewer checked each one against the `deps/` source.
  - M4 is PARTIAL, see W5.
  - M5, L2 and L7 are PARTIAL only for the items the scratchpad defers.

## Warnings

| # | Where | Finding | Flagged by |
|---|---|---|---|
| W1 | `sign_in_live.ex:108` | The `<.form>` has no `action`/`method`. If someone submits before the socket connects, or has JS disabled, the browser does a native GET to `/sign-in?user[email]=…`. The email then lands in the URL, history and access logs, and no link is sent. The no-JS endpoint exists, but the UI never targets it, so the comment at `auth_controller.ex:7` overstates things. **Fix:** `action={~p"/auth/user/magic_link/request"} method="post"`. | elixir |
| W2 | `request_magic_link.ex`, `client_ip.ex`, `config.exs` | **The global limit can be drained.** About 30 IPv4 addresses or IPv6 /64s (×10/min) can exhaust the 300/min global bucket. Every user then gets "check your inbox" and no email, and the only signal is a log warning on *every* denied request, which also floods the logs. **Options:** exempt existing users from the global limit or raise it; bucket IPv6 by /56; log or emit telemetry once per window rather than per request. This is a design trade-off, so a decision is needed. | security W1, elixir W3 |
| W3 | `config/runtime.exs:145-148`, `client_ip.ex:22-24` | `TRUSTED_PROXY_HOPS` defaults to 0, but prod sits behind a TLS proxy. If the variable is left unset, everyone shares one 10/min IP bucket. A negative value raises `FunctionClauseError` on every sign-in, at request time instead of at boot. **Fix:** validate the value as ≥ 0 at boot, and consider making it required in prod. | security W2, elixir, requirements |
| W4 | `magic_link_live.ex:46`, `sign_in_live.ex` handlers | Crafted event payloads crash the LiveView. One example is `"user"` sent as a string, which breaks `get_in`. The crash report then dumps the socket state, including `assigns.token` and the URL. **Fix:** make the handlers total (pattern-match, with a fallback clause), and keep the token out of assigns, or scrub it in error reporting. | security W4, elixir |
| W5 | `magic_link_token.ex` `mask_email/1` | `m•••@gmail.com` matches every `m*@gmail.com`, so it barely defends against the forwarded-link attack (M4). **Fix:** show more of the address, e.g. `ma•••a@gmail.com` (first two characters plus the last one) or a length hint. "Keep me signed in" being pre-checked for 30 days was also noted. | security W3 |
| W6 | `sign_in_live.ex:138-144` | `:for` gives every error the same `id="sign-in-email-error"`, so there are duplicate ids when both validations fail. The input also lacks `maxlength="254"`. **Fix:** put the id on a single wrapper. | iron-laws W1, elixir W2 |
| W7 | tests | Rate-limit deny paths all return `:ok`, so regressions there pass silently. **Untested:** IP resolution on the Plug path, including XFF with hops > 0; the nil-IP skip; the sender's `{:error, _}` path and the guarantee that it doesn't log the token. | testing W1, W2, W7 |
| W8 | tests | Remember-me is only tested for the cookie being set, not that the cookie signs the user in. Sign-out is only tested for the cookie's `max_age`, not that the next request is anonymous. | testing W3, W4 |
| W9 | tests | `MagicLinkToken` and `mask_email/1` have no unit tests, and nothing asserts that the full email is hidden. The `safe_return_to` checks for `//host` and `/\host` are also untested. | testing W5, W6 |

## Suggestions (grouped)

- **Rate-limit gaps:**
  - `+tag` variants bypass the per-email bucket and allow mail-bombing one inbox. Strip `+tag` for the bucket key only. (elixir, security)
  - An XFF entry with `ip:port` or `[v6]:port` parses to `nil`, which skips the IP bucket. Strip ports, or fall back to a stricter shared bucket. (elixir, security S1)
- **Logging and observability:**
  - `failure/3` drops `reason`, so DB or secret problems look like "expired link" with no log. Log the error module only. (iron-laws S2)
  - Extend the log-leak test to cover the connected mount, the `sign_in` event and the POST. The reviewer's probe found no leak today. (testing S4, security S4, requirements)
  - Proxy and CDN access logs will contain `/magic_link/<token>`. Document this. (security S5)
- **Hardening:**
  - The referrer `<meta>` is rendered in `<body>`. A `referrer-policy` response header on `/magic_link` is more reliable, and `cache-control: no-store` could be added there too. (elixir, requirements, security)
  - Move `client_ip` under the `private` part of the action context. (security S3)
- **UX and copy:**
  - "Welcome back!" is shown to brand-new users.
  - An expired link briefly shows the sign-in form before the socket connects.
  - Add an id to the "Use a different email" link. (elixir, iron-laws S1)
- **Code:**
  - Reuse `CoreComponents.translate_error/1` instead of `error_message/1`.
  - The private `html_body/1` and `text_body/1` in the sender shadow the Swoosh imports; rename them. (elixir)
- **Tests:**
  - Use one IP generator. Today 10.x is shared between `put_unique_peer` and the domain test, and `192.168.x.y` in `magic_link_token/1` has only 16 bits.
  - Test the `validate` event.
  - Assert exact equality between the neutral responses. (testing)

## Pre-existing (not in this diff's scope)

- The `:authenticated_routes` live_session is empty, and nothing sets `return_to`, so `safe_return_to` always resolves to `/`.
- `alert.ex:172` defines a second `flash_group`, and `home.html.heex:1` calls `Layouts.flash_group` directly.
- `Layouts.app` is still the stock generator shell. The `Layouts.auth` deviation was judged justified (iron-laws S3).
- The Dockerfile HEALTHCHECK uses `curl`, which isn't installed in the image, so the healthcheck always fails. (security)

## Verified OK

- **Iron Laws:** all pass. No DB work in the disconnected mount. `{:error, %Phoenix.HTML.Form{}}` is matched explicitly. The policy bypass is built server-side in one function. There is no `raw/1`. The Hammer process has a runtime reason. Comments state durable facts.
- **Tests:** 39 pass. They were stable across 31 repeated runs with ETS state carried over (testing).
- **Probe:** the token didn't leak through the connected mount, the `sign_in` event or the POST.
- **Removed config:** the `return_error_on_invalid_magic_link_token?` key was confirmed dead config.
