# Testing review: magic-link-hardening (Phase 3)

Reviewer: testing-reviewer (read-only). Scope: the 11 test/support files listed in the brief, checked against plan P3-T1..T10 and against the code paths added by the hardening work. Prior review: `.claude/plans/magic-link-auth/reviews/testing.md`. Items still present from that review are marked **PERSISTENT**.

**Verdict: no blockers.** Every P3 task has a test, and most of them would fail if their feature broke (see the mutation table below). The prior W1-W7 are all fixed. The new findings are a vacuous `validate` test, a log-leak path (sign_in failure) that runs in the suite but is never asserted, a low-rate window-boundary flake, and a handful of new branches with no coverage.

Runtime evidence:
- `mix test`: 70 passed, 0.7 s.
- `mix test --repeat-until-failure 25`: 26/26 green in one VM, so ETS buckets, log gates and counters carry over between runs without colliding.
- 3 random seeds: green. Each run **leaks two un-captured warnings** to the console: `Magic link sign_in failed: ... (caused by Ash.Error.Forbidden)` and `Magic link request denied: global rate limit reached` (see W2, S3).

---

## BLOCKER

None.

---

## WARNING

### W1. The `validate` test is vacuous now that a catch-all `handle_event` exists (S5 PERSISTENT, partly)
- **Where:** `test/mam_code_web/live/sign_in_live_test.exs:88-94`; code `lib/mam_code_web/live/sign_in_live.ex:35-38,55`.
- **Problem:** the test only asserts `refute has_element?(lv, "#sign-in-email-error")`. If someone deletes the `"validate"` clause, or breaks its `%{"user" => %{}}` match, the new catch-all at `:55` swallows the event, no error renders, and the test still passes. A regression to `errors: true` would be caught, but removing the handler would not.
- **Fix:** prove the handler ran, then prove that submit shows the error:
  ```elixir
  lv |> form("#sign-in-form", user: %{email: "not-an"}) |> render_change()
  assert has_element?(lv, "#sign-in-email[value='not-an']")   # server re-rendered the validated form
  refute has_element?(lv, "#sign-in-email-error")
  lv |> form("#sign-in-form", user: %{email: "not-an"}) |> render_submit()
  assert has_element?(lv, "#sign-in-email-error")
  ```

### W2. The `sign_in` failure log (the `caused_by` branch) runs in the suite but nothing asserts it, and it is the failure path most likely to carry the token
- **Where:** `test/mam_code_web/live/magic_link_live_test.exs:103` (second POST of a used token); code `lib/mam_code_web/controllers/auth_controller.ex:32-33,64-65`.
- **Problem:** `error_modules/1` has three clauses. Only the bare-struct clause is pinned, by `auth_controller_test.exs:139-153`, which calls the catch-all `failure/3` directly. The `caused_by` clause, and the `{:magic_link, :sign_in}` and `{:magic_link, :request}` call sites, are never asserted. If someone changes only the sign_in clause to `Logger.warning("... #{inspect(reason)}")` (an `AuthenticationFailed` built from the sign-in action can carry the input/query), no test fails. Today the line is emitted un-captured: it shows up in every test run's console output.
- **Fix:** in `magic_link_live_test.exs:103`, wrap the second POST in `capture_log/1`. Then `assert log =~ "AuthenticationFailed (caused by Ash.Error.Forbidden)"` and `refute log =~ token`. Add the `"unknown reason"` clause to the existing direct-call test with a non-struct reason, e.g. `AuthController.failure(conn, {:x, :y}, {:error, "tok-SECRET"})`, and `refute log =~ "tok-SECRET"`. The `:request` failure logs at `:info`, below the test level, so it belongs in the `async: false` `magic_link_logging_test.exs`: POST `/auth/user/magic_link/request` with an invalid email and assert `log =~ "Magic link request failed: Ash.Error.Invalid"`.

### W3. Fixed-window boundary flake in the 1-minute IP-bucket tests
- **Where:** `test/mam_code/accounts/request_magic_link_test.exs:97,107`; `test/mam_code_web/controllers/auth_controller_test.exs:47,53,63`; limits `config/config.exs:101-104` (`ip: {10, 1 min}`), and `config/test.exs:33` only overrides `global`.
- **Problem:** Hammer's fix-window key is `{key, div(now, scale)}` (`deps/hammer/lib/hammer/ets/fix_window.ex:101-102`), so windows are aligned to the epoch. If the 11 requests in one test cross a minute boundary, the counter resets and 11 emails go out (`count_emails() == 10` fails), or the "victim" in `:107` gets an email. Measured durations are 15-22 ms each, about 80 ms across the five tests. That gives roughly a 0.1-0.2% chance per suite run locally, and more on a loaded CI box. Rare, and baffling when it happens. The 10-minute email-bucket tests are about 10x less exposed.
- **Fix:** in `config/test.exs`, give the per-key buckets long windows, since unique IPs and emails already isolate the tests:
  ```elixir
  config :mam_code, :magic_link_rate_limits,
    ip: {10, :timer.hours(24)},
    email: {3, :timer.hours(24)},
    global: {100_000, :timer.minutes(1)}
  ```
  Exposure drops to about 1e-6 per run. The `no_client_ip` log gate uses the IP window (`request_magic_link.ex:62`), so it becomes once per day. Only `request_magic_link_test.exs:162` asserts on that gate, and it already passes its own unique window.

