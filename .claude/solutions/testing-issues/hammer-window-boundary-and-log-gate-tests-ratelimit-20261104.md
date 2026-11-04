---
module: "MamCode.RateLimit"
date: "2026-11-04"
problem_type: test_failure
component: testing
symptoms:
  - "'11 requests -> exactly 10 emails' tests could intermittently see 11 emails (~0.1-0.2% per run)"
  - "A test asserting a 'logged once per window' warning would only pass if it was the first such log in the suite's current window"
root_cause: "Hammer's fix_window keys buckets as {key, div(now, scale)}, so windows align to wall-clock multiples of the scale: a burst that crosses a minute boundary lands in two buckets, and a global once-per-window log gate is shared by every test using the same scale"
severity: low
tags: [hammer, rate-limiting, flaky-test, ets, capture-log, exunit]
---

# Hammer fixed windows: boundary flakes and shared log gates in tests

## Root Cause
`deps/hammer/lib/hammer/ets/fix_window.ex`: `window = div(now, scale); full_key = {key, window}`. Buckets are global ETS state, and windows are aligned to the clock, not to the first hit.

## Solution
- **Boundary flakes:** use day-long windows in `config/test.exs`, which keep the limits but make a crossing practically impossible:
  ```elixir
  config :mam_code, :magic_link_rate_limits,
    ip: {10, :timer.hours(24)}, global: {100_000, :timer.minutes(1)}, email: {3, :timer.hours(24)}
  ```
- **Log gate:** because the scale is part of the key, a unique window gives a test a private gate:
  ```elixir
  window = :timer.minutes(1) + System.unique_integer([:positive])
  run_with(email, nil, ip: {10, window})
  ```
- Unique IPs come from `MamCode.Unique` (`100.64.0.0/10`) and unique emails per test; never clear the table.

## Prevention
- Any "N allowed, N+1 denied" test against a fixed-window limiter needs a window much longer than the test.
- Gated (log-once) side effects need a per-test key or scale to be assertable in async tests.
