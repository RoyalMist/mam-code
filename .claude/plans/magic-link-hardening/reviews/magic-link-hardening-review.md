# Review: magic-link-hardening (cycle 1)

Date: 2026-11-04 · Branch: `feat/magic-link-auth` (uncommitted) · Plan: `.claude/plans/magic-link-hardening/plan.md`
Panel: elixir, security+deploy, testing, iron-laws, requirements (general-purpose agents in specialist roles; the `phx:*` agent types are not installed). Verification-runner skipped: `/phx:work` passed `mix precommit` (70/70).
Raw findings: `elixir.md`, `security.md`, `testing.md`, `iron-laws.md`, `requirements.md` in this folder.

## Verdict: REQUIRES CHANGES

One trivial BLOCKER (an Iron Law #14 comment) and three UNMET coverage-list gaps. The other findings are warnings. Every prior-review warning (W1-W9) is closed or accepted by decision.

## Requirements Coverage

`MET: 68 · PARTIAL: 7 · UNMET: 3 · UNCLEAR: 1` (see `requirements.md`)

- **UNMET:** coverage-list gaps, not missing code:
  - test-S6 (signed-in home page test)
  - test-S3 (not listed)
  - the pre-existing "LV MOUNT debug log prints Session" item (not listed)
- **PARTIAL:**
  - P2-T3 global number (awaiting the Resend quota)
  - P4-T2 HEALTHCHECK (awaiting confirmation)
  - test-S7 (`=~` flash checks)
  - test-S8
  - ex-S1 (`peer_data[:address]`)
  - ex-S7 (comment wording)
  - il-S3
- **UNCLEAR:** P4-T4 (a manual browser run; it was done in-session, see the plan note).

## BLOCKER

- **B1 [iron-laws] #14:** `test/mam_code_web/controllers/magic_link_logging_test.exs:38`. The comment "Ignored now; before the catch-all this crashed…" narrates history. Restate it as a durable fact.

## WARNING

- **W1 [security] Account-existence timing oracle under a drained global bucket** (`request_magic_link.ex` `check_global/2`).
  - Once ~30 IPs drain the new-address ceiling, an unknown address returns at once, while an existing one mints a token and calls Resend (+100-500 ms).
  - The plan's Risks section wrongly says existence isn't revealed.
  - Fix: send after the checks in a supervised `Task` (not Oban: the token would sit in job args), so every outcome answers in near-constant time. **Design change; needs a user decision.**
- **W2 [security] ASCII look-alikes defeat the full-email identity.**
  - `ci_string` keeps the typed casing, so `mia@gmaiI.com` (capital I) renders like `mia@gmail.com`.
  - Fix: show the identity lowercased (and/or in monospace).
- **W3 [elixir] `safe_status/1` maps every error to `:invalid`.**
  - A DB blip shows "This link has expired" and hides the sign-in button, though the POST is authoritative. It also spends the user's email budget on a new request.
  - Fix: an `:unknown` outcome that keeps the neutral form.
- **W4 [testing] The `validate` test is vacuous** (`sign_in_live_test.exs:88-94`). The new catch-all would swallow the event if the handler were deleted. Fix: assert the echoed input value.
- **W5 [testing] The sign_in failure log is unpinned.** That's the path most likely to carry the token (`auth_controller.ex` sign_in failure). Fix: `capture_log` in the used-link test, assert the module names, and refute the token.
- **W6 [testing] Window-boundary flakes.** The 1-minute IP-bucket tests can cross a Hammer minute boundary (~0.1-0.2%/run). Fix: 24-hour `ip`/`email` windows in `config/test.exs`.

## SUGGESTION (grouped)

- **Rate limiting:**
  - Apply the global bucket when the IP is nil, which restores D4's reasoning under D1 [sec S1].
  - Check the email bucket before the global one [ex S2].
  - Skip the lookup when no `:global` limit is configured [ex S4].
  - Gmail dot/`googlemail` variants [sec S2, ex S5].
  - An unparseable trusted XFF entry logs the same line as a missing IP [ex S3].
  - Log a failed existing-user lookup [il S4].
- **Token exposure:**
  - Swoosh `[:swoosh, :deliver]` telemetry metadata carries the email body and API key; add a README line for future tracing tools [sec S3].
  - Use a send-only Resend key [sec S4].
  - The `navigate` links on the magic-link page send the token URL as `_live_referer`; use `href` [sec S6].
  - AshPhoenix logs unhandled action errors in full [sec S5].
- **Wording:**
  - The moduledoc credits `start_async` alone for keeping the token out of crash reports; the in-task rescue covers the task's own report [ex S1].
  - The plan's Iron Law section says "no new processes", but `start_async` is one [il S2].
  - `{if …}` in HEEx without parens [il S1].
- **Tests:**
  - The ASCII error shown in the UI.
  - The `safe_status` rescue path and the `{:exit, _}` branch.
  - `log_once` dedupe.
  - The invalid-hops log is discarded.
  - Use the shared prefix generator in the IPv6 test.
  - Check that the throttled plug response is identical.
  - `render_async` missing in some MagicLinkLive tests.
  - Expired and wrong-`sub` tokens.
  - Two stray uncaptured warnings in the test output.
- **Ops:** declare `:telemetry` in `mix.exs` [ex S6]. `bin/migrate` now needs `TRUSTED_PROXY_HOPS` too [ex S7].

## PERSISTENT / PRE-EXISTING

- Dockerfile HEALTHCHECK uses `curl`, which isn't installed (P4-T2, awaiting the user).
- `Layouts.auth` instead of `Layouts.app` (NOTED, a documented deviation).
- `peer_data[:address]` Access syntax and the "replaces the context" comment (ex-S1/S7).
- A residual token-in-crash-report risk if the connected mount fails outside the token check (accepted in the scratchpad).

## Needs a user decision

1. **W1:** send asynchronously, for constant-time responses? Or accept and document the oracle (it is only reachable while the global bucket is drained)?
2. **P2-T3:** the global limit number (Resend plan quota).
3. **P4-T2:** fix the Dockerfile HEALTHCHECK (add `curl`, or a check that needs no package)?

---

## Cycle 1 fixes (/phx:full, 2026-11-04)

Fixed and verified: `mix compile --warnings-as-errors`, format, and `mix test` (72/72, and 16/16 under `--repeat-until-failure`). Credo shows only pre-existing findings.

- **B1:** the comment is restated as a durable fact.
- **W2:** the identity is shown lowercased, with a look-alike test (`Mia…@GmaiI.example` → `mia…@gmaii.example`).
- **W3:** `safe_status/1` and the `{:exit, _}` branch give `:unknown`, which keeps the neutral, usable form.
- **W4:** the validate test asserts the echoed input value.
- **W5:** the used-link test pins the sign_in failure log (module names, no token).
- **W6:** `config/test.exs` uses 24-hour `ip`/`email` windows.
- **Suggestions done:**
  - il S1: `if(...)` parens.
  - ex S1: moduledoc wording.
  - il S2: the plan's Iron Law wording.
  - The ASCII error is tested in the UI.
  - The flash checks are exact (test-S7).
  - The stray test warnings are captured.
- **Requirements:** the three UNMET ids are now recorded under "Not in scope". The false claim in the plan's Risks section is corrected.

**Still open (user decision):** W1 (timing oracle: async send or accept), the P2-T3 global number, the P4-T2 HEALTHCHECK. The remaining suggestions are listed above, unfixed.

**Verdict after cycle 1: PASS WITH WARNINGS** (W1 is open pending a decision).
