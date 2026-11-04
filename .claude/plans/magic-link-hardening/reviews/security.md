# Security review: magic-link hardening (feat/magic-link-auth, uncommitted)

Reviewed 2026-11-04. Read-only: no source files were changed. I read the library claims in `deps/`: ash_authentication (magic_link `request.ex`, `actions.ex`, `plug/dispatcher.ex`, `magic_link.ex`), ash (`ci_string.ex`, `type/ci_string.ex`), ash_phoenix (`form_data/helpers.ex`), swoosh 1.29 (`mailer.ex`), hammer 7.5.1 (`ets/fix_window.ex`) and phoenix_live_view (`utils.ex`, `channel.ex`).

Things I checked against the running dev app (Tidewave):
- The `/sign-in` form renders `action="/auth/user/magic_link/request" method="post"`, and its only hidden input is `_csrf_token`.
- `/magic_link/<x>` returns `referrer-policy: no-referrer` and `cache-control: no-store`.
- `Ash.Type.CiString` keeps the original casing: `"Mia@GmaiI.com"` stays `"Mia@GmaiI.com"`.
- `Phoenix.Controller.redirect` raises on `/\t/…` and `/\…`, and keeps `/%2F/…` as a path.

**Verdict: no BLOCKERs, 2 WARNINGs (both new).**
- **W1:** D1 creates an account-enumeration timing oracle. It shows up when the attacker drains the global bucket themselves, which is cheap.
- **W2:** D3's homoglyph defence can be bypassed with ASCII look-alikes, because the casing of the address is kept.

Most prior warnings are closed. Two of them are partial, and each has a residual risk the plan accepted on purpose.

---

## Prior findings: status

| ID | Status | Evidence |
|----|--------|----------|
| sec-W1 / W2 global DoS | **ADDRESSED** for existing users. New W1 is a side effect. | `request_magic_link.ex:74-76`: global applies only when `existing_user?/1` is false. `:49-55`: telemetry on every deny. `:104-109`: log gate. `client_ip.ex:85`: IPv6 /56. `:117-122`: `+tag` stripped from the bucket key only. Registrations can still be drained, which D1 accepts. The global number (300/min) is still unconfirmed (P2-T3 open). |
| sec-W2 / W3 TRUSTED_PROXY_HOPS | **ADDRESSED** | `runtime.exs:148-162`: missing, non-integer and negative values raise a descriptive error at boot. `Integer.parse(String.trim(v))` with `{hops, ""} when hops >= 0`. `client_ip.ex:46-56`: the runtime catch-all treats a bad value as 0 and warns once per hour, so a request can't crash. README:21 documents it. |
| sec-W3 / W5 masked identity | **ADDRESSED with a gap.** See new W2. | `magic_link_live.ex:114-118` shows the full email. `user.ex:98` restricts the address to ASCII. |
| sec-W4 token in crash reports | **PARTIAL (accepted residual)** | Event heads are total (`sign_in_live.ex:35-55`, `magic_link_live.ex:55-65`). The token check runs in `start_async`, and `safe_status/1` rescues and catches everything (`magic_link_live.ex:35,67-80`). What's left: a crash during the *connected mount* still writes the join message, whose `url` contains the token. For example, a DB fault in the AAP `LiveSession` on_mount for a visitor with a session. After mount the state still holds `assigns.token`. The scratchpad accepts this, with error-tracker scrubbing (README:29) as the backstop. |
| sec-S1 nil-IP fail-open | **PARTIAL (by decision D4)** | Ports and brackets are stripped (`client_ip.ex:89-104`). The warning is gated (`request_magic_link.ex:61-69`). Fail-open remains, and its rationale is now partly stale. See S1 below. |
| sec-S2 direct exposure | **ADDRESSED (docs)** | README:27. There's no peer-CIDR check, which is fine. |
| sec-S3 context namespace | **ADDRESSED** | `sign_in_live.ex:67-69` and `request_magic_link.ex:125`. The Plug path can't inject it: the dispatcher replaces the context (`AA/plug/dispatcher.ex:74-90`), and `Actions.request` sets `private` itself (`AA/magic_link/actions.ex:45`). |
| sec-S4 log-leak tests | **ADDRESSED** | `magic_link_logging_test.exs:28` covers the connected mount, the events and the POST. |
| sec-S5 edge logs | **ADDRESSED (docs)** | README:28. |
| L7 referrer / cache (first plan) | **ADDRESSED** | `router.ex:16,23-29`. I confirmed the headers live. The meta tag is gone from `Layouts.auth`. |
| M5 cookie encryption, L2 GET accept page | DEFERRED, as before | Not in scope. |
| Pre-existing: Dockerfile HEALTHCHECK | **PERSISTENT** | `Dockerfile:30` runs `curl`, which isn't installed (`:12-18`). P4-T2 is awaiting confirmation. |

