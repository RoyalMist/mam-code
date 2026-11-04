# Elixir review: magic-link-hardening

Reviewer: elixir-reviewer (read-only). Scope: the files changed by the hardening plan. D1-D4 and the scratchpad's residual risks are treated as decided, not re-opened.

**Verdict: no BLOCKERs, 1 WARNING, 7 SUGGESTIONs, 2 PERSISTENT.** The hardening is correct and idiomatic. I checked these claims against the deps source or by running them:

- **`Logger.log(level, message_fun)` with a dynamic level and a fun in a variable.** Works and stays lazy. Checked with `mix run -e`: `Logger.log(lvl, f)` printed the message, and a raising fun at `:debug` (below the level) was never called.
- **`Ash.Query.for_read(..., context: ...)`.** The `:context` option is supported (`deps/ash/lib/ash/query/query.ex:844,912`). `get_by :email` makes a `get?` read with a `:ci_string` `email` argument, so `Ash.read_one/1` is the right call.
- **`start_async` semantics** (`deps/phoenix_live_view/lib/phoenix_live_view/async.ex:259-297`). The task is started with `Task.start_link`. `do_async` catches, reports `{:exit, _}` to the LV, unlinks in `after`, then re-raises. So a crashing task does not take the LV down, but the task's own crash report (exception plus stacktrace) is still logged. That is why `safe_status/1` must rescue inside the task, and it does. See S1 for the moduledoc wording.
- **`ClientIP.resolve/3` clause order.** `0` matches first, then `is_integer and > 0`, then the catch-all. Negative numbers, floats (`0.0` doesn't pattern-match `0`), strings and `nil` all reach the guarded fallback, which recurses with `0`. Correct.
- **`strip_port/1` and `normalize/1`.** Probed with `mix run -e`:
  - `1.2.3.4:80`, `1.2.3.4:` and `[1.2.3.4]:80` become `1.2.3.4`.
  - `[2001:db8::1]:443` and `[2001:db8::1]` become `2001:db8::/56`.
  - `2001:db8:aa:bbcc::1` becomes `2001:db8:aa:bb00::/56`. The `d &&& 0xFF00` mask is correct for /56.
  - `[::ffff:1.2.3.4]:80` becomes `1.2.3.4`.
  - `unknown`, `[::1]x` and `01.2.3.4` become `nil`.
  - A bare IPv6 address is never cut down, because it always has two or more colons.
- **`:telemetry.execute/3`.** `:telemetry` is only a transitive dependency, but `mix compile --warnings-as-errors` (forced recompile of the action, Elixir 1.20.5) prints no warning.
- **The `TRUSTED_PROXY_HOPS` `with` block** (`runtime.exs:148-160`). `nil`, `""`, `"-1"`, `"1x"` and `" 2 "` (trimmed, then accepted) are all handled. The comment states a durable fact.
- **The function plug `put_magic_link_headers/2`.** It is local and private in the router, which Plug.Builder allows. It matches only `path_info` `["magic_link" | _]`.
- **The test log gate on a unique window.** It is sound. Hammer's fixed-window key is `{key, div(now, scale)}`, and any two scales that differ by at least 1 ms give different indices at the current `now`.
- **The comments** state durable facts: why the bypass exists, why only module names are logged, why both paths do the lookup. They don't read like change history.

---

## WARNING

### W1. A transient failure in the token check shows "This link has expired" and removes the sign-in button
`lib/mam_code_web/live/magic_link_live.ex:46-52, 70-80`

- **Problem:** `safe_status/1` turns every raise, throw and exit (a DB checkout timeout, `DBConnection.ConnectionError`, a Repo restart) into `:invalid`. `handle_async({:exit, _})` does the same. The `:invalid` branch replaces the form with "This link has expired or was already used" and a "Send a new link" button.
- **Why it matters:** the moduledoc says this check is only a hint and "the sign-in POST stays the authoritative check". But on an infrastructure blip it fails closed, with false copy. The user can't try the POST, which might succeed a second later. They have to request a new link, which spends their `email` bucket (3 per 10 min). Under DB pressure, every landing-page view becomes a dead end. The plan said "an exit becomes `:invalid`", but `safe_status` widened that to every exception. Treating "the check couldn't run" the same as "the token is invalid" is the issue.
- **Fix:** add a third outcome, for example `:unknown`, returned from the `rescue`/`catch` branches and from the `{:exit, _}` clause. Render it like `:checking` (the neutral "Sign in to Mam" form, no identity), so the POST decides. Keep the module-only `Logger.error`. One more `handle_async` clause and a test with a raising stub would cover it. If expiry copy on errors is a deliberate choice, record it in the scratchpad instead.

---

## SUGGESTION

### S1. The moduledoc gives `start_async` credit for something `safe_status` does
`lib/mam_code_web/live/magic_link_live.ex:9-12`

"Runs in `start_async/3` ... so a failure there can't crash this process (and dump the token held in its assigns into a crash report)" is only half the story. `start_async` keeps the LV alive. But without the rescue in `safe_status`, the *task's* crash report would still log the exception, and Ash and JWT errors can carry the token. Suggested wording: "...runs in `start_async/3`, and `safe_status/1` rescues inside the task, so neither process logs a crash report that could carry the token."

### S2. Check the `email` bucket before the `global` bucket
`lib/mam_code/accounts/user/actions/request_magic_link.ex:43-45`

Today the order is IP, then lookup plus global, then email. A request for a new address that the email bucket will deny anyway has already spent a token from the shared registration budget and done a DB read. Putting `check(:email, ...)` before `check_global/2` means:

- Email-throttled repeats skip both the global token and the lookup.
- The lookup-timing argument still holds, because an email deny comes before the lookup for both existing and new users.

The cost: when the global bucket is drained, a new user's attempts spend their own email budget. They are blocked anyway. Update moduledoc points 2 and 3 if you swap them.

### S3. An unparseable trusted XFF entry logs the "no client IP" message
`lib/mam_code/client_ip.ex:39-40` → `request_magic_link.ex:61-69`

D4 asked for a rate-limited warning when the trusted entry doesn't parse. What happens now: `normalize/1` returns `nil`, and `check_ip(nil, _)` logs "has no client IP". That is the same line a missing `connect_info` or a non-Plug caller produces. An operator can't tell "the proxy sends something odd" (fix `TRUSTED_PROXY_HOPS` or the proxy) from "no IP was ever passed" (a code path problem). **Fix:** have `resolve/3` log its own gated warning when the entry at `-hops` is present but unparseable (log the hop count, not the value), or change the message to "no client IP (missing or unparseable)".

### S4. `existing_user?/1` runs even when no `:global` limit is configured
`request_magic_link.ex:74-76`

`check_global/2` always does the DB read before `check/3` finds out whether `:global` exists in `limits`. That's cheap, but it is a wasted query in any environment that drops the bucket. **Fix:** `if Keyword.has_key?(limits, :global) and not existing_user?(email)`, or fetch the limit first.

### S5. `bucket_email/1` only collapses `+tag`
`request_magic_link.ex:116-122`

Gmail also ignores dots in the local part (`a.b.c@gmail.com` is the same inbox as `abc@gmail.com`), and `googlemail.com` is an alias. One Gmail inbox therefore still has many email buckets. The IP limit (10/min) still applies, so this is not urgent. If mailbombing a single inbox is in the threat model (D1), strip dots for `gmail.com`/`googlemail.com` in the bucket key only.

### S6. Declare `:telemetry` directly
`mix.exs:96-98`

`:telemetry.execute/3` is now called from app code (`request_magic_link.ex:49`), and the test calls `:telemetry.attach/4`. It compiles cleanly as a transitive dependency today. Listing `{:telemetry, "~> 1.0"}` documents the dependency and guards against a future Phoenix dropping it.

### S7. Small points
- **`client_ip.ex:46-56`:** the resolver now depends on the Hammer ETS table just to gate a log line. It runs only at request time, and `RateLimit` starts before the Endpoint (`application.ex:23-24`), so it's fine. But calling `ClientIP.resolve/3` with a bad `hops` before the supervisor is up (an `iex` session or a script) raises an ETS `badarg`. The trade-off is acceptable, and a note in the moduledoc is optional.
- **`auth_controller.ex:26-29`:** malformed request POSTs fail validation before the rate limiter runs, so they are neither throttled nor log-gated. Each adds an `:info` line, next to Phoenix's own request log. That doubles the log volume but doesn't amplify it. Only gate it if bot traffic turns out to be heavy.
- **`config/runtime.exs:148`:** `bin/migrate` (`rel/overlays/bin/migrate`, `eval MamCode.Release.migrate`) also evaluates runtime.exs, so release migrations and other one-off `eval`s now also need `TRUSTED_PROXY_HOPS`. The README row says "Required". Optionally add "including for `bin/migrate`" to the deploy checklist.

---

## PERSISTENT (from the previous review)

- **`request_magic_link.ex:127`** (prior ex-S7): "AshAuthentication's dispatcher *replaces* the context with request data". `set_context` provides it, it doesn't replace it. Suggested wording: "provides request data under `:ash_authentication_request`".
- **`client_ip.ex:63`** (prior ex-S1, third bullet): `peer_data[:address]`. `Map.get/2` would match the rest of the module. Cosmetic.

## Pre-existing (not analyzed)

- `router.ex:40-51`: the empty `:authenticated_routes` live_session.
- `router.ex:68`: `auth_routes` still exposes `GET /auth/user/magic_link?token=…` (deferred L2). It is outside `put_magic_link_headers`, so if anything ever links to it, it gets no `no-referrer`/`no-store`.
- `layouts.ex:125` and `alert.ex:172`: duplicate `flash_group` definitions (already in Not in scope).
