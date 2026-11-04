# Plan: Magic-link sign-in hardening (review follow-up)

Input: `.claude/plans/magic-link-auth/reviews/magic-link-auth-review.md` (verdict PASS WITH WARNINGS). Raw findings are in the same folder: `security.md`, `elixir.md`, `testing.md`, `iron-laws.md` and `requirements.md`.
Branch: `feat/magic-link-auth`, continuing on the same uncommitted branch.
Depth: standard. The work is auth and security. Planning from a review, so no new research (the findings are the research).

Every review finding maps to a task below or to the **Not in scope** list at the bottom. Finding ids: `W#` is from the consolidated review, `sec-`, `ex-`, `test-` and `il-` are from the raw files.

## Goal

Close the review warnings without changing the product:
- Sign-in can't be knocked offline cheaply.
- No configuration mistake fails open or silently.
- Tokens never reach any log.
- The tests prove the outcomes, not just cookie attributes.

## Decisions to confirm before /phx:work

Each decision has a recommendation, and the tasks are written for that recommendation. Change it here and the tasks follow.

- **D1 (W2) Global-limit DoS.** Recommendation:
  - Apply the global bucket **only to addresses with no account** (registrations). It exists to cap registration spam, ETS growth and Resend quota. Existing users still pass through the IP and email buckets.
  - Group IPv6 by **/56** for rate-limit keys.
  - Strip `+tag` from the **email bucket key only**.
  - Log a deny at most once per window per bucket.
  - Emit `[:mam_code, :magic_link, :rate_limited]` telemetry.

  Cost: one extra `get_by_email` read per allowed request. Only an attacker can see the side effect: under a drained global bucket, existing users still get mail and new users don't. The response stays identical.
- **D2 (W3) `TRUSTED_PROXY_HOPS`.** Recommendation: required in prod (`fetch_env!`), parsed with `Integer.parse`, and must be `>= 0`, with a descriptive boot error. `ClientIP.resolve/3` gets a guard so a bad value can never crash at request time.
- **D3 (W5) Identity shown on the landing page.** Recommendation:
  - Show the **full email**. The link holder can already sign in, so showing it leaks nothing new (security analysis M4), and it is the only version that defeats the forwarded-link swap.
  - Restrict the request email to **ASCII**, to block homoglyph domains. Internationalized addresses are rare here, and `idna` is only a transitive dependency.
  - Keep "Keep me signed in" checked by default. The full email is the real mitigation.
- **D4 (sec-S1, ex-S1) Unparseable trusted XFF entry.** Recommendation: strip `:port` and `[...]` before parsing. If an entry still doesn't parse, keep failing open (skip the IP bucket), but with a rate-limited warning. The global and email buckets still apply.

---

## Phase 1: Sign-in page and landing page fixes

- [x] **[P1-T1][liveview] The no-JS / pre-connect submit posts to the neutral endpoint (W1, ex-W1).** In `sign_in_live.ex`, give the `<.form>` `action={~p"/auth/user/magic_link/request"} method="post"`. `phx-submit` still wins once connected, and `<.form action>` emits `_csrf_token`. Fix the comment at `auth_controller.ex:7` if it no longer matches. — DONE: `<.form action method="post">`; controller comment updated.
- [x] **[P1-T2][liveview] One error wrapper, `maxlength`, and `translate_error` (W6, il-W1, ex-W2, ex-S3).** — DONE: one `#sign-in-email-error` div, `maxlength="254"`, `CoreComponents.translate_error/1`.
  - Render the errors inside a single `<div id="sign-in-email-error">`.
  - Add `maxlength="254"` to the input.
  - Replace the private `error_message/1` with `MamCodeWeb.CoreComponents.translate_error/1`, fully qualified, because html_helpers imports Mishka rather than CoreComponents.
- [x] **[P1-T3][liveview] Event handlers accept any payload (W4, sec-W4, ex-S7).** — DONE: `%{"user" => %{} = params}` matches plus catch-alls in both LiveViews; remember_me coerced to "true"/"false".
  - `SignInLive`: `"validate"`/`"request"` match `%{"user" => %{} = params}`, plus a catch-all `handle_event(_, _, socket) -> {:noreply, socket}`.
  - `MagicLinkLive`: `"sign_in"` matches `%{"user" => %{} = params}`, and the catch-all ignores everything else.