---

## New findings

### BLOCKER
None.

### WARNING

**W1. D1 turns a drained global bucket into an account-existence timing oracle.** `request_magic_link.ex:43-46,74-76`
- **Why:** under a drained global bucket, the two kinds of address do very different amounts of work before responding.
  - An unknown address returns right after a DB read and an ETS hit.
  - An existing address goes on to `Request.run`. That means a second lookup, a JWT sign, a token-store insert and a **synchronous Resend HTTP call** (`AA/magic_link/request.ex:56-68`, sender `:37`). That is typically 100-500 ms more.
- **Attack:**
  1. From about 30 IPv4 addresses (or 30 IPv6 /56s) at 10/min each, request 300 random new addresses per minute. That drains the global bucket.
  2. From another IP, time `phx-submit="request"` (the LV reply) or `POST /auth/user/magic_link/request` for each target address. Up to 10 targets/min per IP.
  3. Fast means no account. Slow means an account exists, and the victim also gets a link.
- **Impact:** email enumeration, which the neutral-response design exists to prevent. Before D1, a drained bucket denied both kinds of address equally, so there was no oracle. The plan's Risks section says "existence of a specific account is still not revealed, because the response is identical and both paths do a lookup". That is wrong: the lookup costs the same on both paths, but what follows it doesn't.
- **Fix (preferred):** take the expensive work off the response path, so every outcome after the limits returns in near-constant time. For example, in `run/3`, after the buckets pass, call `Task.Supervisor.start_child(MamCode.TaskSupervisor, fn -> Request.run(input, [], context) end)` and return `:ok`. The runtime reason is latency isolation, so Iron Law #11 is satisfied. The closure isn't printed in Task crash reports. This also removes the existing small existing-vs-new gaps.
- **Alternatives:** pad the global-deny path with a randomized delay that matches the send latency, which is brittle. Or accept the oracle and correct the Risks paragraph.

**W2. ASCII look-alikes defeat the full-identity check, and the original casing makes it worse.** `user.ex:88,98`, `magic_link_live.ex:115-118`, `AA/magic_link.ex:205`, `ash/ci_string.ex:76-85`
- **How it works:**
  - The `:ci_string` argument keeps the original casing, and the token claim is `to_string(identity)`, so the landing page shows exactly what the attacker typed.
  - `[\x21-\x7E]` blocks Unicode homoglyphs, but not ASCII look-alikes: capital `I` for lowercase `l`, `rn` for `m`, `1` for `l`, `0` for `o`, `vv` for `w`.
- **Attack:** this is the forwarded-link swap (M4).
  1. The attacker registers `gmaii.com` and requests a link for `mia@gmaiI.com` (capital I). DNS is case-insensitive, so the mail reaches the attacker's domain.
  2. They forward the link to `mia@gmail.com`.
  3. The page reads "You're signing in as **mia@gmaiI.com**". In the sans-serif, semibold UI font, that looks the same as `mia@gmail.com`.
  4. "Keep me signed in" is pre-checked, so the victim stays in the attacker's account for 30 days.