---

## SUGGESTION

### S1. ASCII-only validation message is never shown in the UI test
- **Where:** `sign_in_live_test.exs:107-116` covers only `"must be a valid email address"`. `request_magic_link_test.exs:192` proves the Cyrillic domain is rejected (good: only the ASCII rule rejects it), but not with which message.
- **Fix:** add `submit(lv, "mia@gmаil.com")` (Cyrillic а), then `assert has_element?(lv, "#sign-in-email-error p", "plain (ASCII) characters")` and `refute_received {:email, _}`.

### S2. `safe_status/1` rescue/catch and the `handle_async {:exit, _}` branch are uncovered
- **Where:** `lib/mam_code_web/live/magic_link_live.ex:50-52,70-80`.
- **Why:** this is the token-in-crash-report guard (P1-T4). Mutating the rescue to `Logger.error(Exception.message(e))` or `inspect(e)`, or removing it, passes the suite. The current seam makes it hard to force a raise.
- **Fix:** move the wrapper into `MamCodeWeb.MagicLinkToken` as `safe_status(token, check \\ &status/1)`. Unit-test it with `fn _ -> raise "tok-SECRET" end` and `fn _ -> throw :x end`: assert `:invalid`, `log =~ "token check failed: RuntimeError"`, `refute log =~ "tok-SECRET"`. Logger.error is above the test level, so this can stay async.

### S3. `log_once` dedupe and `deny_level/1` are untested; the global deny warning leaks to the console
- **Where:** `request_magic_link.ex:53-55,104-112`; tests `request_magic_link_test.exs:126-159` produce the un-captured "global rate limit reached" warning.
- **Fix:** add one test that does two global denies in a unique window (the same trick as `:165`):
  ```elixir
  window = :timer.minutes(1) + System.unique_integer([:positive])
  log = capture_log(fn -> for _ <- 1..2, do: run_with(unique_email("new"), ip, global: {0, window}) end)
  assert length(String.split(log, "global rate limit reached")) == 2   # exactly one line
  ```
  Also wrap `:126-159` in `capture_log` (or `@tag :capture_log`) so the console stays clean. The test asserts the `:warning` level for `:global`. The `:info` level for `:ip`/`:email` can only be asserted in an `async: false` module with a lowered Logger level, so optional.

### S4. ClientIP invalid-hops test asserts nothing about its warning or gate
- **Where:** `test/mam_code/client_ip_test.exs:62-69`; code `lib/mam_code/client_ip.ex:46-56`.
- **Why:** the `capture_log` result is discarded. The gate is a global, fixed 1-hour key (`{:client_ip_log, :invalid_hops}`), so asserting the warning would pass on the first run in a VM and fail on `--repeat-until-failure`. That is probably why the test stays silent. Keep the return-value assertions. If the warning matters, make the gate window injectable (e.g. `resolve/4` opts, or read it from app env), so a test can pass a unique window as `request_magic_link_test.exs:165` does. Also add `nil` hops and a float such as `1.0` to the fallback cases.

### S5. IPv6 /56 test uses its own 16-bit, non-monotonic prefix generator
- **Where:** `auth_controller_test.exs:64`, `rem(System.unique_integer([:positive]), 65_536)`.
- **Why:** this bypasses the P3-T1 single generator. Within one VM (`--repeat-until-failure`) a repeated prefix inside one IP window would make the 11th request in a later run land in an already-full bucket. Unlikely, but it is the exact failure mode P3-T1 removed.
- **Fix:** add `MamCode.Unique.unique_ipv6_prefix/0` from the same monotonic counter, e.g. `{0x2001, 0xDB8, rem(div(n, 256), 65_536), rem(n, 256) <<< 8}` so each value is its own /56, and use it here.

### S6. Neutral-response checks on the Plug path still use substring match (S7 PERSISTENT, partly)
- **Where:** `auth_controller_test.exs:34,43`; the 11th (throttled) response in `:47-51` is not inspected at all.
- **Fix:** capture the valid-request flash and `redirected_to`, then assert the invalid and the IP-throttled responses are `==` to them. The LiveView equality test (`sign_in_live_test.exs:43-69`) covers the email-throttled case but not the IP-throttled one. One more `live` with a peer whose IP bucket is filled would complete it.

