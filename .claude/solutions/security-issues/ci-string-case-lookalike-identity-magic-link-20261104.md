---
module: "MamCodeWeb.MagicLinkLive"
date: "2026-11-04"
problem_type: security_issue
component: authentication
symptoms:
  - "The landing page shows 'mia@gmaiI.com' (capital I), which reads as 'mia@gmail.com' in the sans-serif UI font"
  - "The ASCII-only email validation doesn't stop it, because the look-alike is plain ASCII"
root_cause: "Ash :ci_string compares case-insensitively but stores and returns the original casing, and the magic-link token's identity claim is the address exactly as typed, so the display keeps the attacker's chosen case"
severity: medium
tags: [homoglyph, ci-string, ash, magic-link, phishing, identity-display]
---

# A case look-alike survives the ASCII-only check on the magic-link identity

## Symptoms
In a forwarded-link swap, the attacker requests a link for `mia@gmaiI.com` (`gmaii.com` is attacker-owned). The full-email identity, the mitigation chosen in D3, looks legitimate.

## Investigation
1. **The ASCII-only regex blocks homoglyphs**: only the non-ASCII ones (e.g. Cyrillic а).
2. **ci_string normalizes case**: only for comparison. Confirmed live: the value keeps its typed casing.

## Root Cause
`identity` comes from the JWT claim, which holds the raw argument.

## Solution
Show it lowercased in `handle_async/3`:
```elixir
assign(socket, status: :valid, identity: identity && String.downcase(identity))
```
Test: `magic_link_live_test.exs`, "the identity is lowercased so ASCII look-alikes stand out".

## Prevention
- Lowercase (or render in monospace) any email shown as a security identity. `rn`/`m`-style look-alikes would still need monospace.
- Don't assume `:ci_string` values are normalized for display.
