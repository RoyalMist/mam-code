# Iron Law review: magic-link-hardening

Scope: the uncommitted `feat/magic-link-auth` working tree. Covers the hardening changes in the LiveViews, token check, controller, router, `Layouts.auth`, the User resource, the sender, ClientIP, the RequestMagicLink action and `config/runtime.exs`, plus comment style in the magic-link tests.
Reviewer role: iron-law-judge (read-only). Date: 2026-11-04.

**Verdict: 1 BLOCKER (Iron Law #14, a one-line test comment), 0 WARNINGs, 4 SUGGESTIONs, 2 NOTED deviations.** All prior findings (W1, S1, S2) are fixed. Prior S3 (`Layouts.auth`) is a documented deviation and is listed as NOTED.

The plan's "Iron Law check" section is accurate, with one exception. It says "OTP #11: no new processes", but `start_async` spawns a short-lived task process on every connected mount. That process is justified (see #11 below). Only the plan wording is off (S2).

## Per-law results

| # | Law | Result | Evidence |
|---|-----|--------|----------|
| 1 | No DB in disconnected mount | PASS | `magic_link_live.ex:32-36`: `start_async(:token_status, ...)` runs only under `connected?(socket)`. The disconnected mount only assigns the token, `:checking` and a `to_form` map. `MagicLinkToken.status/1` (JWT verify plus the revocation read) is reached only from that task. `sign_in_live.ex:18-24`: connect info is read only when connected. `assign_form/1` (`:60-74`) builds an `AshPhoenix.Form` without a query. `existing_user?` (`request_magic_link.ex:92-102`) runs only from the `"request"` event, which is always connected. |
| 2 | Streams for lists >100 | N/A | No collections. |
| 3 | `connected?` before subscribe | N/A | No PubSub. |
| 4 | Explicit changeset/form error match | PASS | `sign_in_live.ex:45` matches `{:error, %Phoenix.HTML.Form{} = form}`. That is the right struct for a `to_form`'d AshPhoenix form (scratchpad). Any other shape raises `CaseClauseError` instead of being swallowed. `handle_async` matches `{:ok, {:valid, _}}`, `{:ok, :invalid}` and `{:exit, _}` exhaustively for what `safe_status/1` can return. |
| 5 | No `:float` for money | N/A | |
| 6 | Pin values in queries | PASS / N/A | No `Ecto.Query`. `existing_user?` passes `%{email: email}` as an action argument. |
| 7 | has_many / belongs_to loading | N/A | |
| 8 | No `String.to_atom(user_input)` | PASS | None. `runtime.exs` uses `Integer.parse` on an operator env var. `client_ip.ex:74` uses only `String.to_charlist` for `:inet.parse_strict_address`. |
| 9 | Authorize every `handle_event` | PASS | `SignInLive` `validate`/`request`/`reset` and `MagicLinkLive` `sign_in` are pre-auth by design: they sit in the `:unauthenticated_routes` live_session with `:live_no_user` (`router.ex:74-78`), as documented in the moduledoc. The new catch-alls (`sign_in_live.ex:55`, `magic_link_live.ex:65`) return `{:noreply, socket}` unchanged, so they grant nothing and act on nothing. Malformed payloads (e.g. `%{"user" => "x"}`) now fall through to them instead of crashing the process with the token in its assigns. The AshAuthentication bypass and `mam_client_ip` context are set only server-side (`sign_in_live.ex:67-69`), and never from params. `"sign_in"` only flips `phx-trigger-action`. The library POST stays the authoritative token check. |
| 10 | No `raw/1` with untrusted content | PASS | No `raw/1`. `{@identity}` (`magic_link_live.ex:118`) is HEEx-escaped. The email HTML escapes the link before interpolating it (`send_magic_link_email.ex`, `render_html/1`). The text body is plain text. |
| 11 | No process without a runtime reason | PASS (see S2) | `start_async` (`magic_link_live.ex:35`) gives two runtime benefits. Concurrency: the DB-backed check doesn't block the connected render, which shows a working neutral form meanwhile. Fault isolation: a crash or timeout in the check yields `{:exit, _}` instead of killing the LV whose assigns hold the token. Both are covered by the plan and moduledoc. No new long-lived processes: the log gate (`log_once/4`) and the invalid-hops warning gate (`client_ip.ex:47`) reuse the existing `MamCode.RateLimit` Hammer table. |
| 12 | Mix task rules | N/A | |
| 13 | Capture locale before spawning | PASS | The async task runs `MagicLinkToken.status/1` plus `Logger`. It uses no Gettext or CLDR, and the results are atoms or a raw email string, with no translated text. Error messages are translated in the LV process (`translate_error/1` at render time). |
| 14 | Comments aren't commit messages | **BLOCKER** | One violation (B1). Every other comment in the changed lib/config/test code states a durable fact or footgun. The checked lines are `sign_in_live.ex:54,57-59,111-112`, `magic_link_live.ex:32,64,67-69`, `auth_controller.ex:9-11,19,27,63,70`, `router.ex:21-22,73`, `user.ex` (homoglyph line), `request_magic_link.ex:73,91,116,124,127`, `client_ip.ex:89,98`, `runtime.exs` (PHX_HOST, Resend, TRUSTED_PROXY_HOPS), `endpoint.ex:63`, `config.exs:97,100`, the tests `sign_in_live_test.exs:20`, `magic_link_live_test.exs:12-14`, `request_magic_link_test.exs:10-11,24,145,163-164,191`, `send_magic_link_email_test.exs:2` and `magic_link_logging_test.exs:2`. `request_magic_link.ex:127` ("dispatcher replaces the context") describes library behaviour, not history, so it is fine. No issue or review ids (P1-T4, D1, W1, ...) appear in code. |
| Ash | Data access via Ash actions, not Repo | PASS (see S3) | `existing_user?` goes through `Ash.Query.for_read(:get_by_email, ...)` plus `Ash.read_one/1` with the AshAuthentication bypass context. The token check uses `AshAuthentication.Jwt.verify/2`. The request goes through `AshPhoenix.Form.for_action(:request_magic_link)`. There is no `Repo` in the new code. |
| P1.8 | Layouts / flash_group / icon / script / class lists / ids | PASS with NOTED deviations | `flash_group` is called only inside `layouts.ex` (`auth/1`). `<.icon>` is used throughout. There is no inline `<script>`. The multi-value class uses list syntax (`sign_in_live.ex:137-144`). Every key element has a unique id: `sign-in-form`, `sign-in-email`, `sign-in-email-error` (now on the wrapper), `sign-in-submit`, `sign-in-reset`, `magic-link-sign-in-form`, `magic-link-remember-me`, `magic-link-sign-in-button`, `magic-link-request-new`, `magic-link-use-different-email`, `magic-link-identity`, `auth-home-link`. |

## Violations

### B1 (BLOCKER, Iron Law #14): a test comment narrates history
`test/mam_code_web/controllers/magic_link_logging_test.exs:38`

```elixir
        # Ignored now; before the catch-all this crashed with the token in assigns.
        render_hook(lv, "sign_in", %{"user" => "x"})
```

"Ignored now" and "before the catch-all this crashed" describe the change, not the code. That reasoning belongs in the commit message. The fix is a one-liner. State the durable fact the line tests:

```elixir
        # A malformed event must be dropped without crashing (the LV holds the token).
        render_hook(lv, "sign_in", %{"user" => "x"})
```

## Suggestions

### S1: wrap the inline `if` in parens
`lib/mam_code_web/live/magic_link_live.ex:111`

```heex
{if @status == :valid, do: "Welcome to", else: "Sign in to"} <em class="text-brand">Mam</em>
```

The CLAUDE.md HEEx guideline says to "always wrap `if`'s inside `{...}` expressions with parens". It compiles as is, but for consistency use `{if(@status == :valid, do: "Welcome to", else: "Sign in to")}`.

### S2: correct the plan's OTP #11 wording
`.claude/plans/magic-link-hardening/plan.md` ("Iron Law check") says "OTP #11: no new processes", but `start_async` is a new (short-lived, LV-owned) process per connected mount. It is justified by concurrency (non-blocking render) and fault isolation. Reword it to something like "one LV-owned `start_async` task for the token check (non-blocking, crash-isolated); no new long-lived processes." The two layers of protection are intentional: `safe_status/1` stops the exception message (which could carry the token) from reaching a crash report, and the async boundary keeps timeouts and kills from killing the LV.

### S3: optional domain code interface for the existing-user lookup
`lib/mam_code/accounts/user/actions/request_magic_link.ex:92-102` builds the query inline. `MamCode.Accounts` defines no code interfaces. A `define :get_user_by_email, action: :get_by_email, args: [:email]` would follow the "prefer domain code interfaces" guidance. This is low priority: the call already goes through an Ash action, not `Repo`.

### S4: the fail-open lookup is documented, but nothing observes it
`request_magic_link.ex:98-101` treats any `{:error, _}` from `get_by_email` as "new address". That is a deliberate, commented fail-safe: the global ceiling still applies. It is not Iron Law #4 (no form). But a DB outage would silently push existing users into the global bucket. Consider a `log_once(:lookup_failed, ...)` warning with the error module only, to match the logging style elsewhere.

## NOTED (deliberate, documented deviations)

- **N1: `Layouts.auth` instead of `Layouts.app`** (`sign_in_live.ex:79`, `magic_link_live.ex:89`). Recorded in `.claude/plans/magic-link-auth/scratchpad.md` (Decisions): `Layouts.app` is the stock generator shell (daisy `btn`, theme toggle), and the site is fixed-light editorial. `flash_group` stays in `layouts.ex`. The `current_scope` concern doesn't apply: the app uses AshAuthentication `current_user`, and these routes are `:live_no_user`. The earlier advice still stands: revisit once `Layouts.app` is redesigned. **PERSISTENT** (prior S3), accepted.
- **N2: hand-styled `<input>` instead of `<.input>`** (`sign_in_live.ex:123-145`; hidden token, remember-me hidden and checkbox at `magic_link_live.ex:133,139-147`). Recorded in `.claude/plans/magic-link-auth/plan.md:99` and `reviews/requirements.md:65`: the imported `<.input>` is Mishka's themed field. The duplicated error rendering that caused prior W1 is gone: errors now go through `CoreComponents.translate_error/1` inside one `id="sign-in-email-error"` wrapper.

## Prior findings status (`.claude/plans/magic-link-auth/reviews/iron-laws.md`)

| Prior | Status | Evidence |
|-------|--------|----------|
| W1: duplicate `sign-in-email-error` id | FIXED | `sign_in_live.ex:146`: the id is on a single wrapper `<div>`, and the `<p>` elements per error carry no id. |
| S1: "Use a different email" link without an id | FIXED | `magic_link_live.ex:168` `id="magic-link-use-different-email"`. |
| S2: sign-in failure reasons discarded | FIXED | `auth_controller.ex:26-46` logs `error_modules(reason)` (module names only, never the token) for request (`:info`), sign_in and the catch-all (`:warning`). |
| S3: `Layouts.auth` deviation | PERSISTENT, NOTED | See N1. |
| Note: `<meta name="referrer">` in `<body>` | RESOLVED | `Layouts.auth` no longer emits it. `router.ex:23-27` `put_magic_link_headers/2` now sends `referrer-policy: no-referrer` and `cache-control: no-store` on `/magic_link/*` (and this also covers the deferred no-store item). |

## Pre-existing (not introduced by this branch)

- `lib/mam_code_web/router.ex:40-51`: an empty `:authenticated_routes` live_session holding only generator comments.
- `ash_authentication_live_session`'s `on_mount` (library) loads `current_user` from the session on the disconnected mount too. This is the library's design for every live route.
- `lib/mam_code_web/components/alert.ex`: a second `flash_group/1` outside `layouts.ex` (Mishka component library).
