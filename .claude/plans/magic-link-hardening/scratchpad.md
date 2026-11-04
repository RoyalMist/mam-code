# Scratchpad: magic-link-hardening

Source: the review of the first plan (`.claude/plans/magic-link-auth/reviews/magic-link-auth-review.md`). Earlier decisions and gotchas are in `.claude/plans/magic-link-auth/scratchpad.md`; read it first.

## Decisions (D1-D4 implemented as recommended by /phx:work on 2026-11-04)

- **D1:** global bucket for new addresses only, IPv6 grouped by /56, `+tag` stripped from the email bucket key, one log per window per bucket, plus telemetry.
- **D2:** `TRUSTED_PROXY_HOPS` is required in prod and validated `>= 0` at boot.
- **D3:** show the full email on the landing page, and accept ASCII-only emails. Remember-me stays checked by default.
- **D4:** strip ports and brackets from XFF entries. An entry that still doesn't parse fails open, with a rate-limited warning.

## Known constraints carried over

- `follow_trigger_action` shallow-merges `form/3` values: submit with the values, then follow with a bare `form(lv, sel)`.
- `AshPhoenix.Form.submit/2` on a `to_form` form returns `{:error, %Phoenix.HTML.Form{}}`.
- Test logger level: lowering it needs global `Logger.configure` in an async: false module.
- `idna` is only transitive (via jsv), so don't depend on it for punycode.
- html_helpers imports Mishka components, not CoreComponents. Call `MamCodeWeb.CoreComponents.translate_error/1` fully qualified.

## Dead ends

(none yet)

## Implementation notes (2026-11-04, /phx:work)

- **Residual risk (P1-T4):** the token stays in `MagicLinkLive` assigns, because it renders the hidden form field. A crash in that process for any other reason could still dump it into a crash report. `safe_status/1` closes the token-check path only. Error-tracker URL scrubbing (README) is the backstop.
- **The log gate is global ETS** (`{:magic_link_log, key}`, once per window). For a test to see a gated log line, it needs its own window: Hammer's fixed-window key is `{key, div(now, scale)}`, so a unique scale gives a fresh gate.
- **The ASCII-only email** is a second `validate match` on the action (`\A[\x21-\x7E]+\z`), with its own message.
- **AuthController failure logging:** request failures at :info (mostly malformed input), sign_in and catch-all at :warning. Used tokens surface as `AuthenticationFailed (caused by Ash.Error.Forbidden)`.
- **Open:** the global limit is still `{300, 1 min}`, because the Resend quota is unknown (P2-T3). The Dockerfile HEALTHCHECK (P4-T2) is unconfirmed.
- **Review cycle 1:** D1 creates a timing oracle while the global bucket is drained (see plan Risks). A failed token check is `:unknown` (neutral form), never `:invalid`. The identity is lowercased for display (ci_string keeps the typed case, so `gmaiI` would pass for `gmail`). Test ip/email windows are 24 h, so a run crossing a minute boundary can't reset a bucket.
