# Testing review: magic-link-auth

Reviewer: testing-reviewer (read-only). Scope: the 7 test files plus the `test/support/conn_case.ex` helpers, checked against plan tasks 1.3, 2.4, 3.8, 3.9 and 3.10 and against the branches in the code under test.

**Verdict: no blockers.** The suite is well structured and passes (39 tests, 0.3 s). It follows the CLAUDE.md conventions: no `Process.sleep`, `has_element?`/`element` with DOM ids, and LazyHTML instead of raw-HTML matching. Every planned case is present. Most gaps are security properties the code implements but no test pins down. A regression there would pass silently, because every deny path deliberately returns `:ok`.

Runtime probes (throwaway file, removed afterwards):
- The connected `live/2` mount, the `sign_in` event and the sign-in POST do **not** currently log the token at `:debug`.
- No "no client IP" warning appears on the Plug path, so `remote_ip` resolution works today. It just isn't asserted.

---

## BLOCKER

None.

---

## WARNING

### W1. Plug-path rate limiting and X-Forwarded-For handling are untested end to end
- **Where:** `test/mam_code_web/controllers/auth_controller_test.exs:8-27`; code at `lib/mam_code/accounts/user/actions/request_magic_link.ex:67-69`
- **Why it matters:** the no-JS `POST /auth/user/magic_link/request` path resolves the IP from `source_context.ash_authentication_request` (`remote_ip` is a *string*, `x_forwarded_for` is a list). If the dispatcher's context shape changes in an ash_authentication upgrade, `client_ip/1` falls through to `nil`. The IP bucket is then skipped with only a warning, and every current test still passes. Security H1 says spoofed XFF must not mint fresh buckets. That is unit-tested in `ClientIP`, but never through the request action.
- **Suggested change:** add a controller test that sends 11 POSTs from one `put_unique_peer` conn with different `unique_email`s and refutes an 11th email. Add a variant where each POST carries a different `x-forwarded-for` header. With hops=0 the 11th must still be dropped, which proves spoofed XFF is ignored. Optionally wrap one request in `capture_log` and `refute log =~ "no client IP"`.

### W2. The nil-IP path in `RequestMagicLink` is untested
- **Where:** `request_magic_link.ex:44-47` (`check(:ip, nil, _)`). No test omits `client_ip`.
- **Why it matters:** this branch runs on every disconnected-mount edge case and whenever the IP can't be parsed (`ClientIP.resolve` → `nil`). A regression that sends `nil` into `RateLimit.hit({:magic_link, :ip, nil}, ...)` would put every IP-less request in one shared 10/min bucket, a cheap global DoS of sign-in. Nothing would catch it.
- **Suggested change:** in `request_magic_link_test.exs`, run the action with a context that has no `:client_ip`. Assert `:ok`, an email received, and (`capture_log`) the "no client IP" warning. Then send 11 such requests with distinct emails and assert all 11 are delivered, so no shared nil bucket exists.

### W3. The remember-me plug is never shown to sign anyone in
- **Where:** `magic_link_live_test.exs:37` only asserts that `conn.resp_cookies["remember_me"]` exists. `auth_controller_test.exs:37` only asserts `max_age: 0` on sign-out.
- **Why it matters:** plan 3.1 added `plug :sign_in_with_remember_me` to `:browser`, and the scratchpad's stated reason for keeping remember-me is "users would need a new email every browser session". Both current assertions check cookie attributes (implementation), not the outcome. If the plug is mis-ordered after `:load_from_session`, removed, or the cookie name or signing changes, the suite stays green.
- **Suggested change:** sign in with `%{"remember_me" => "true"}`. Then build a fresh `build_conn()` that carries **only** the `remember_me` cookie (`put_req_cookie(conn, "remember_me", value)`, no session cookie), `get(~p"/")`, and assert `conn.assigns.current_user`. Add the negative case too: the same flow with `"false"` leaves `current_user` nil.