- [x] **[P1-T4][liveview] Token check off the LiveView process (W4, sec-W4).** In `MagicLinkLive`, run `MagicLinkToken.status/1` with `start_async(:token_status, ...)` when connected, and handle `{:ok, ...}` and `{:exit, _}` in `handle_async`. An exit becomes `:invalid`, and nothing is logged with the token. Keep `:checking` until the result arrives. Document the residual risk in the scratchpad: the token stays in assigns, so a crash for some other reason could still dump it. — DONE: `start_async` plus `safe_status/1`, which rescues/catches inside the task, so no crash report can carry the token.
- [x] **[P1-T5][liveview] Show the full identity (W5, sec-W3, D3).** — DONE: full email in `<strong id="magic-link-identity">`, `mask_email/1` removed. ASCII-only email validation added on the action (D3).
  - Show the full email from the token claim. Escaping is automatic in HEEx.
  - Drop `MagicLinkToken.mask_email/1`, or keep it if D3 changes.
  - Copy: "You're signing in as **mia@gmail.com**. Not you? Use a different email".
- [x] **[P1-T6][liveview] No "Welcome" while the token is being checked (ex-S6).** While `:checking`, render the form with neutral copy ("Sign in to Mam") so no-JS still works. Show "Welcome to Mam" only once the status is `:valid`. — DONE: "Sign in to Mam" + "Confirm to finish signing in." until `:valid`.
- [x] **[P1-T7][liveview] An id on the "Use a different email" link (il-S1):** `#magic-link-use-different-email`. — DONE.
- [x] **[P1-T8][phoenix] AuthController copy and logging (ex-S7, il-S2).** — DONE: "You're signed in."; failures log module names only. Request failures log at :info (mostly malformed input), sign_in and catch-all at :warning.
  - The success flash becomes "You're signed in." (new users get it too).
  - `failure/3` logs `Logger.warning("Magic link #{phase} failed: #{inspect(error_module)}")`, using the reason's struct module (and its `caused_by` module, if any), never the token or the params.
- [x] **[P1-T9][phoenix] Response headers on `/magic_link/*` (ex-S5, sec L7 partial).** — DONE: `put_magic_link_headers` function plug in `:browser` after `put_secure_browser_headers`; meta tag removed.
  - Add a small router plug on the unauthenticated scope, or a `:magic_link` pipeline, that sets `referrer-policy: no-referrer` and `cache-control: no-store` for `conn.path_info` beginning with `"magic_link"`.
  - Remove the `<meta name="referrer">` from `Layouts.auth`.
- [x] **[P1-T10][elixir] Rename the sender's private `html_body/1` and `text_body/1` to `render_html/1` and `render_text/1` (ex-S4).** — DONE.

## Phase 2: Rate-limit and client-IP hardening

- [x] **[P2-T1][elixir] `ClientIP` robustness (D2, D4, sec-W2, ex-S1).** — DONE: invalid hops → 0 with an hourly-gated warning; ports/brackets stripped; IPv6 /56.
  - Add a guard `resolve(peer, xff, hops) when not (is_integer(hops) and hops >= 0)` that treats the value as 0 and logs once. The real guarantee is the boot check in P2-T5.
  - Before parsing, strip a trailing `:port` from IPv4 entries and `[addr]:port` / `[addr]` brackets from IPv6.
  - Group IPv6 by **/56** (D1). Update the moduledoc and `client_ip_test.exs`.
- [x] **[P2-T2][ash] The email bucket key ignores `+tag` (D1, ex-S2, sec-W1).** In `RequestMagicLink`, `bucket_email/1`: lowercase and trim, then drop `+...` from the local part. The identity sent to `Request.run` is untouched. — DONE: `bucket_email/1`.
- [ ] **[P2-T3][ash] The global bucket applies only to new addresses (D1, W2, sec-W1).** Order: IP → existing-user lookup (`get_by_email` through `Ash.read_one` with the AshAuthentication bypass context) → global (only when the user is `nil`) → email. Keep `{limit, window}` configurable. Raise `global` to match the expected Resend quota in `config.exs`, with a comment naming the quota. **Confirm the number with the user.** — CODE DONE (lookup via `get_by_email`; a failed lookup counts as new). **Global number not changed: awaiting user confirmation of the Resend quota.**
- [x] **[P2-T4][ash] Quiet, observable denies (W2, ex-W3, sec-S1).** — DONE: telemetry on every deny; `log_once/4` gate via `{:magic_link_log, key}`, which also covers the "no client IP" warning.
  - Emit `:telemetry.execute([:mam_code, :magic_link, :rate_limited], %{count: 1}, %{bucket: bucket})` on every deny.
  - Log at most once per window per bucket, using a `MamCode.RateLimit.hit({:magic_link_log, bucket}, window, 1)` gate. The same gate covers the "no client IP" warning.
