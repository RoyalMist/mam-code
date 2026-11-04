---
title: "Magic-link sign-in: rate limiting lives in the request action, and LiveViewTest trigger-action merges shallowly"
author: Prism
date: 2026-11-04
branch: feat/magic-link-auth
cost: { minutes: 11, tokens: 210608 }
id: l-2ebd1c8b
scope: repo
status: active
src: agent
touches:
  - lib/mam_code/rate_limit.ex
  - lib/mam_code/application.ex
  - lib/mam_code/client_ip.ex
  - test/mam_code/client_ip_test.exs
  - lib/mam_code/accounts/user/actions/request_magic_link.ex
  - lib/mam_code/accounts/user/senders/send_magic_link_email.ex
  - test/mam_code/accounts/request_magic_link_test.exs
  - lib/mam_code_web/components/layouts.ex
  - lib/mam_code_web/live/sign_in_live.ex
  - lib/mam_code_web/magic_link_token.ex
---

## Decided
- Sign-in is magic-link only, through our own LiveViews (/sign-in, /magic_link/:token), not the ash_authentication_phoenix pages. The /magic_link/:token path is fixed, because the email sender builds links with a verified route to it.
- Rate limiting (Hammer, ETS) is in a custom `run` module on the :request_magic_link action, not in a Plug. The LiveView form runs the action over the socket and never POSTs, so a Plug would miss nearly all traffic. Denied requests return :ok and send nothing, so responses stay neutral (no email enumeration). Checks go IP → global → email, stopping at the first deny.
- The client IP comes from TRUSTED_PROXY_HOPS (the Nth-from-right X-Forwarded-For entry), never the leftmost XFF or Plug.RewriteOn, which are client-spoofable. IPv6 is bucketed by /64.
- Sending is synchronous with Mailer.deliver/1 (errors logged, not raised). Oban was rejected because job args would store the live token in oban_jobs.

## Tried and ruled out
- ash_rate_limiter: it raises a 429, which isn't neutral.
- Restyling the library auth components through overrides: fixed markup, dark: classes and an external banner image.

## Watch out
- Phoenix.LiveViewTest.follow_trigger_action shallow-merges form/3 values over the DOM, so `form(lv, sel, user: %{remember_me: ...})` drops the hidden user[token]. Submit with the values, then follow with a bare form(lv, sel).
- AshPhoenix.Form.submit/2 on a to_form'd form returns {:error, %Phoenix.HTML.Form{}}, not %AshPhoenix.Form{}.
- Rate-limit buckets are global ETS: tests must use unique IPs and emails (ConnCase.put_unique_peer/1), not clear the table.
- /magic_link paths are excluded from endpoint logging, and "token" is in filter_parameters, so live tokens never hit the logs.

In the code:
- lib/mam_code/accounts/user/actions/request_magic_link.ex, lib/mam_code/client_ip.ex, lib/mam_code/rate_limit.ex
- lib/mam_code_web/live/sign_in_live.ex, lib/mam_code_web/live/magic_link_live.ex, lib/mam_code_web/magic_link_token.ex
- lib/mam_code_web/endpoint.ex (log_level/1), test/support/conn_case.ex (auth helpers)