- **Fix:**
  - Downcase before display at minimum, i.e. `String.downcase(identity)` in `handle_async`. Better, downcase the `email` argument in `run/3` before `Request.run`, so the claim and the stored email are lowercase.
  - Render the identity in a monospace font (`font-mono`) and/or visually separate the domain. That makes `rn`/`m` and `1`/`l` easier to tell apart.
  - Optionally, restrict the domain to LDH characters, `@[a-z0-9.-]+\.[a-z]{2,}$`. Punycode (`xn--…`) then shows up visibly. This also stops `,`, `(`, `;` and `\` in the domain part, which the current regexes accept (see S4).

### SUGGESTION

**S1. With D1, the D4 fail-open now leaves existing-user requests capped only per email.** `request_magic_link.ex:61-69,74-76`
- **Why:** D4 justified skipping the IP bucket when there's no IP with "the global and email buckets still apply". After D1, the global bucket doesn't apply to existing users.
- **When it matters:** whenever the IP resolves to nil. The likely causes are a `TRUSTED_PROXY_HOPS` set too high (the attacker controls the entry and writes `x`) or a proxy that writes `unknown`.
- **Impact:** an attacker can then trigger 3 links per 10 min to *every* registered address. That means unlimited DB lookups, a mail flood for every user, and Resend quota and reputation burned. The warning is logged once per minute.
- **Fix:** when `ip == nil`, apply `check(:global, :all, limits)` to existing users too, i.e. `check_global(email, ip, limits)`. The cost stays bounded, and the normal path doesn't change.

**S2. Dot variants of Gmail addresses still get separate email buckets.** `request_magic_link.ex:117-122`
- **Why:** `v.ictim@gmail.com`, `vi.ctim@gmail.com` and so on are distinct "new" addresses. A local part of n characters has 2^(n-1) dot variants, plus `@googlemail.com`.
- **Impact:** the mail-bomb from sec-W1 still works against Gmail inboxes. It's capped only by the global and IP buckets, so 30 IPs can send about 300 emails/min into one inbox. The bomb also drains the global bucket, which blocks registrations.
- **Fix:** for `gmail.com` and `googlemail.com`, remove dots from the local part and map the domain to `gmail.com` in the *bucket key only*.

**S3. Telemetry metadata carries live tokens and the Resend API key.** No handler is attached today (`telemetry.ex` only defines metrics).
- **Where:**
  - `[:swoosh, :deliver, :start | :stop | :exception]`: the metadata is `%{email: %Swoosh.Email{html_body, text_body}, config: [api_key: …]}` (`swoosh/mailer.ex:130,184-192`). The bodies contain the live link, and the config contains `RESEND_API_KEY`.
  - `[:phoenix, :endpoint, :stop]` carries the `conn` with `/magic_link/<jwt>`.
  - The LiveView mount telemetry carries the `uri` and unfiltered `params`.
- **Risk:** any future OpenTelemetry, Sentry, AppSignal or generic telemetry-logger integration would record them.
- **Fix:** add a README line next to :29. Telemetry or APM handlers must drop the Swoosh `email`/`config` metadata, and must scrub `/magic_link/` from conn and LV `uri`/`params`.

**S4. Use a sending-only Resend key, and limit dashboard access.** `runtime.exs:138-140`
- **Why:** Resend keeps sent email bodies. A full-access API key, or anyone with dashboard access, can read the HTML of recent emails, and the links in them are live credentials for 10 minutes.
- **Fix:** add a README checklist item: create `RESEND_API_KEY` with "Sending access" only, and restrict who can open the dashboard.

**S5. AshPhoenix logs unhandled action errors in full.** `ash_phoenix/form_data/helpers.ex:84-90,122-128`
- **Why:** if `Request.run` returns `{:error, e}` (for example a DB fault on the lookup), `AshPhoenix.Form.submit` logs `Exception.format(:error, e)` at `:warning`. The `sign_in_live.ex:41` path does go through this.
- **What's exposed:** before the token is minted only PII (the email) is at risk, and only if the DB error includes it. The token is minted after the lookup, so it's not exposed on this path. But the log output isn't under our control.
- **Fix:** pass `warn_on_unhandled_errors?: false` in `assign_form/1`. Then log `{:error, form}` cases yourself, module names only, the same way `AuthController.error_modules/1` does.

**S6. "Use a different email" sends the live token to SignInLive as `_live_referer`.** `magic_link_live.ex:166-170`
- **Why:** `<.link navigate>` is a live navigation, so the client puts the current URL, `/magic_link/<still-valid token>`, in `_live_referer`. The JS sends it, so `referrer-policy` doesn't apply.
- **Exposure:** it's pruned after mount (`phoenix_live_view/utils.ex:195`). A crash during SignInLive's connected mount would still write it to the crash report.
- **Fix:** use `href={~p"/sign-in"}` for this link and for `#magic-link-request-new`. A full page load is covered by the `no-referrer` header.