### W4. Sign-out is asserted on cookie attributes, not on "the user is actually signed out"
- **Where:** `auth_controller_test.exs:33-37`
- **Why it matters:** with the remember-me plug, a sign-out that clears the session but fails to expire the cookie silently signs the user back in on the next request. `%{max_age: 0}` is a proxy for that. The real outcome is "the next request is anonymous".
- **Suggested change:** after `delete(conn, ~p"/sign-out")`, `recycle(conn) |> get(~p"/")` and `refute conn.assigns.current_user`. Keep or drop the `max_age` assertion.

### W5. `MagicLinkToken` has no unit tests; `mask_email/1` edge cases and the masking itself are unverified
- **Where:** no `test/mam_code_web/magic_link_token_test.exs`. `magic_link_live_test.exs:29` only asserts that `#magic-link-identity` exists.
- **Why it matters:** security M4 is about showing `m•••@domain` *instead of* the address. A regression that renders the full email would pass, because the test never checks the element's content. `mask_email/1` is pure and has untested branches: no `@`, empty local part (`"@x.io"`), empty domain (`"a@"`), multi-`@` (`parts: 2` keeps the rest in the domain), a multibyte first grapheme (`String.first` is grapheme-safe; worth pinning), and non-binary/`nil` (reached when the claims have no `identity`). The `status/1` branches are also uncovered: a non-binary token, a wrong `act` (e.g. a session JWT pasted into `/magic_link/:token`), and a `sub` with the wrong path.
- **Suggested change:** add an `async: true` `MamCodeWeb.MagicLinkTokenTest` with table-style cases for `mask_email/1` and `status/1`: a valid token from `magic_link_token/1`, `"garbage"`, `nil`, and the `user_token` JWT from a signed-in session, which must be `:invalid`. In the LiveView test, assert `render(element(lv, "#magic-link-identity")) =~ "•••@example.com"` and `refute ... =~ email`.

### W6. `return_to` open-redirect validation is untested
- **Where:** `auth_controller.ex:52-57` (`safe_return_to/1`), used by `success/4` and `sign_out/2`. No test sets `:return_to`.
- **Why it matters:** this is a security control (L6) with three branches: a valid path, `//host`, and `/\host`. Removing it would not fail any test.
- **Suggested change:** in `auth_controller_test.exs`, `init_test_session(conn, return_to: "//evil.example")` and run the sign-in POST, which `sign_in/3` can do if it accepts a pre-seeded conn. Assert `redirected_to == "/"`. Add cases for `"/\\evil.example"`, `"https://evil.example"`, and a legit `"/library"` that is honoured. One case through `sign_out` is enough to cover the second caller.

### W7. The sender's `{:error, _}` delivery path, and its "never log the token" property, are untested
- **Where:** `send_magic_link_email.ex:41-49`.
- **Why it matters:** the moduledoc promises that failures are logged without the token and swallowed. That is both the neutral-response property and a log-leak guard. The `error_summary/1` clauses (`{status, body}`, exception, other) never run. `Swoosh.Adapters.Test` always succeeds, so this needs a deliberate seam.
- **Suggested change:** in an `async: false` module, swap the Mailer adapter for a tiny failing adapter. `Application.put_env` is restored in `on_exit`, and it's async: false because the env is global. Call `SendMagicLinkEmail.send("a@b.co", "tok-SECRET", [])`, then assert `:ok`, `log =~ "delivery failed"` and `refute log =~ "tok-SECRET"`, for both `{:error, {503, "body with tok-SECRET"}}` and `{:error, %RuntimeError{message: "tok-SECRET"}}`. A failing adapter module needs its own file (CLAUDE.md: one module per file), e.g. `test/support/failing_mail_adapter.ex`.

---

## SUGGESTION

