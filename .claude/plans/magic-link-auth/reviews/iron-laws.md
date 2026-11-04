# Iron Law review: magic-link-auth

Scope: `git diff main` plus untracked files in `lib/` and `config/` on `feat/magic-link-auth`.
Reviewer role: iron-law-judge (read-only). Date: 2026-11-04.

**Verdict: no BLOCKERs. 1 WARNING, 3 SUGGESTIONs.** The plan's "Iron Law check" section is accurate.

## Per-law results

| # | Law | Result | Evidence |
|---|-----|--------|----------|
| 1 | No DB in disconnected mount | PASS | `magic_link_live.ex:26-37`: `MagicLinkToken.status/1` (JWT verify + revocation read) runs only under `connected?`. `sign_in_live.ex:18-24`: connect info is read only when connected. `assign_form/1` (`sign_in_live.ex:56-71`) builds an `AshPhoenix.Form` with no query. |
| 2 | Streams for lists >100 | N/A, PASS | No collections rendered. |
| 3 | `connected?` before PubSub subscribe | N/A, PASS | No subscriptions. |
| 4 | Explicit error match on forms | PASS | `sign_in_live.ex:45` matches `{:error, %Phoenix.HTML.Form{} = form}`. That is the right struct, because the form was `to_form`'d (see scratchpad). Any other shape crashes loudly instead of being swallowed. |
| 5 | No `:float` for money | N/A, PASS | No money fields. |
| 6 | Pin values in queries | N/A, PASS | No Ecto queries. No `Repo` calls in new code. |
| 7 | has_many / belongs_to loading | N/A, PASS | No association loading. |
| 8 | No `String.to_atom` on user input | PASS | None in the diff. `String.to_integer` in `config/runtime.exs` reads an operator env var, not user input. `client_ip.ex:55` only uses `String.to_charlist` for `:inet.parse_strict_address`. |
| 9 | Authorize every `handle_event` | PASS | `SignInLive` `validate`/`request`/`reset` and `MagicLinkLive` `sign_in` are pre-auth by design: the routes sit behind `:live_no_user` (`router.ex:63-67`). The only privilege is the AshAuthentication bypass context, which is fixed server-side in one place (`sign_in_live.ex:62-66`) and never comes from params. `MagicLinkLive.handle_event("sign_in")` only flips `phx-trigger-action`. The real token check happens in the library POST (`/auth/user/magic_link`). |
| 10 | No `raw/1` with untrusted content | PASS | No `raw/1`. The email HTML escapes the link (`send_magic_link_email.ex`, `html_body/1`: `Phoenix.HTML.html_escape`). The old template interpolated `params[:email]` unescaped, and this diff removes it, which is an improvement. |
| 11 | No process without a runtime reason | PASS | `{MamCode.RateLimit, clean_period: ...}` (`application.ex:23`) owns a shared ETS counter table plus the expiry sweep, which is a real runtime reason. It starts before `MamCodeWeb.Endpoint`, which is the correct order. |
| 12 | Mix task rules | N/A, PASS | No mix tasks. |
| 13 | Capture locale before spawning | N/A, PASS | No spawned processes. `Mailer.deliver/1` runs synchronously in the caller, and no Gettext is involved. |
| 14 | Comments aren't commit messages | PASS | Every new comment states a durable fact or footgun: `runtime.exs` "never fall back to a default", `endpoint.ex` "never logged", `auth_controller.ex:7-8,16`, `request_magic_link.ex:64,67`, `router.ex:62`, `magic_link_live.ex:25`, `sign_in_live.ex:54-55`. No issue tags and no "replaces X" narration. |
| Ash | Prefer Ash actions over Repo | PASS | Everything goes through the `:request_magic_link` action via `AshPhoenix.Form.for_action` and the library sign-in action. There is no direct `Repo` use. The domain (`accounts.ex`) has no code interface for the request action, but driving it through `AshPhoenix.Form` is the idiomatic route, so this is acceptable. |
| P1.8 | Layouts / flash_group / icon / script / class lists | PASS (one deviation, judged justified) | `flash_group` is called only inside `layouts.ex` (`Layouts.auth`). `<.icon>` is used throughout. There are no inline `<script>` tags. Multi-value classes use list syntax (`sign_in_live.ex:129-136`). |
| P1.8 | Unique DOM ids | **WARNING** | See W1. |

