# Interview: Magic link sign-in (Task #1)

Source: Task Board "mam" #1 — "Let users log in with magic links"

## Coverage

| Dim   | Score | Notes |
|-------|-------|-------|
| What  | 2/2 | Sign in + sign up via emailed one-time link, no password |
| Why   | 1/2 | Passwordless onboarding; user hasn't stated the motivation explicitly |
| Scope | 2/2 | Magic-link-only confirmed; no password strategy |
| Where | 2/2 | user.ex, router.ex, auth_overrides.ex, SendMagicLinkEmail, config/runtime.exs, home.html.heex |
| How   | 2/2 | AshAuthentication magic_link + Swoosh/Resend; 10-min default lifetime |
| Edge  | 2/2 | Expired/reused token, new vs existing email, rate limiting per email + IP, no email enumeration |

Total: 11/12 (sufficient)

## Codebase findings

- `MamCode.Accounts.User` (lib/mam_code/accounts/user.ex) has **only** `magic_link` + `remember_me`
  strategies. There is no password strategy and no `hashed_password` attribute. So it's already
  magic-link-only at the resource level.
- `lib/mam_code_web/router.ex:62-78` still has leftover generator routes:
  `register_path: "/register"`, `reset_path: "/reset"`, `reset_route`, and
  `confirm_route MamCode.Accounts.User, :confirm_new_user`. None of these have a matching
  strategy on User (no password, no confirmation add-on). They're probably dead code, and
  `confirm_route` might break things.
- `log_out_everywhere` has `apply_on_password_change? true`, which does nothing without a password strategy.
- `require_interaction? true` means the link opens a "Sign in" button page (MagicSignInLive), not an
  auto-login. This guards against email scanners using up the token.
- Token lifetime isn't set, so the AshAuthentication default (10 min) applies.
- Mailer: `Swoosh.Adapters.Local` in config.exs, `mailer_from` is noreply@example.com, and
  prod.exs already sets `Swoosh.ApiClient.Req`.
- Homepage CTAs live in `lib/mam_code_web/controllers/page_html/home.html.heex`.

## Open questions

1. ~~Magic-link-only~~ → answered
2. ~~Email provider~~ → answered
3. ~~Link lifetime~~ → answered
4. ~~Rate limiting~~ → answered
5. Production domain (PHX_HOST, Resend sending domain, mailer_from)?
6. Keep `require_interaction?` (extra click) or auto-sign-in?

## Answers

1. **Magic link is the only sign-in method** (confirmed 2026-11-04). Remove the leftover `register_path`,
   `reset_path`, `reset_route`, and `confirm_route` from the router. Drop or neutralize `apply_on_password_change?`.
   The sign-in page shows a single email field.
2. **Production email provider: Resend** (confirmed 2026-11-04). Swoosh 1.29.3 already ships
   `Swoosh.Adapters.Resend`, so no new dependency is needed. Configure it in `config/runtime.exs` under `:prod`
   with `RESEND_API_KEY`, and set `mailer_from` from an env var. The production domain is still unknown:
   `PHX_HOST` falls back to example.com, and the sending domain must be verified in Resend.
3. **Link lifetime: keep the 10-minute default** (confirmed 2026-11-04). No `token_lifetime` override.
   The email copy must say the link expires in 10 minutes. The expired-link page needs a clear
   "request a new link" path.
4. **Rate limiting: yes, basic limits with Hammer + ETS** (confirmed 2026-11-04). About 3 link requests per
   email per 10 min and about 10 requests per IP per minute on the `:request_magic_link` action (NOT just a plug: see research; the request endpoint is `POST /auth/user/magic_link/request`, and the LiveView form never POSTs). When blocked, show
   the same neutral "check your inbox" response, so the limit doesn't reveal whether an email exists.
   Hammer is a new dependency. Per-node ETS is fine for a single node; revisit if the app scales out.

## Research findings (2026-11-04)

Details: research/codebase-scan.md and research/web-research.md

- The default sign-in form calls `:request_magic_link` over the LiveView socket, so rate limiting must happen at the Ash action level. A Plug only covers the no-JS / direct-POST path.
- Removing `/register` breaks the build: home.html.heex:43 and :64 link to it, and page_controller_test.exs:9-10 asserts it.
- `/confirm_new_user/:token` returns a 500 today (no confirmation strategy). `/password-reset/:token` renders blank. `/register` and `/reset` duplicate the sign-in page.
- AuthController is wrong for magic links: a no-JS link request shows "You are now signed in" and stores a nil user, and all failures say "Incorrect email or password".
- The sender uses `Mailer.deliver!` (a Resend outage crashes the page) and puts the email address into the HTML unescaped.
- Remember-me is half-wired: there's no `sign_in_with_remember_me` plug, and sign-out doesn't clear the cookie.
- Default auth UI uses dark-mode classes and an ash-hq.org banner image; AuthOverrides is currently empty.
- Keep Resend click tracking off. Consider sending asynchronously (Oban) to avoid timing-based enumeration.
- `return_error_on_invalid_magic_link_token?` is under the wrong config key (config.exs:96).

## Approaches (from research)

- **A:** Library LiveViews + AuthOverrides styling + rate limit inside the `:request_magic_link` action (wrapper run module + Hammer; IP via an `Ash.PlugHelpers.set_context` plug).
- **B:** Custom sign-in LiveView + custom magic-link landing LiveView (AshPhoenix.Form on the strategy actions) + the same action-level limit as a backstop.
- **C:** Hybrid: AuthOverrides for /sign-in, custom LiveView for /magic_link/:token.
- Sub-choice: a hand-rolled Hammer check vs. `ash_rate_limiter` (raises a 429, so it needs wrapping to stay neutral).

## Required regardless of approach

- Router cleanup (register/reset/confirm leftovers), and update the home.html.heex `/register` links and page_controller_test.
- AuthController: neutral `{:magic_link, :request}` handling; a friendly message for expired or reused links.
- Sender: `deliver` (not `deliver!`) with logging; escape the email in HTML; HTML + text bodies; 10-minute expiry note.
- Remember-me: add the `sign_in_with_remember_me` plug and clear the cookie on sign-out (or remove remember_me).
- Prod: Resend adapter, RESEND_API_KEY, mailer_from and PHX_HOST from env; click tracking off.
- Tests per task #1 item 8.

## Chosen approach

**B: custom LiveViews + action-level rate limit** (confirmed 2026-11-04).
- Own `/sign-in` LiveView (single email field) and own `/magic_link/:token` landing LiveView (keep the
  "Sign in" button interaction), both styled to the homepage (paper bg, ink, Instrument Serif, indigo accent).
- Both call the AshAuthentication strategy actions (`:request_magic_link`, `:sign_in_with_magic_link`)
  via AshPhoenix.Form / `AshAuthentication.Strategy.action`; security logic stays in the library.
- Rate limit lives in the `:request_magic_link` action (Hammer + ETS), so the library's
  HTTP endpoint is also covered. The LiveView passes the real IP from connect_info (`:peer_data`, or
  `x_headers` if behind a proxy) into the action context.
- Blocked requests return the same neutral "check your inbox" message.
- Still for the planner to settle: hand-rolled Hammer vs `ash_rate_limiter`; whether to drop the library
  `sign_in_route` / `magic_sign_in_route` entirely; remember-me wiring vs removal.

## Status

Interview + research complete. User chose **Make a plan** (2026-11-04).