### S1. The IP generators share address space and wrap
- **Where:** `conn_case.ex:44-45` (`10.x.y.z`, 24 bits), `request_magic_link_test.exs:10-11` (`10.x.y.z`, 24 bits), `:85` (`172.16.x.y`, 16 bits), `conn_case.ex:56-63` (`192.168.x.y`, 16 bits).
- **Assessment:** not flaky in practice. Every caller draws from the same VM-wide `System.unique_integer`, so two callers never get the same `n`, and the 10.x space collides only when two `n`s are congruent mod 2^24. The 16-bit generators collide when `n`s differ by a multiple of 65,536. Without `:monotonic`, values are spaced per scheduler, so a long suite with many `unique_integer` callers (Ash, Ecto and Phoenix all use it) can climb that far. Even then, a collision needs more than 10 hits per minute on the shared bucket. When it does happen, the failure is confusing: `magic_link_token/1` raises "no magic link email was sent".
- **Suggested change:** move IP generation into one ConnCase/DataCase helper, e.g. `MamCode.TestIP.unique/0`, built on `System.unique_integer([:positive, :monotonic])`. Give each caller its own prefix (e.g. `10.` for conn peers, `100.64.` for domain tests), or build a unique IPv6 /64 (`2001:db8:<n>::1`), which has a 64-bit space and never wraps. Have `magic_link_token/1` use the same helper instead of its private 192.168 formula.

### S2. The global-ceiling test increments the shared global bucket
- **Where:** `request_magic_link_test.exs:93-110`.
- **Assessment:** safe. The test passes `global: {0, ...}` per call, so the shared `{:magic_link, :global, :all}` counter goes up by one, against `test.exs`'s 100k/min ceiling. Every other request-sending test also bumps that counter, roughly 60 per run, so you'd need about 1,600 suite runs per minute in one VM to hit it. Worth a one-line comment in `config/test.exs` saying the 100k value exists because the global bucket is shared, so nobody lowers it to "realistic" values later. The test calls `RequestMagicLink.run/3` directly with a hand-built `%Implementation.Context{}`, which couples it to Ash internals. Acceptable, because limits are deliberately opts-overridable, but note it if Ash changes the context struct.

### S3. `Logger.configure` in the async: false logging module
- **Where:** `magic_link_logging_test.exs:9-13`.
- **Assessment:** fine. ExUnit runs sync modules only after all async modules finish, so the global level change never overlaps async tests, and `on_exit` restores it. The scratchpad explains why `Logger.put_process_level` can't be used. Keep the module async: false.

### S4. Extend the token-in-logs guard beyond the disconnected GET
- **Where:** `magic_link_logging_test.exs:15-25` covers only the dead render.
- **Why:** the token also travels through the connected `live/2` mount (params and join `url`), the `sign_in` `phx-submit` (the hidden `user[token]` is serialized into the event params, which LiveView logs at `:debug`), and the `POST /auth/user/magic_link` body, which is not excluded by `log_level/1` and depends only on `filter_parameters`. A probe of all three passes today (no leak). A guard would keep it that way if someone removes `"token"` from `filter_parameters` or changes LiveView's logging.
- **Suggested change:** in the same test, or a second one, wrap `live/2` + `render_submit` + `follow_trigger_action` in `capture_log([level: :debug], ...)` and `refute log =~ token`.

### S5. The `validate` event is never exercised
- **Where:** `sign_in_live.ex:35-38`; there is no `render_change` in `sign_in_live_test.exs`.
- **Suggested change:** `lv |> form("#sign-in-form", user: %{email: "not-an"}) |> render_change()`. Assert `refute has_element?(lv, "#sign-in-email-error")` (errors are suppressed while typing, `errors: false`) and `has_element?(lv, "#sign-in-email[value='not-an']")` (the value is preserved). Also send zero emails.

### S6. The signed-in landing page branch is untested
- **Where:** `page_controller_test.exs` only covers the signed-out state. `home.html.heex:19-29,64-68` switches to `#open-app-link` and changes the `#hero-cta` href and label for `@current_user`.
- **Suggested change:** add a test with `conn = sign_in(build_conn() |> put_unique_peer(), unique_email())` and `get(~p"/")`, then assert that `#open-app-link` exists, `#sign-in-link` is absent, and `#hero-cta[href='/']`. Also make the module `async: true`; it touches no global state.

### S7. Make the "neutral response" assertions compare exactly
- **Where:** `auth_controller_test.exs:15,24` both use `=~ "Check your inbox"`, and `sign_in_live_test.exs:52-67` (rate-limited) only checks `has_element?`.
- **Why:** the property is *identical* output. A substring match passes even if one branch appends "(rate limited)" or a different flash key.
- **Suggested change:** capture the valid-request flash and assert the invalid and rate-limited flashes are `==` to it, with the same `redirected_to`. In the LiveView rate-limited test, reuse the `render(element(lv, "#sign-in-sent"))` equality approach from the unknown-email test.