- [x] **[P2-T5][config] Validate `TRUSTED_PROXY_HOPS` at boot (D2, W3, sec-W2).** In the `runtime.exs` prod block, read it with `System.fetch_env!`, parse it with `Integer.parse`, and raise a descriptive message unless it is an integer `>= 0`. — DONE: `get_env` + `Integer.parse(String.trim(v))` in a `with`; descriptive raise. Checked with `Config.Reader.read!`.
- [x] **[P2-T6][ash] Namespace the IP in the action context (sec-S3).** `SignInLive` puts it under `private: %{mam_client_ip: ip}`, and `RequestMagicLink` reads it from there. Note in the moduledoc that only `SignInLive` sets it. — DONE.

## Phase 3: Tests that prove outcomes

- [x] **[P3-T1][test] One IP generator (test-S1, test-S2).** — DONE: `test/support/unique.ex` (`MamCode.Unique`, imported by ConnCase); `unique_email/1` moved there.
  - Add `ConnCase.unique_ip/0`, an IPv4 string from a monotonic counter split over three octets in a dedicated `100.64.0.0/10` range, and `unique_ip_tuple/0`.
  - Use them in `put_unique_peer/1`, `magic_link_token/1` and `request_magic_link_test.exs`. The domain test needs the helper in a shared support module, e.g. `test/support/unique.ex`.
- [x] **[P3-T2][test] Plug-path rate limiting end to end (W7, test-W1).** In `auth_controller_test.exs`: — DONE.
  - 11 no-JS POSTs from one peer with distinct emails → exactly 10 emails.
  - The same test with a different spoofed `x-forwarded-for` on each request (hops=0) → still 10.
- [x] **[P3-T3][test] The missing-IP path (W7, test-W2).** Run the action without an IP and `capture_log` it → `:ok`, an email is sent, and the warning is logged. 11 such requests with distinct emails → 11 emails, which proves there is no shared nil bucket. — DONE: the warning test passes a unique `:ip` window so it gets its own log gate (Hammer keys include the window index).
- [x] **[P3-T4][test] D1 behaviors.** — DONE: global and +tag in the domain test; the IPv6 /56 case runs through the plug path in auth_controller_test.
  - With the global limit forced to 0 through opts, an existing user still gets an email and a new address doesn't.
  - `a+1@x` and `a+2@x` share an email bucket.
  - IPv6 addresses in one /56 share an IP bucket.
  - The telemetry event fires on a deny (`:telemetry.attach` in the test).
- [x] **[P3-T5][test] The sender's failure path (W7, test-W7).** — DONE: `MamCode.FailingMailAdapter`; also asserts the recipient is absent from the log.
  - Add `test/support/failing_mail_adapter.ex`.
  - Add an `async: false` test that swaps the Mailer adapter with `Application.put_env` and restores it `on_exit`.
  - For both `{:error, {503, "...tok-SECRET..."}}` and `{:error, %RuntimeError{message: "tok-SECRET"}}`: the result is `:ok`, the log says "delivery failed", and the token is not in the log.
- [x] **[P3-T6][test] Remember-me signs a user in, and sign-out leaves the next request anonymous (W8, test-W3, test-W4).** — DONE. `remember_me=false` was already covered in magic_link_live_test.
  - Make a fresh conn carrying only the `remember_me` cookie → `GET /` has `current_user`. With `remember_me=false`, no cookie is set.
  - After sign-out, `recycle |> get("/")` has no `current_user`.
- [x] **[P3-T7][test] `MagicLinkToken` unit tests (W9, test-W5).** `status/1` cases: a valid token, garbage, `nil`, a session `user_token` JWT (→ `:invalid`), and a used token. The LiveView test asserts the exact identity text from P1-T5. — DONE: `test/mam_code_web/magic_link_token_test.exs`.
- [x] **[P3-T8][test] `return_to` validation (W9, test-W6).** — DONE with `init_test_session` + a direct POST; no helper change needed.
  - `//evil.example`, `/\evil.example` and `https://evil.example` each redirect to `/`.
  - `/library` is honored.
  - Cover both `success/4` and `sign_out/2`. `sign_in/3` may need to accept a pre-seeded session.
- [x] **[P3-T9][test] Extend the log-leak guard (test-S4, sec-S4).** In `magic_link_logging_test.exs`, cover the connected `live/2` mount, the `"sign_in"` event and the `POST /auth/user/magic_link` at `:debug`. Assert the token is absent each time. Add a crash case: a malformed `"sign_in"` payload must now be ignored (P1-T3), not crash. — DONE.
- [x] **[P3-T10][test] The remaining gaps (test-S5..S8).** — DONE: also response-header, malformed-event and disconnected-render tests.
  - The `validate` event shows no error until submit.
  - A signed-in user on `/magic_link/:token` is redirected.
  - The neutral `#sign-in-sent` HTML is exactly equal for the sent, unknown and throttled outcomes.
  - The `failure/3` catch-all is pinned.
  - New `ClientIP` cases: IPv6 from XFF, empty segments, a `nil` peer with too few entries, ports and brackets.
  - The P1-T1 form `action`/`method` is asserted.
  - Replace `tap(&submit(...))` with plain lines.

