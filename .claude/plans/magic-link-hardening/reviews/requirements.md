## Requirements Coverage

**MET: 68 · PARTIAL: 7 · UNMET: 3 · UNCLEAR: 1**

Source: `.claude/plans/magic-link-hardening/plan.md` (D1-D4, P1-T1..P4-T4, Not in scope), checked against the code, not the DONE notes. Coverage of the prior review's finding ids is in the last section of the table.

Verification this reviewer re-ran (read-only):
- `mix compile --warnings-as-errors`: clean.
- `mix format --check-formatted`: OK.
- `mix test test/mam_code test/mam_code_web`: **70 passed**, 0 failures. Nit: one uncaptured `[warning] Magic link sign_in failed: ... AuthenticationFailed (caused by Ash.Error.Forbidden)` line shows up in the test output, from the used-link test in `magic_link_live_test.exs:95-108`.
- `mix credo --strict` and `mix precommit` were not re-run.

### Decisions

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| D1.1 | Global bucket applies only to addresses with no account | MET | `request_magic_link.ex:43-45,74-76` (`check_global` skips the bucket when `existing_user?`); lookup `:92-102`; test `request_magic_link_test.exs:123-138` |
| D1.2 | IPv6 grouped by /56 | MET | `client_ip.ex:85` (`d &&& 0xFF00` gives 48+8 bits); `client_ip_test.exs:72-80`; plug path `auth_controller_test.exs:63-79` |
| D1.3 | `+tag` stripped from the email bucket key only | MET | `request_magic_link.ex:45,116-122`; the identity passed to `Request.run` is untouched (`:46`); `request_magic_link_test.exs:84-95` asserts the mail goes to the address as typed |
| D1.4 | A deny is logged at most once per window per bucket | MET | `request_magic_link.ex:53-55,104-109` (`{:magic_link_log, key}` gate with the bucket's window) |
| D1.5 | `[:mam_code, :magic_link, :rate_limited]` telemetry | MET | `request_magic_link.ex:49-51`; `request_magic_link_test.exs:140-159` |
| D2 | `TRUSTED_PROXY_HOPS` required in prod, `Integer.parse`, `>= 0`, descriptive boot error; `resolve/3` guard | MET | `runtime.exs:148-162` (inside the prod block). It uses `get_env` + `with` + `raise` rather than `fetch_env!`, which is equivalent and gives a better message. Guard: `client_ip.ex:29-56` |
| D3.1 | Show the full email | MET | `magic_link_live.ex:114-118` (`{@identity}`, HEEx-escaped) |
| D3.2 | Request email restricted to ASCII | MET | `user.ex:97-99` (`~r/\A[\x21-\x7E]+\z/`); Cyrillic case in `request_magic_link_test.exs:191-192` |
| D3.3 | "Keep me signed in" checked by default | MET | `magic_link_live.ex:30,145` |
| D4 | Strip `:port` / `[...]`; anything still unparseable fails open with a rate-limited warning | MET | `client_ip.ex:73-78,89-104`; nil → `check_ip(nil, …)` with `log_once(:no_client_ip, …)` `request_magic_link.ex:61-69`; tests `client_ip_test.exs:36-38,54-59` |

### Phase 1

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| P1-T1 | Form `action=/auth/user/magic_link/request method=post`; controller comment fixed | MET | `sign_in_live.ex:113-121`; `auth_controller.ex:9-11`; `sign_in_live_test.exs:21-26` (action, method, `_csrf_token`) |
| P1-T2.1 | One `#sign-in-email-error` wrapper | MET | `sign_in_live.ex:146-155` |
| P1-T2.2 | `maxlength="254"` | MET | `sign_in_live.ex:129`; `sign_in_live_test.exs:27` |
| P1-T2.3 | Fully qualified `CoreComponents.translate_error/1`; `error_message/1` removed | MET | `sign_in_live.ex:149`; `core_components.ex:481` is public; no `error_message` left |
| P1-T3.1 | `SignInLive`: `%{"user" => %{} = params}` matches plus a catch-all | MET | `sign_in_live.ex:35,40,55`; `sign_in_live_test.exs:96-105` |
| P1-T3.2 | `MagicLinkLive`: `sign_in` match plus a catch-all | MET | `magic_link_live.ex:55,65`; remember_me coerced `:56`; `magic_link_live_test.exs:56-66` |
| P1-T4 | Token check in `start_async` (connected only); `{:ok,…}` / `{:exit,_}` handled; exit → `:invalid`; nothing logged with the token; `:checking` until it answers; residual risk documented | MET | `magic_link_live.ex:27,33-36,42-52,70-80` (`safe_status` logs the module or kind only); scratchpad "Residual risk (P1-T4)" |
| P1-T5.1 | Full email from the token claim | MET | `magic_link_token.ex:35-36`; `magic_link_live.ex:114-118` |
| P1-T5.2 | `mask_email/1` dropped | MET | `grep mask_email lib test` finds nothing |
| P1-T5.3 | Copy "You're signing in as **x**. Not you? Use a different email" | MET | `magic_link_live.ex:115-118,164-170`. "Not you?" sits in the footer line, not the same sentence; the intent is met |
| P1-T6 | Neutral "Sign in to Mam" while `:checking`; "Welcome" only when `:valid`; no-JS form still rendered | MET | `magic_link_live.ex:109-122`; `magic_link_live_test.exs:43-54` (dead render: form present, no identity, "Sign in to"), `:31` |
| P1-T7 | `#magic-link-use-different-email` | MET | `magic_link_live.ex:168`; `magic_link_live_test.exs:32` |
| P1-T8.1 | Success flash "You're signed in." | MET | `auth_controller.ex:22`; `auth_controller_test.exs:125` |
| P1-T8.2 | `failure/3` logs the struct module (+ `caused_by`), never the token or params | MET (deviation) | `auth_controller.ex:26-46,63-68`. The plan said `Logger.warning`; the request phase logs at `:info` (the note explains why). Pinned by `auth_controller_test.exs:139-153` |
| P1-T9.1 | `referrer-policy: no-referrer` + `cache-control: no-store` on `magic_link/*` | MET | `router.ex:16,21-29` (in `:browser` after `put_secure_browser_headers`, gated on `path_info`); `auth_controller_test.exs:155-168` |
| P1-T9.2 | `<meta name="referrer">` removed from `Layouts.auth` | MET | no `referrer`/`meta` in `layouts.ex` |
| P1-T10 | `render_html/1` / `render_text/1` rename | MET | `send_magic_link_email.ex:34-35,51,64` |

### Phase 2

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| P2-T1.1 | Guard for a bad hops value → 0, logs once | MET | `client_ip.ex:46-56` (hourly gate); `client_ip_test.exs:62-69` (`-1` and `"1"`) |
| P2-T1.2 | Strip IPv4 `:port`, `[v6]:port`, `[v6]` | MET | `client_ip.ex:89-104`; `client_ip_test.exs:54-59` |
| P2-T1.3 | /56, moduledoc and tests updated | MET | `client_ip.ex:11-15,85`; `client_ip_test.exs:40-43,72-80` |
| P2-T2 | Email bucket key: trim, lowercase, drop `+…` | MET | `request_magic_link.ex:114-122` |
| P2-T3.1 | Order IP → `get_by_email` (Ash, bypass context) → global only if nil → email; `{limit, window}` configurable | MET | `request_magic_link.ex:39,43-45,92-102`; a failed lookup counts as new (`:99-100`) |
| P2-T3.2 | Raise `global` to the Resend quota, with a comment naming the quota | **PARTIAL** (known open) | `config.exs:100-104` still `global: {300, :timer.minutes(1)}`, no quota comment. Waiting for the user to confirm the quota |
| P2-T4.1 | Telemetry on every deny | MET | `request_magic_link.ex:48-51` |
| P2-T4.2 | `RateLimit.hit({:magic_link_log, bucket}, window, 1)` gate, also used for "no client IP" | MET | `request_magic_link.ex:64-66,104-109` |
| P2-T5 | Validate `TRUSTED_PROXY_HOPS` at boot | MET | `runtime.exs:144-162` (see D2) |
| P2-T6 | IP under `private: %{mam_client_ip: ip}`; moduledoc says only SignInLive sets it | MET | `sign_in_live.ex:59,67-69`; `request_magic_link.ex:20-22,125` |

### Phase 3

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| P3-T1 | One IP generator: monotonic, three octets, `100.64.0.0/10`, shared support module; used by `put_unique_peer`, `magic_link_token`, the domain test | MET | `test/support/unique.ex:10-17`; `conn_case.ex:31,46,61`; `request_magic_link_test.exs:5,13` |
| P3-T2.1 | 11 no-JS POSTs from one peer → exactly 10 emails | MET | `auth_controller_test.exs:47-51` |
| P3-T2.2 | Same with a different spoofed XFF each time (hops=0) → 10 | MET | `auth_controller_test.exs:53-61` |
| P3-T3 | No IP: `:ok`, email sent, warning logged; 11 distinct → 11 emails | MET | `request_magic_link_test.exs:161-183` |
| P3-T4.1 | Global forced to 0: existing user mailed, new address not | MET | `request_magic_link_test.exs:123-138` |
| P3-T4.2 | `a+1@x` / `a+2@x` share a bucket | MET | `request_magic_link_test.exs:84-95` |
| P3-T4.3 | IPv6 in one /56 share an IP bucket | MET | `auth_controller_test.exs:63-79` (plug path, plus a negative /56 check) |
| P3-T4.4 | Telemetry fires on a deny | MET | `request_magic_link_test.exs:140-159` |
| P3-T5 | `FailingMailAdapter`; async: false; put_env + on_exit restore; `{503,…}` and `%RuntimeError{}` → `:ok`, "delivery failed", token absent | MET | `test/support/failing_mail_adapter.ex`; `send_magic_link_email_test.exs:3,11-35` (also refutes the recipient) |
| P3-T6.1 | Fresh conn with only the `remember_me` cookie → `current_user` | MET | `auth_controller_test.exs:83-96` |
| P3-T6.2 | `remember_me=false` → no cookie | MET | `magic_link_live_test.exs:75-83` |
| P3-T6.3 | After sign-out, `recycle \|> get("/")` has no `current_user` | MET | `auth_controller_test.exs:98-109` |
| P3-T7.1 | `status/1`: valid, garbage, nil, session JWT, used | MET | `magic_link_token_test.exs:6-33` |
| P3-T7.2 | LV asserts the exact identity text | MET | `magic_link_live_test.exs:30,110-116` |
| P3-T8 | `//`, `/\`, `https://` → `/`; `/library` honored; both `success/4` and `sign_out/2` | MET | `auth_controller_test.exs:112-137` (also `evil.example`) |
| P3-T9 | Log guard: connected mount, `sign_in` event, POST at `:debug`, token absent; malformed `sign_in` ignored | MET | `magic_link_logging_test.exs:28-49` (`render_hook(... "x")` at `:39`) |
| P3-T10.1 | `validate` shows no error until submit | MET | `sign_in_live_test.exs:88-94` |
| P3-T10.2 | Signed-in user on `/magic_link/:token` redirected | MET | `magic_link_live_test.exs:68-73` |
| P3-T10.3 | `#sign-in-sent` HTML exactly equal for sent, unknown, throttled | MET | `sign_in_live_test.exs:43-69` |
| P3-T10.4 | `failure/3` catch-all pinned | MET | `auth_controller_test.exs:139-153` (calls the controller directly) |
| P3-T10.5 | ClientIP: IPv6 from XFF, empty segments, nil peer with too few entries, ports/brackets | MET | `client_ip_test.exs:40-59` |
| P3-T10.6 | P1-T1 form action/method asserted | MET | `sign_in_live_test.exs:21-24` |
| P3-T10.7 | `tap(&submit(...))` replaced | MET | no `tap(` in `sign_in_live_test.exs` |

### Phase 4

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| P4-T1.1 | README: `TRUSTED_PROXY_HOPS` required | MET | `README.md:21` |
| P4-T1.2 | App port reachable only through the proxy | MET | `README.md:27` |
| P4-T1.3 | Edge path logging off or trimmed | MET | `README.md:28` |
| P4-T1.4 | Error-tracker URL scrubbing for `/magic_link/` | MET | `README.md:29` |
| P4-T2 | Dockerfile HEALTHCHECK without `curl` | **PARTIAL** (known open, optional) | `Dockerfile:30` still `CMD curl -f …`. Waiting for the user to confirm |
| P4-T3 | compile/format per phase; credo + precommit at the end | MET | Compile and format re-run clean, 70/70 tests. Credo and precommit not re-run (implementer's claim) |
| P4-T4 | Manual browser flow: existing and new user, no-JS submit, remember-me | UNCLEAR | Can't be checked statically; this is the implementer's account. Each sub-bullet has an automated equivalent: identity `magic_link_live_test.exs:30`; no-JS POST `auth_controller_test.exs:28-37` + `sign_in_live_test.exs:21-24`; remember-me in a fresh session `auth_controller_test.exs:83-96` |

### Finding-id coverage (prior review → plan)

| ID | Requirement | Status | Evidence |
|---|---|---|---|
| COV-1 | W1-W9, sec-W1..W4, sec-S1..S5, ex-W1..W3, ex-S2..S6, test-W1..W7, test-S1/S2/S4/S5, il-W1/S1/S2, req PARTIAL 5.2, req deviation 8 (meta), prior M4/M5/L2/L7/L8 are each mapped to a task or "Not in scope" | MET | `grep` of plan.md: each id cited at least once; M5/L2/L8 in "Not in scope"; 5.2 → P4-T4; deviation 8 → P1-T9 |
| COV-2 | Pre-existing (sec): `force_ssl rewrite_on: x_forwarded_proto` trusts any peer | MET (implicit) | Not named, but mitigated by the P4-T1 "port only through the proxy" bullet (`README.md:27`) |
| COV-3 | **test-S3** (`Logger.configure` in the async: false module, judged fine) | **UNMET** (coverage) | Not cited anywhere in plan.md. Trivial: it needs no change, but it should be listed as "accepted" |
| COV-4 | **test-S6** (signed-in landing page branch untested; make `PageControllerTest` async) | **UNMET** | Cited only through the range "test-S5..S8" in P3-T10, with no sub-bullet. `page_controller_test.exs:1-14` still covers only signed-out, with no `async: true` |
| COV-5 | **sec pre-existing: LV MOUNT debug log prints the LV `Session` unfiltered** | **UNMET** (coverage) | Not in any task or "Not in scope". Low impact (debug-only) |
| COV-6 | test-S7, plug-path half: compare flashes with `==`, not `=~` | PARTIAL | The LV half is done (P3-T10.3). `auth_controller_test.exs:34,43` still use `=~ "Check your inbox"` |
| COV-7 | test-S8: `from_connect_info/2` relies on app-env hops implicitly | PARTIAL | `client_ip_test.exs:88-93` unchanged, and the test name doesn't say. Other S8 items are done |
| COV-8 | ex-S1 bullet 3: `peer_data[:address]` → `Map.get` | PARTIAL | `client_ip.ex:63` still uses Access. A nit, not recorded as skipped |
| COV-9 | ex-S7 bullet 3: the "replaces the context" comment wording | PARTIAL | `request_magic_link.ex:127` still says "replaces". The security review (dispatcher.ex:74-90) says it does overwrite the context, so the wording may be right. Record the decision |
| COV-10 | il-S3: track the `Layouts.auth` vs `Layouts.app` split (decide variant or attr later) | PARTIAL | "Not in scope" lists "`Layouts.app` is still the stock generator shell" but doesn't cite il-S3 or the follow-up decision |

## Gaps

1. **P2-T3.2 (PARTIAL, known):** the global limit is still `{300, 1 min}` with no Resend-quota comment (`config.exs:103`). Waiting for the user.
2. **P4-T2 (PARTIAL, known):** the Dockerfile HEALTHCHECK still uses `curl` (`Dockerfile:30`). Optional, waiting for confirmation.
3. **test-S6 (UNMET):** no signed-in test for the home page (`#open-app-link`, `#hero-cta[href='/']`), and `PageControllerTest` isn't `async: true`. P3-T10 claims S5..S8, but no sub-bullet covers S6.
4. **Unmapped ids (UNMET coverage):** test-S3 (no change needed; list it as accepted) and the security pre-existing "LV MOUNT debug log prints Session unfiltered". Add both to "Not in scope".
5. **Half-done suggestions (PARTIAL):** plug-path flash equality (test-S7), implicit hops in the `from_connect_info` test (test-S8), `peer_data[:address]` (ex-S1), the "replaces" comment (ex-S7), and the il-S3 follow-up. All minor. Either do them or record them as skipped.
6. **P4-T4 (UNCLEAR):** the manual run can't be verified statically. Automated tests cover each of its checks.
7. **Deviations, all within intent:** P1-T8 logs request failures at `:info`, not `:warning`. P2-T5 uses `get_env` + `raise`, not `fetch_env!`. P3-T1 puts the helpers in `MamCode.Unique` (imported by ConnCase), not `ConnCase.unique_ip/0`.
8. **Nit:** one uncaptured warning log line in the test output, from the used-link test (`magic_link_live_test.exs:95-108`).