### S7. MagicLinkLive tests that skip `render_async` leave the token-check task racing sandbox teardown
- **Where:** `magic_link_live_test.exs:75-83` (and `:20` only after the check).
- **Why:** the `start_async` task does a DB read. If the test process exits first, the task hits `DBConnection.OwnershipError`, which `safe_status` rescues and logs at `:error`. Not seen in 4 runs, but under load it adds a stray error line to the console, and a stray line inside another test's `capture_log` window could confuse an assertion.
- **Fix:** call `render_async(lv)` right after `live/2` in every MagicLinkLive test.

### S8. Smaller gaps
- `MagicLinkToken.status/1`: no case for a correctly signed token with the wrong `sub` path or the wrong `act` other than the session JWT. A token signed for another resource and an expired token would pin the `URI.parse(sub).path == "user"` branch (`magic_link_token.ex:24`). For an expired token, sign with a short `token_lifetime` or assert via `Jwt.token_for_user/3` with explicit claims.
- Sender: the `error_summary(_reason) -> :unknown` clause (`send_magic_link_email.ex:49`) isn't run. Add `{:error, "tok-SECRET plain string"}` to the table at `send_magic_link_email_test.exs:16-19`.
- Telemetry is asserted only for `bucket: :global`. One `:ip` or `:email` deny case would pin the metadata for the buckets that fire most in prod.
- **PERSISTENT (S6):** `page_controller_test.exs` still covers only the signed-out landing page and is not `async: true`.
- **PERSISTENT (S8 nit):** `client_ip_test.exs:88-93` (`from_connect_info/2`) relies on the app-env default `trusted_proxy_hops == 0`. Say so in the test name, or assert `Application.get_env(:mam_code, :trusted_proxy_hops, 0) == 0` first.

---

## Plan coverage / mutation check

| Task | Test(s) | Would catch the regression? |
|---|---|---|
| P3-T1 single IP generator | `test/support/unique.ex` | Yes. 22-bit monotonic space with no wrap in practice. `100.64/10` is used only by `unique_ip*` (XFF spoof values come from it too, but are never bucketed with hops=0). Exception: S5. |
| P3-T2 Plug-path IP limit + spoofed XFF | `auth_controller_test.exs:47,53` | Yes. A broken Plug `client_ip` clause gives nil, then 11 emails, and the test fails. Leftmost-XFF trust also gives 11. Boundary flake W3. |
| P3-T3 missing IP | `request_magic_link_test.exs:162,176` | Yes. Removing the warning fails `:173`; a shared nil bucket fails `:181`. Unique-window gate trick is sound (distinct `div(now, scale)` per scale). |
| P3-T4 global/existing, +tag, IPv6 /56, telemetry | `request_magic_link_test.exs:84,126-159`, `auth_controller_test.exs:63` | Yes. /64 grouping gives 11 emails; /48 gives 0 for the second /56. Telemetry handler filters by `self()`, so it is safe in async. |
| P3-T5 sender failure | `send_magic_link_email_test.exs` | Yes. Leaked reason, re-raise and `{:error, _}` return are each caught. `async: false` plus `on_exit` restore is correct. `:unknown` clause: S8. |
| P3-T6 remember-me outcome, sign-out anonymous | `auth_controller_test.exs:83-109`, `magic_link_live_test.exs:75` | Yes. A missing plug raises on `.email` of nil; a missed cookie expiry or session clear fails `:108`. |
| P3-T7 `MagicLinkToken` + exact identity | `magic_link_token_test.exs`, `magic_link_live_test.exs:30` | Yes. Missing cases: wrong sub, expired (S8). |
| P3-T8 `return_to` | `auth_controller_test.exs:112-137` | Yes, for both callers, and the session key is cleared. |
| P3-T9 log-leak guard | `magic_link_logging_test.exs` | Yes. Non-vacuous: asserts `"MagicLinkLive"`, `"HANDLE EVENT"`, `"POST /auth/user/magic_link"` are present before refuting the token. Sign-in failure log: W2. |
| P3-T10 remaining gaps | various | Mostly. The `validate` test is vacuous (W1); the catch-all is pinned by a direct call; form action/method, ClientIP cases and `tap` removal are done. |

## Async / flakiness summary
- Global ETS buckets: isolated by unique IP/email; survives 26 consecutive in-VM runs. Window boundary risk: W3.
- Log gates: the only asserted gate uses a unique window (good). The ClientIP 1-hour gate is unasserted (S4).
- Global telemetry handler: filtered to the test pid and detached in `on_exit` (good).
- `Application.put_env` (Mailer) and `Logger.configure(:debug)`: both in `async: false` modules, restored in `on_exit`. ExUnit runs sync modules after all async ones, so this is safe.
- CLAUDE.md rules: no `Process.sleep`, no `Process.alive?`, element ids used throughout, LazyHTML for the dead render, no raw-HTML matching except the deliberate `#sign-in-sent` equality. No processes are started, so `start_supervised` doesn't apply.
