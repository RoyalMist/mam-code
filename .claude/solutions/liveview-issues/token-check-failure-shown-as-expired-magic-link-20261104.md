---
module: "MamCodeWeb.MagicLinkLive"
date: "2026-11-04"
problem_type: liveview_bug
component: liveview_mount
symptoms:
  - "A DB timeout during the read-only token check renders 'This link has expired' and removes the Sign in button"
  - "The user requests a new link, spending their 3-per-10-minutes email budget, though the original link was still valid"
root_cause: "The advisory pre-check collapsed 'couldn't check' into ':invalid', so a hint was treated as authoritative even though the sign-in POST is the real check"
severity: low
tags: [start-async, handle-async, liveview, magic-link, error-handling]
---

# A failed advisory token check showed as an expired link

## Root Cause
`safe_status/1` rescued everything (deliberately, to keep the token out of crash reports) but returned `:invalid`, and `handle_async(:token_status, {:exit, _}, ...)` did the same.

## Solution
A third outcome, `:unknown`, renders the same neutral form as `:checking`:
```elixir
def handle_async(:token_status, {:ok, status}, socket) when status in [:invalid, :unknown],
  do: {:noreply, assign(socket, :status, status)}

def handle_async(:token_status, {:exit, _reason}, socket),
  do: {:noreply, assign(socket, :status, :unknown)}
```
`safe_status/1` logs only the exception module and returns `:unknown`.

## Prevention
- For UX pre-checks, keep "couldn't tell" distinct from "no". Only the authoritative action should produce a hard failure state.
- A broad rescue (needed here for secret hygiene) must still log the exception module, so bugs stay visible.