## Violations

### W1 (WARNING): duplicate DOM id when the email has more than one error
`lib/mam_code_web/live/sign_in_live.ex:138-144`

```heex
<p
  :for={msg <- Enum.map(@form[:email].errors, &error_message/1)}
  id="sign-in-email-error"
  ...
>
```

The `:email` argument has two validations: `string_length max: 254` and the `match` regex (`user.ex:92-95`). A long malformed input fails both, which renders two `<p id="sign-in-email-error">` elements. That gives invalid HTML, an ambiguous `aria-describedby` target, and brittle `has_element?` tests.

Correct pattern: put the single id on a wrapper, or render only the first error.

```heex
<div :if={@form[:email].errors != []} id="sign-in-email-error" class="mt-2 space-y-1">
  <p :for={msg <- Enum.map(@form[:email].errors, &error_message/1)}
     class="flex items-center gap-1.5 text-sm text-red-600">
    <.icon name="hero-exclamation-circle-mini" class="size-4" /> Email {msg}
  </p>
</div>
```

### S1 (SUGGESTION): key link without a DOM id
`lib/mam_code_web/live/magic_link_live.ex:133-136`: the "Use a different email" `<.link>` has no `id`, while every other interactive element on both pages has one. Add `id="magic-link-different-email"`.

### S2 (SUGGESTION): sign-in failure reasons are discarded silently
`lib/mam_code_web/controllers/auth_controller.ex:28-38`: `failure/3` ignores `reason` for `{:magic_link, :sign_in}` and for the catch-all clause. As a result, an infrastructure error (DB down, a signing-secret misconfiguration) looks to users like "link expired" and leaves nothing in the logs. This is not Iron Law #4, because no form is involved, but it is the same "hidden error" smell. Log the error module only, never the token:

```elixir
def failure(conn, {:magic_link, :sign_in} = activity, reason) do
  Logger.info("Magic link sign-in failed: #{inspect(activity)} #{inspect(error_kind(reason))}")
  ...
```

### S3 (SUGGESTION): `Layouts.auth` vs `Layouts.app` deviation: justified, keep it, but track it
The CLAUDE.md rule "always begin with `<Layouts.app>`" exists to give pages a shared wrapper, render flash in one place, and pass `current_scope`. `Layouts.auth` meets the first two: it lives in `MamCodeWeb.Layouts` and owns `flash_group`. The `current_scope` part does not apply here: the app uses AshAuthentication `current_user`, not Phoenix scopes, and these routes are `:live_no_user`. `Layouts.app` is still the unmodified generator shell (daisyUI `btn`, Phoenix marketing links, theme toggle, `layouts.ex:36-71`). Using it would break the fixed-light design (trail learning `2026-11-04-homepage-is-a-fixed-light-editorial-prism.md`) and the "no daisyUI" rule. The deviation is therefore well-founded.

Suggestion: once `Layouts.app` is redesigned for the authenticated app, decide whether `auth` stays a separate variant or becomes an `app` attr (e.g. `variant={:auth}`), so the codebase does not end up with two drifting shells.

## Notes (not violations)

- `Layouts.auth` emits `<meta name="referrer" content="no-referrer">` inside `<body>`. Browsers honour it there, and `put_secure_browser_headers` already sends `strict-origin-when-cross-origin`, so cross-origin token leakage via Referer was already blocked. This is harmless defence in depth.
- The rate-limit context key `client_ip` (`request_magic_link.ex:65`) is set only server-side (`sign_in_live.ex:65`). Action params map to arguments, not context, so clients cannot spoof it through the form.

## Pre-existing (not introduced by this branch)

- `lib/mam_code_web/components/alert.ex:172`: a second `flash_group/1` is defined outside `layouts.ex` (generated component library).
- `lib/mam_code_web/controllers/page_html/home.html.heex:1`: calls `<Layouts.flash_group>` directly instead of through a layout wrapper (unchanged line).
- `lib/mam_code_web/components/layouts.ex:36-71`: `Layouts.app` is the stock generator shell (daisy `btn` classes, external Phoenix links).
- `lib/mam_code_web/router.ex:29-40`: an empty `:authenticated_routes` live_session holding only template comments.
- `ash_authentication_live_session` `on_mount` (library) loads the current user from the session on the disconnected mount too. This is the library's design and is shared by every live route, not new code.
