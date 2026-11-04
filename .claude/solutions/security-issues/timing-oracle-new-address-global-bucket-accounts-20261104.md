---
module: "MamCode.Accounts.User.Actions.RequestMagicLink"
date: "2026-11-04"
problem_type: security_issue
component: authentication
symptoms:
  - "With the global magic-link bucket drained, requests for unknown addresses return immediately while existing addresses take +100-500 ms (token mint + synchronous Resend call)"
  - "The plan's Risks section claimed account existence was not revealed, because the response body is identical"
root_cause: "Exempting existing users from the global bucket makes the deny decision depend on account existence, and only the allowed path does slow work (minting and a synchronous email send), so latency encodes whether the account exists"
severity: medium
tags: [rate-limiting, enumeration, timing-attack, magic-link, hammer]
---

# A new-address-only global bucket creates an account-existence timing oracle

## Symptoms
Once an attacker drains the global (new-address) ceiling, which takes ~30 IPs at 10/min each to reach 300/min, any target email can be probed. An unknown address gets a fast deny; an existing one goes on to mint and send.

## Investigation
1. **"Both paths do a lookup, so timing is equal"**: wrong. The lookup is equal, but only the existing-user path continues to `Request.run` and `Mailer.deliver`.
2. **Root cause**: the deny branch is conditioned on account existence, and the allow branch is slow.

## Root Cause
```elixir
defp check_global(email, limits) do
  if existing_user?(email), do: :ok, else: check(:global, :all, limits)
end
# allowed → Request.run/3 → synchronous Mailer.deliver/1 (slow)
```

## Solution
Not applied yet (needs a user decision). Options:
- Do the mint and send after the checks in a supervised `Task` (not Oban: job args would store the live token), so every outcome answers in near-constant time.
- Or accept it and document that it is reachable only while the global bucket is drained, and alert on `[:mam_code, :magic_link, :rate_limited]` with `bucket: :global`.

## Prevention
- For any neutral-response endpoint, compare the *latency* of each branch, not just the body.
- Any limit that exempts a class of identities (existing users) makes the deny decision depend on identity. Treat it as an enumeration risk.

## Related
- `.claude/plans/magic-link-hardening/reviews/security.md` W1