### S8. Small coverage gaps and nits
- `ClientIPTest` (`client_ip_test.exs`):
  - Add an IPv6 address coming *from* XFF with hops≥1. It should be normalized to /64.
  - Add an XFF entry with surrounding whitespace and empty segments (`"1.1.1.1, , 2.2.2.2"`); the reject-empty path is untested.
  - Add hops>0 with a `nil` peer and too few entries → `nil`.
  - `from_connect_info/2` implicitly depends on the app-env hops (0). Pass hops explicitly via `resolve/3` in the other tests, as they already do, and say so in the test name.
- `AuthController.failure/3` catch-all (`auth_controller.ex:31-35`) is untested. It's low value, but a POST to `/auth/user/magic_link` with no `user` params should land on it or on the `:sign_in` clause. Pin which one, so the user sees a sensible flash.
- `MagicLinkLive` with a signed-in user should redirect (via `:live_no_user`), mirroring `sign_in_live_test.exs:79-83`. It's a one-liner.
- `sign_in_live_test.exs:40` uses `tap(&submit(&1, email))` inside a pipeline. A separate `submit(lv, email)` line reads more plainly.
- `magic_link_live_test.exs:33-34` asserts `conn.method == "POST"` and `request_path`. That is reasonable here, since the "real POST" is the security property, so keep it.
- `request_magic_link_test.exs:30,39`: `assert_received` + `refute_received {:email, _}` is the right pattern for "exactly one email". `Swoosh.TestAssertions` (`assert_email_sent`/`assert_no_email_sent`), which the plan mentions, would read more idiomatically, but the raw form is fine.

---

## Plan coverage check

| Plan item | Status |
|---|---|
| 1.3: peer only, hops=1 spoofed leftmost XFF, IPv6 /64, IPv4-mapped, nil | Covered |
| 2.4: existing user, new email, 4th email dropped, IP limit across emails, invalid format, body escaped | Covered. "Body escaped" is tested as "address not echoed" plus a link regex, which matches the implementation choice. Extras: case/whitespace bucket, IP deny doesn't spend the email budget, global ceiling. |
| 3.8: renders form, submit → sent + email, unknown identical, rate-limited identical + no email, signed-in redirect, unique peer | Covered. Rate-limited "identical" is weaker (S7). |
| 3.9: token from email → form + `_csrf_token` → submit + trigger → session + `/`; reuse → flash + `/sign-in`; garbage → invalid; brand-new email → user | Covered, plus remember-me off |
| 3.10: no-JS request neutral; token not in logs; sign-out clears session | Covered. The log test covers the dead render only (S4). Sign-out is asserted via cookie attributes (W4). |
| Not in the plan but code branches without tests | Plug-path IP/XFF (W1), nil IP (W2), remember-me cookie sign-in (W3), `MagicLinkToken` (W5), `return_to` (W6), mailer error (W7), `validate` event (S5), signed-in home (S6) |

## Flakiness summary

- Global Hammer ETS: handled correctly with unique keys rather than table clears. Residual wrap-around risk is low (S1).
- The shared 10.x space between `put_unique_peer` and the domain test: no practical collision, because both draw from the same VM-wide unique integer (S1).
- `magic_link_token/1` 192.168.x.y: 16-bit space, the weakest of the generators. Low risk, confusing failure (S1).
- Global-limit test: bumps the shared global counter by 1 against 100k/min. Safe (S2).
- `Logger.configure` in the async: false module: safe under ExUnit's async-then-sync scheduling (S3).
- Repeat runs: see the stability note at the end of this file.

## Stability evidence

- `mix test <reviewed files> --repeat-until-failure 30` gave 31 consecutive green runs (39 tests each) **in one VM**. Hammer ETS state, the global bucket and the `unique_integer` counters all carried over between runs, and no collision or limit was hit. This is good evidence that the unique-key strategy holds.
- Full `mix test`: 39 passed, 0.3 s.