## Phase 4: Docs, deploy, verification

- [x] **[P4-T1][docs] Add to the README deploy checklist (sec-S2, sec-S5, D2):** — DONE.
  - `TRUSTED_PROXY_HOPS` is now required.
  - The app port must only be reachable through the proxy, otherwise XFF is spoofable.
  - Turn off or trim path logging at the edge (proxy, CDN), because `/magic_link/<token>` URLs are live credentials for 10 minutes.
  - Point any error tracker's URL scrubbing at `/magic_link/`.
- [ ] **[P4-T2][deploy] Fix the Dockerfile HEALTHCHECK (pre-existing; sec).** `curl` isn't in the runtime image. Either add `curl` to the runner stage's `apt-get install`, or use a check that needs no extra package. **Optional; confirm.** — SKIPPED: awaiting confirmation.
- [x] **[P4-T3][verify] Run `mix compile --warnings-as-errors && mix format --check-formatted` per phase, then `mix credo --strict` and `mix precommit` at the end.** — DONE: credo shows only pre-existing findings in untouched files; `mix precommit` 70/70.
- [x] **[P4-T4][verify] Manual dev flow (requirements PARTIAL 5.2).** Run it in the browser with an **existing** user and with a new email. Check: — DONE in the browser: an existing user sees the full email → "You're signed in."; a native form.submit() lands on /sign-in with the neutral flash; a new email sees the full identity; headers no-referrer/no-store; meta tag gone. Remember-me after a closed session is covered by the P3-T6 test (HttpOnly cookie, not scriptable).
  - The full identity is shown.
  - With JS disabled (or before connect), a submit lands on `/sign-in` with the neutral flash.
  - Remember-me survives closing the session cookie.

## Iron Law check

- **LV #1:** the token check moves to `start_async`, connected only. Still no DB work in the disconnected mount.
- **LV #4:** form errors stay matched as `{:error, %Phoenix.HTML.Form{}}`.
- **Sec #9:** the catch-all handlers authorize nothing new. They only drop malformed events.
- **Sec #10:** no `raw/1`. The full email is rendered through HEEx escaping.
- **OTP #11:** the only new process is the short-lived `start_async` task for the token check. It keeps the DB read off the render path, and a failure there can't take down the LiveView holding the token. The log gate reuses the Hammer table.
- **Ash:** the existing-user lookup goes through the `get_by_email` read action with the AshAuthentication bypass context. No direct Repo calls.

## Risks

- **D1** adds one DB read before the global check. **Correction (review cycle 1, sec W1):** while the global bucket is drained, an unknown address returns at once but an existing one mints a token and calls Resend (+100-500 ms), so timing *does* reveal account existence. Draining it takes ~30 IPs at 300 new addresses/min. Open: send asynchronously for constant-time responses, or accept and document it (user decision).
- **P1-T4** narrows token leakage but doesn't remove it: the token must stay in assigns to render the form. Error-tracker scrubbing (P4-T1) is the backstop.
- **Requiring `TRUSTED_PROXY_HOPS`** breaks any deploy that doesn't set it. That is intended, and the README must say so.
- **ASCII-only emails (D3)** reject internationalized addresses.

## Not in scope (confirm or promote to a task)

- **Pre-existing:**
  - The empty `:authenticated_routes` live_session.
  - Nothing sets `return_to`.
  - The duplicate `flash_group` in `alert.ex:172`, and `home.html.heex:1` calling `Layouts.flash_group`.
  - `Layouts.app` is still the stock generator shell.
- **Still deferred from the first plan:**
  - Session cookie `encryption_salt` (M5).
  - Shadowing the unused `GET /auth/user/magic_link` (L2).
  - A branded `/sign-out` GET page.
- **Accepted:**
  - The fixed-window burst (L8).
  - Per-node ETS limits.
  - test-S3: no code change needed.
- **Added after review cycle 1 (still out of scope):**
  - test-S6: no test for the signed-in home page, and `PageControllerTest` isn't async.
  - The LiveView MOUNT debug log prints the session unfiltered. Debug level only; prod runs at `:info`.
  - il-S3: `Layouts.auth` vs `Layouts.app` is revisited when `Layouts.app` is redesigned (see the magic-link-auth scratchpad).
