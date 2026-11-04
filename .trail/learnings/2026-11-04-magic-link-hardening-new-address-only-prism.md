---
title: "Magic-link hardening: new-address-only global limit leaks account existence by timing; failed token checks stay usable"
author: Prism
date: 2026-11-04
branch: feat/magic-link-auth
cost: { minutes: 24, tokens: 224370 }
id: l-7ea2b142
scope: repo
status: active
src: agent
touches:
  - test/mam_code/accounts/request_magic_link_test.exs
  - test/mam_code_web/controllers/auth_controller_test.exs
  - lib/mam_code_web/router.ex
  - config/runtime.exs
  - config/test.exs
---

## Decided
- The global magic-link bucket applies only to addresses with no account, so draining it can't lock existing users out. IPv6 is bucketed by /56, and `+tag` is stripped from the email bucket key only. Denies emit telemetry and log once per window.
- TRUSTED_PROXY_HOPS is required in prod and validated at boot (integer >= 0).
- The landing page shows the full email, lowercased: ci_string keeps the typed case, so "gmaiI.com" (capital I) would otherwise pass for "gmail.com". Request emails must be ASCII.
- The read-only token check runs in start_async and rescues everything (logging only the exception module), so the token never reaches a crash report. A failed check is :unknown, which keeps the neutral form usable; only a real verify failure is :invalid.

## Tried and ruled out
- Treating a failed token check as :invalid: a DB blip told users their valid link had expired, and they spent email budget on a new one.

## Watch out
- OPEN: while the global bucket is drained, unknown addresses are denied instantly but existing ones mint and send synchronously (+100-500 ms), so timing reveals account existence. Fix candidate: send in a supervised Task after the checks (not Oban: the token would sit in job args). Awaiting the user's decision, along with the Resend-quota-based global number.
- Hammer fixed windows are wall-clock aligned ({key, div(now, scale)}). Tests use 24-hour ip/email windows so bursts don't straddle a boundary, and a unique scale gives a test its own log-once gate.

In the code:
- lib/mam_code/accounts/user/actions/request_magic_link.ex, lib/mam_code/client_ip.ex
- lib/mam_code_web/live/magic_link_live.ex (safe_status/1, handle_async/3), lib/mam_code_web/router.ex (put_magic_link_headers/2)
- config/runtime.exs (TRUSTED_PROXY_HOPS), config/test.exs (rate-limit windows)