### Verified OK (new and changed code)

- **Enumeration via response:**
  - On the LV path, every outcome renders the same `#sign-in-sent`.
  - On the Plug path, success and failure go through the same `check_inbox/1` (`auth_controller.ex:12,26-30`).
  - Deny logs and telemetry carry only `%{bucket: …}`, with no email or IP.
  - The "global" deny log is server-side only.
- **No-JS form / CSRF:**
  - `<.form action method="post">` emits `_csrf_token` (confirmed live).
  - `/auth/*` is behind `:browser` with `protect_from_forgery` (`router.ex:14,64-68`).
  - The rendered form posts only `user[email]`, so the Plug request receives the same params as the tested `post(…, user: %{email: …})`.
  - Login-CSRF on the request endpoint is harmless: the link goes to the address in the request.
- **Rate-limit parsing:**
  - The rightmost-Nth selection is correct. Multiple XFF headers are flattened in order (`client_ip.ex:31-44`).
  - `strip_port/1` can't mangle a bare IPv6 address, because it always has 2 or more colons.
  - The /56 mask is correct: `d &&& 0xFF00` keeps bits 48-55.
  - IPv4-mapped addresses are folded to IPv4, and the Plug path's `:inet.ntoa` string (`::ffff:a.b.c.d`) goes through the same route.
  - Hammer's fixed window gives each key its own `expires_at`, so the 1-minute `clean_period` doesn't cut the 10-minute email window short (`hammer/ets/fix_window.ex:99-109`).
  - The log gate (`{:magic_link_log, key}`, limit 1) is correct.
- **`existing_user?/1`:** it uses the strategy's lookup action (`get_by_email`) with the AA bypass context. It's case-insensitive through `ci_string`. A failed lookup counts as a new address, which fails closed for the global bucket. There is no direct Repo call.
- **handle_event authorization (Iron Law #9):**
  - SignInLive's events are deliberately public (documented in the moduledoc) and fixed to the request action. `validate` runs no action.
  - `MagicLinkLive "sign_in"` only flips `phx-trigger-action`. The POST is the authoritative check, and the token comes from the server assign, not from params.
  - `remember_me` is coerced to `"true"`/`"false"`.
- **Token leakage:**
  - `log_level/1` returns false for `/magic_link`, and `filter_values` matches substrings, so `token` and `_csrf_token` are filtered.
  - The sender logs only `{:http_status, n}` or the exception module.
  - The controller logs module names only.
  - `safe_status/1` can't produce a crash report.
- **Open redirect:** `safe_return_to/1` rejects `//` and `/\`. Phoenix raises on `/\t`, and `/%2F/…` stays a path. `return_to` lives only in the signed session, and nothing sets it.
- **XSS:** the identity and the token are HEEx-escaped. There's no `raw/1`.
- **Boot validation:** confirmed above. `+1` and `-0` parse to valid values, which is harmless.

### Pre-existing (one line each)

- `Dockerfile:30` HEALTHCHECK uses `curl`, which isn't in the image, so the container is always "unhealthy" (PERSISTENT).
- `prod.exs:14-15` `force_ssl rewrite_on: [:x_forwarded_proto]` trusts the header from any peer. README:27 is the only mitigation.
- AAP's `sign_out_route` accepts GET, so a cross-site link can sign a user out (logout CSRF, low impact).
- `endpoint.ex:46-48` keeps `Phoenix.LiveDashboard.RequestLogger` in prod. It's inert without a dashboard-signed key.
