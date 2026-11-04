# Codebase scan: magic-link-only sign-in

Scanned 2026-11-04. Versions (mix.lock): ash 3.37.2, ash_authentication 4.15.1,
ash_authentication_phoenix (AAP) 2.17.4, ash_phoenix 2.3.26, phoenix 1.8.16, phoenix_live_view 1.2.13,
swoosh 1.29.3, req 0.7.5, plug 1.20.3, oban 2.24.2. `AAP` = `deps/ash_authentication_phoenix/lib/ash_authentication_phoenix`,
`AA` = `deps/ash_authentication/lib/ash_authentication`.

Here is the actual route table (`mix phx.routes`, browser routes only):

```
GET  /auth/user/magic_link            magic_link :accept   (only exists because require_interaction? true)
POST /auth/user/magic_link/request    magic_link :request  <- the REQUEST endpoint
POST /auth/user/magic_link            magic_link :sign_in  <- token CONSUMPTION, not the request
GET  /sign-out  SignOutLive ; DELETE /sign-out AuthController :sign_out
GET  /sign-in   SignInLive :sign_in
GET  /reset     SignInLive :reset            (leftover)
GET  /register  SignInLive :register         (leftover)
GET  /password-reset/:token   ResetLive      (leftover)
GET  /confirm_new_user/:token ConfirmLive    (leftover, crashes)
GET  /magic_link/:token       MagicSignInLive :sign_in
```

---

## 1. AshAuthentication wiring

**User (`lib/mam_code/accounts/user.ex`)**
- The extensions are `AshAuthentication` and `Ash.Policy.Authorizer` (:6-11).
- `log_out_everywhere` sets `apply_on_password_change? true` (:14-18). There's no password strategy, so this is a no-op.
- Tokens are enabled with `store_all_tokens? true` and `require_token_presence_for_authentication? true`, and the signing secret comes from `MamCode.Secrets` (:20-26).
- `magic_link` sets `identity_field :email`, `registration_enabled? true`, `require_interaction? true`, and the sender is `SendMagicLinkEmail` (:29-35). It doesn't set `token_lifetime`, so the default applies.
- `remember_me :remember_me` (:37).
- Actions:
  - `:read` (default) (:47).
  - `:get_by_subject` (:49-54).
  - `:get_by_email` uses `get_by :email` (:56-59). This is the lookup action that `Request` uses.
  - `:sign_in_with_magic_link` is a create upsert on `:unique_email` with `SignInChange` and `MaybeGenerateTokenChange` (:61-87).
  - `:request_magic_link` is a **generic action** with `argument :email, :ci_string, allow_nil? false` and `run AshAuthentication.Strategy.MagicLink.Request` (:89-95).
- Policies are a single bypass: `AshAuthentication.Checks.AshAuthenticationInteraction -> authorize_if always()` (:98-102). There are no other policies, so any non-AshAuth call to User is forbidden. That's fine.
- The only attributes are `id` and `email :ci_string` (:104-111). The identity is `unique_email` (:113-115).

**Token (`lib/mam_code/accounts/token.ex`)** is the standard token resource. It has the same AshAuthenticationInteraction bypass (:81-86). `:expunge_expired` is present (:68-71), but nothing schedules it. AshAuthentication.Supervisor is started at `application.ex:24`, and it runs the token expunger.

**Sender (`lib/mam_code/accounts/user/senders/send_magic_link_email.ex`)**
- `send/3` receives a `%User{}` when the user exists and an email string when they don't (:13-21).
- `from` is `Application.fetch_env!(:mam_code, :mailer_from)` (:24). Its value is a tuple: `{"noreply","noreply@example.com"}` (config.exs:124).
- The subject is "Your login link" (:26).
- It calls `Mailer.deliver!()` (:28). **The bang version raises.**
- The body has only an HTML part (no text part) and an interpolated `params[:email]` (not escaped) (:31-38). The link is `url(~p"/magic_link/#{token}")` (:36), which matches the `magic_sign_in_route` path.

**Request implementation (`AA/strategies/magic_link/request.ex:16-74`)**
- It looks up the user via `get_by_email`.
  - If the user is missing and registration is enabled, it mints a token and calls `sender.send(email_string, ...)`.
  - If the user exists, it calls `sender.send(user, ...)`.
- It **always returns `:ok`**, so the action itself doesn't leak whether an email exists. The token goes through `request_token_for_identity` (`AA/strategies/magic_link.ex:199-213`) with `purpose: :magic_link`, and the lifetime comes from the strategy.
- The sender is called **synchronously** inside the action.

**Router (`lib/mam_code_web/router.ex`)**
- The `:browser` pipeline ends with `load_from_session` (:9-17). **There is no `plug :sign_in_with_remember_me`.**
- `auth_routes AuthController, MamCode.Accounts.User, path: "/auth"` (:56).
- `sign_out_route` (:58-59).
- `sign_in_route` with `register_path`/`reset_path` and `on_mount: [{LiveUserAuth, :live_no_user}]`, with overrides `[AuthOverrides, Default]` and no `layout:` (:62-69).
- `reset_route` (:72-73).
- `confirm_route User, :confirm_new_user` (:76-78).
- `magic_sign_in_route(User, :magic_link, auth_routes_prefix: "/auth", overrides: ...)` (:81-84). **It has no `on_mount`**, so `:live_no_user` isn't applied.
- There's an empty `ash_authentication_live_session :authenticated_routes` (:28-39).

**AuthController (`lib/mam_code_web/controllers/auth_controller.ex`)**
- `success/4` (:5-22):
  - It reads `return_to` from the session.
  - Its message clauses for `{:confirm_new_user, :confirm}` and `{:password, :reset}` are dead.
  - The fallback message is "You are now signed in".
  - It stores the user in the session and redirects.
  - **It doesn't handle `{:magic_link, :request}` (where user is `nil`).** A no-JS POST to `/auth/user/magic_link/request` therefore flashes "You are now signed in" and calls `store_in_session(nil)`.
- `failure/3` (:24-54): the `CannotConfirmUnconfirmedUser` and `ConfirmationRequired` clauses are dead. The fallback is **"Incorrect email or password"**, followed by a redirect to `/sign-in`. That's wrong copy for expired or reused links and for request-phase errors.
- `sign_out/2` (:56-63) calls `clear_session(:mam_code)`. **It doesn't delete the remember-me cookies.**

**LiveUserAuth (`lib/mam_code_web/live_user_auth.ex`)** has `:current_user` (:12-14), `:live_user_optional` (:16-22), `:live_user_required`, which redirects to `/sign-in` (:24-30), and `:live_no_user`, which redirects to `/` (:32-38). These are standard.

**AuthOverrides (`lib/mam_code_web/auth_overrides.ex`)** overrides nothing. It's all commented examples (:16-23). Everything therefore comes from `AshAuthentication.Phoenix.Overrides.Default`:
- The Ash logo banner loads from ash-hq.org (`AAP/overrides/default.ex:111-121`).
- Classes are gray/blue with `dark:` variants (:23-24, :147-175).

### Implications
- The resource is already magic-link-only. The work is in the router, controller, overrides, sender, and config.
- Rewrite `AuthController.success/failure` with explicit activity clauses:
  - `{:magic_link, :sign_in}`: success → "Welcome", failure → "That link has expired or was already used. Request a new one." Then redirect to `/sign-in`.
  - `{:magic_link, :request}`: give success and failure **the same neutral "Check your inbox" flash**, then redirect to `/sign-in`, and never call `store_in_session(nil)`.
- Remove `apply_on_password_change? true`. It's harmless, but it's misleading. You can keep `log_out_everywhere` or drop it.
- Add `on_mount: [{MamCodeWeb.LiveUserAuth, :live_no_user}]` to `magic_sign_in_route` if signed-in users should skip the button page.
- Remember-me is half-wired. Either:
  - add `plug :sign_in_with_remember_me` after `load_from_session`, and `delete_all_remember_me_cookies(:mam_code)` in `sign_out` (see `AA/../documentation/tutorials/remember-me.md`), **or**
  - drop the `remember_me` strategy and the `MaybeGenerateTokenChange`. If you keep the strategy, MagicSignInLive renders a remember-me checkbox (`AAP/components/magic_link/form.ex`, `remember_me_field`).

## 2. Router leftovers: dead or broken

Here is what each leftover does, from the AAP source:

| Leftover | What it mounts | Behavior with no password/confirmation strategy |
|---|---|---|
| `register_path: "/register"` (router.ex:62) | `live "/register", SignInLive, :register` (`AAP/router.ex:383-385`) | The page **works but is redundant**. `SignIn` only passes `register_path`/`reset_path` and `live_action` down to the strategy components (`AAP/components/sign_in.ex:160-184`). The MagicLink component ignores them, so `/register` renders the same email form as `/sign-in`. |
| `reset_path: "/reset"` (router.ex:63) | `live "/reset", SignInLive, :reset` (`AAP/router.ex:379-381`) | Same as above: a duplicate sign-in page. |
| `reset_route` (router.ex:72-73) | `/password-reset/:token` → ResetLive (`AAP/router.ex:547-…`) | `Components.Reset` filters strategies to `Password` + `resettable` (`AAP/components/reset.ex:50-60`). The list is empty, so the page renders **blank**. It's dead. |
| `confirm_route User, :confirm_new_user` (router.ex:76-78) | `/confirm_new_user/:token` → ConfirmLive (`AAP/router.ex:667-…`) | `Components.Confirm.update` calls `Info.strategy!(resource, :confirm_new_user)` (`AAP/components/confirm.ex:48`). That **raises, so any visit returns a 500**. It's broken. |

- `sign_in_route` with no `register_path`/`reset_path` sets both to `nil` (`AAP/router.ex:328-340`) and mounts only `/sign-in`. That's safe.
- `magic_sign_in_route` (`AAP/router.ex:790-870`):
  - The default path is `"/#{strategy}"`, which is `/magic_link`. With `token_as_route_param?` (default `true`), it mounts `live "/:token", MagicSignInLive, :sign_in`.
  - `MagicSignInLive` (`AAP/magic_sign_in_live.ex:24-71`) reads the token from params and renders `Components.MagicLink.SignIn`, which shows a banner plus `MagicLink.Form`.
  - `MagicLink.Form` (`AAP/components/magic_link/form.ex`) renders a hidden `token`, a submit button, and an optional remember-me checkbox. On `phx-submit` it sets `trigger_action: true`. That causes a **real HTTP POST to `/auth/user/magic_link`** (the sign_in phase), and from there `AuthController.success/failure` runs.
  - **The token isn't checked on page load.** Expired and reused links show the button, and the error only appears after the click, through `failure/3`.
- Magic link DSL in AA 4.15.1 (`AA/strategies/magic_link/dsl.ex:21-104`):
  - `token_lifetime` defaults to `{10, :minutes}` (:33-43).
  - `require_interaction?` defaults to `false` (:50-55).
  - `single_use_token?` defaults to `true` (:72-78). The token is revoked in `SignInChange` before commit.
  - The other options are `registration_enabled?`, `request_action_name`, `lookup_action_name`, `sign_in_action_name`, `token_param_name` (`:token`), `extra_claims`, `prevent_hijacking?`, and `sender`.
  - **There are no request-action hook options.** Hooks must go on the action itself.
- Verifier (`AA/strategies/magic_link/verifier.ex:38-75`): for a generic (`:action`) request action, it only checks the argument's type and `allow_nil?` and that the lookup action has `get?`. **It doesn't check the `run` module.** That means a custom `run` that wraps `MagicLink.Request`, or an added `prepare`/`validate`, passes the verifier.
- Expired, tampered, and reused tokens all produce the same `InvalidToken` reason, "did not pass verification" (`AA/strategies/magic_link/sign_in_change.ex:26-50, 96-118`). `Actions.sign_in` wraps it in `AuthenticationFailed` (`AA/strategies/magic_link/actions.ex:~70`). **You can't tell an expired link from a reused one.** Use one message for both.

### Implications
- Delete router.ex:62-63 (`register_path`, `reset_path`), :71-73 (`reset_route`), and :75-78 (`confirm_route`).
- **`~p"/register"` is used in `home.html.heex:43` and `:64`.** If the route is removed, verified routes emit a compile warning, and `mix compile --warnings-as-errors` fails. Point both CTAs at `~p"/sign-in"`.
- Update `test/mam_code_web/controllers/page_controller_test.exs:9`, which asserts `#hero-cta[href='/register']`.

## 3. Where the rate limit goes

**How the default UI submits a request:** `AAP/components/magic_link.ex`.
- The form has `phx-submit="submit"`, `phx-target={@myself}`, and `action={auth_path(... :request)}` with `method="POST"`. `phx-trigger-action={@trigger_action}` stays `false` forever (:67, :92-103).
- `handle_event("submit")` calls **`AshPhoenix.Form.submit`**, which runs `:request_magic_link` **inside the LiveView process** (:138-170).
- The result is ignored: `:ok`, `{:ok, _}`, and `{:error, form}` (which only gets debug-logged) are all treated the same. The handler then always resets the form and `put_flash!(:info, request_flash_text)`.
- **So the JS UI never hits `POST /auth/user/magic_link/request`.** That endpoint is only reached by no-JS form posts and by bots or curl hitting it directly.

**How the Plug path works:**
- `POST /auth/user/magic_link/request` goes through `StrategyRouter`, then `Dispatcher.call` (`AA/plug/dispatcher.ex:30-66`), then `MagicLink.Plug.request` (`AA/strategies/magic_link/plug.ex:32-37`). That calls `Strategy.action(:request, params, opts)`, which runs the same Ash action.
- The Dispatcher **replaces** the Ash context with `%{ash_authentication_request: %{remote_ip: <peer_data ip>, remote_port, http_host, http_method, forwarded, x_forwarded_for}}` (`dispatcher.ex:74-90`). `Ash.PlugHelpers.set_context` overwrites rather than merges (`deps/ash/lib/ash/plug_helpers.ex:198-206`). **`remote_ip` comes from `get_peer_data`, not `conn.remote_ip`.** Behind a proxy it's the proxy's IP, and the real IP is only in the raw `x_forwarded_for` header list.

**Getting the remote IP on the LiveView path:**
- `sign_in_route`'s live_session `session:` MFA is `AshAuthentication.Phoenix.Router.generate_session/2`. It copies `Ash.PlugHelpers.get_context(conn)` into `session["context"]` (`AAP/router.ex:873-877`) when GET `/sign-in` renders.
- `SignInLive.mount` assigns `:context` from `session["context"]` (`AAP/sign_in_live.ex:45`). The context then flows `SignIn` → `MagicLink` and is deep-merged into the form's `context:` (`AAP/components/magic_link.ex:182-199`). As a result, **anything a browser-pipeline plug puts into the Ash context at GET time reaches the action's `input.context`.**
- `on_mount` can't inject it, because `mount` overwrites `:context` afterwards.
- The live socket `connect_info` has only `session` (`endpoint.ex:14-16`), with no `:peer_data` or `:x_headers`.
- The session payload is signed (inside the LV static token), so the client can't forge the IP.

**What the action can use:**
- `:request_magic_link` is a generic action. Ash 3.37 supports `prepare`/`validate` and `Ash.ActionInput.before_action/3` on generic actions (`deps/ash/lib/ash/action_input.ex:1135`), or you can wrap `run` in a custom module.
- In `run/3`, the caller's context is available as `context.source_context` (see `request.ex:45`).

### Implications
- **Put the rate limiting in the Ash action** so that one choke point covers the LV path, the no-JS POST, and direct bot POSTs. The simplest option is a custom `run` module, for example `MamCode.Accounts.User.Actions.RequestMagicLink`:
  1. Read the email argument and an IP from the context.
  2. Call Hammer for the `email:` and `ip:` buckets.
  3. When denied, **return `:ok` without sending**, and log or emit telemetry.
  4. Otherwise delegate to `AshAuthentication.Strategy.MagicLink.Request.run/3`.

  Returning `:ok` keeps the Plug path neutral too. An `{:error, _}` there would go to `failure/3` and show a different flash.
- IP source: add a small plug to `:browser`, or better a dedicated pipeline only on the sign-in scope. It would call `Ash.PlugHelpers.update_context(conn, &Map.put(&1 || %{}, :ash_authentication_request, %{remote_ip: ...}))`, mirroring the Dispatcher's key. With the same key, the action reads `context[:ash_authentication_request][:remote_ip]` on both paths.
- For the real client IP behind a proxy, either add `Plug.RewriteOn, [:x_forwarded_for]` (plug 1.20 supports it, `deps/plug/lib/plug/rewrite_on.ex:13,44`) and use `conn.remote_ip` in your plug, or parse `x_forwarded_for` in the action. The prod proxy topology is unknown.
- Optional defense in depth: a router-level Plug on `POST /auth/user/magic_link/request` only. It isn't sufficient alone, because the LV path bypasses it.
- The IP limit is captured per sign-in page render. A bot that reuses one LV socket keeps the IP it had at render time. That's fine.

## 4. Styling

- **`assets/css/app.css`:**
  - Line 1 is a Google Fonts `@import` for **Instrument Serif** (italic and regular).
  - Lines 5-15 are the `@import "tailwindcss" source(none)` block. They include `@source "../../deps/ash_authentication_phoenix"` (:8), plus cinder CSS and the daisy_ui theme (:6-7), and mishka_chelekom.css (:10).
  - **daisyUI is present:** the plugin at :22-24 and the light and dark themes at :29-97. The dark theme's primary is indigo `oklch(58% 0.233 277.117)`. The light theme's primary is orange.
  - **Landing tokens** are in `@theme` at :101-117: `--color-paper #faf9f6`, `--color-ink #17161a`, `--color-ink-muted #6f6c75`, `--color-brand oklch(58% 0.233 277.12)` (indigo), `--font-display "Instrument Serif"…`, and `--animate-eq`.
  - The `.art` gradient tile helper is at :121-132.
  - Dark mode is a data-attribute variant: `@custom-variant dark (&:where([data-theme=dark] …))` (:140).
- **`home.html.heex`:**
  - It renders `<Layouts.flash_group>` itself (:1).
  - The page wrapper is `bg-paper text-ink antialiased` (:2).
  - The logo mark is a `bg-ink` rounded square with bars (:4-9).
  - The primary pill button is `rounded-full bg-ink px-4.5 h-10 text-white transition hover:-translate-y-px hover:bg-[#2d2b33]` (:42-48, hero variant at :63-69).
  - Headings use `font-display` with tracking-tight and `<em class="text-brand">` (:56-57).
  - The secondary text color is `text-ink-muted`.
  - The CTAs at **:43 and :64 link to `/register`**.
- Trail learning `l-9a003e8b` says the homepage is a fixed-light editorial design that deliberately ignores the daisyUI theme toggle, and that brand indigo is used, not daisy primary.
- **`layouts.ex`:**
  - `Layouts.app` is still the stock generator header with Phoenix links, `btn` classes (daisy), and `theme_toggle` (:36-73).
  - `flash_group` is at :85-122.
- **`root.html.heex`:**
  - It has an inline theme script that sets `data-theme` from localStorage or the system setting (:13-40).
  - The title suffix is "· Phoenix Framework" (:9).
- The AAP LiveViews use their own layout `{AshAuthentication.Phoenix.LayoutView, :live}`. It renders only `Components.Flash`, then `@inner_content` (`AAP/templates/live.html.heex`; `deps/ash_authentication_phoenix/lib/ash_authentication_phoenix_web.ex:28-29`). Without a `layout:` option, the sign-in pages get the root layout and that layout, not `Layouts.app`.
- `html_helpers` uses `MamCodeWeb.Components.MishkaComponents` instead of CoreComponents (`lib/mam_code_web.ex:88`). `core_components.ex` still defines `flash`, `button`, and `input`.

### Implications
- The default overrides use `dark:bg-gray-900` and similar classes. The root script switches to dark when the system is dark, so the sign-in page would go dark while the homepage stays light. In AuthOverrides, set the paper/ink classes with no `dark:` variants, set `show_banner false` on `SignIn` and `MagicLink.SignIn` (removing the external ash-hq.org image), and override:
  - `SignInLive` and `MagicSignInLive` `root_class`
  - `Components.MagicLink` (`root_class`, `label_class`, `form_class`, `request_flash_text`, `disable_button_text`)
  - `Components.MagicLink.Input` and `Components.Password.Input` (the identity field is rendered via `Password.Input.identity_field`)
  - `Components.MagicLink.Form`
  - `Components.Flash`
- Alternatively, pass `layout: {MamCodeWeb.Layouts, :auth}` to `sign_in_route` and `magic_sign_in_route` for a branded shell with a logo and the Instrument Serif heading.
- Don't use daisy `btn-primary`, because it's orange in light mode. Use `bg-ink` or `text-brand`.

## 5. Mailer

- `lib/mam_code/mailer.ex:1-3` is `use Swoosh.Mailer, otp_app: :mam_code`.
- `config/config.exs:121` sets `adapter: Swoosh.Adapters.Local`. `:124` sets `mailer_from {"noreply","noreply@example.com"}`.
- `config/dev.exs:81` sets `config :swoosh, :api_client, false`. The `/dev/mailbox` preview is at router.ex:105.
- `config/test.exs:33` sets `Swoosh.Adapters.Test`, and `:36` sets `api_client false`.
- `config/prod.exs:23` sets `config :swoosh, api_client: Swoosh.ApiClient.Req`, and `:26` sets `local: false`.
- `config/runtime.exs:135-151` has only the commented Mailgun example. There's no mailer config in the `:prod` block (:43-152). `PHX_HOST` falls back to `"example.com"` (:73), and that host drives `url(~p"/magic_link/...")` in emails.
- Swoosh 1.29.3 `Swoosh.Adapters.Resend` (`deps/swoosh/lib/swoosh/adapters/resend.ex`) needs `required_config: [:api_key]` (:102). `base_url` is optional and defaults to `https://api.resend.com` (:106-110). The auth header is `Bearer api_key` (:184). Provider options include `tags`, `scheduled_at`, `idempotency_key`, and `template`. Use `Req` as the API client, which is already configured.

### Implications
- In `runtime.exs` under `:prod`, add `config :mam_code, MamCode.Mailer, adapter: Swoosh.Adapters.Resend, api_key: System.fetch_env!("RESEND_API_KEY")`, plus `config :mam_code, :mailer_from, {"Mam", System.get_env("MAILER_FROM") || raise ...}`.
- Add a `text_body` to the email, and HTML-escape the email in the body.
- The copy must say "expires in 10 minutes".

## 6. Tests

- The existing tests are `test/mam_code_web/controllers/{error_html,error_json,page_controller}_test.exs`.
- `test/support/conn_case.ex` imports `Plug.Conn`, `Phoenix.ConnTest`, and verified routes. It doesn't import `Phoenix.LiveViewTest` and has **no auth helpers**: no `register_and_log_in_user` and no `log_in_user`. The sandbox is set up through `DataCase.setup_sandbox` (:34-37).
- `test/support/data_case.ex` has the stock `errors_on` (:51-57).
- `test_helper.exs` puts the sandbox in manual mode.
- **`Swoosh.TestAssertions` isn't used anywhere.** The test adapter is configured (test.exs:33).
- The `test` alias runs `ash.setup --quiet` first (mix.exs:116). `precommit` is `compile --warnings-as-errors`, `deps.unlock --unused`, `format`, `test` (mix.exs:124).
- test.exs sets `config :ash, disable_async?: true` (:7-10), so Ash work runs inline in tests. Oban uses `testing: :manual` (:3).
- `page_controller_test.exs:9-10` asserts `/register` links and **will break** when the CTAs change.

### Implications
- Add `import Swoosh.TestAssertions` in the auth tests. Use `assert_email_sent` / `assert_no_email_sent`, and extract the token from the email body to drive the `/magic_link/:token` flow and the POST to `/auth/user/magic_link`.
- For a direct action test, call `Ash.ActionInput.for_action(User, :request_magic_link, %{email: ...}) |> Ash.run_action(context: %{private: %{ash_authentication?: true}})`. Without that context, the bypass doesn't match and policies forbid the call.
- A helper to sign a user in for tests would mint the token with `AshAuthentication.Strategy.MagicLink.request_token_for_identity/4` or `AshAuthentication.Jwt.token_for_user/1` and call `AshAuthentication.Plug.Helpers.store_in_session/2`. Put it in ConnCase.
- The Hammer ETS state is global, so rate-limit tests must use unique emails and IPs per test, or reset buckets. Use `start_supervised!` only if the limiter isn't already in the app tree.

## 7. Dependencies and supervision

- **Hammer is not present** (mix.exs:42-103, mix.lock). The latest on Hex is **7.5.1** (2026-10-27).
- Hammer 7's API: `use Hammer, backend: :ets` in a module, then add the module to the supervision tree, and call `MyLimiter.hit(key, scale_ms, limit)`, which returns `{:allow, n}` or `{:deny, retry_after_ms}`. Verify against the hexdocs for 7.5.1.
- Cache-like libs: there's no cachex, con_cache, or nebulex. `ets` 0.9.0 is in mix.lock as a **transitive** dependency of `ash` (`deps/ash/mix.exs`). Don't rely on it.
- `lib/mam_code/application.ex:10-25` starts these children: Telemetry, Repo, Oban (via `AshOban.config`), DNSCluster, PubSub, Endpoint, and `{AshAuthentication.Supervisor, otp_app: :mam_code}`. Add the Hammer limiter **before `MamCodeWeb.Endpoint`**.
- Oban is available (queue `default: 10`) and could send mail asynchronously.

### Implications
- Add `{:hammer, "~> 7.5"}` and a `MamCode.RateLimit` module (`use Hammer, backend: :ets`), and put it in children before the Endpoint.
- Per-node ETS matches the interview decision. DNSCluster is configured, so multi-node would undercount.

---

## Gotchas and risks

1. **Wrong endpoint in the interview.** `POST /auth/user/magic_link` is the token **sign-in** (consumption) endpoint. The request endpoint is `POST /auth/user/magic_link/request`, and the default LiveView UI doesn't use either. It calls the Ash action directly over the socket. A Plug-only limiter would miss nearly all real traffic.
2. **Removing `/register` breaks the build.** It's referenced by `~p"/register"` at home.html.heex:43,64 and by the page test at :9. `--warnings-as-errors` fails.
3. **`/confirm_new_user/:token` returns a 500 today** (`Info.strategy!` raises). Removing it is a fix, not just cleanup.
4. **`deliver!` raises inside the action.** Ash rescues it and re-raises it as an Ash error (`deps/ash/lib/ash/actions/action.ex:23-36`). In the LV path, `Form.submit` raises, the LiveView crashes, and the user sees "Something went wrong". On the Plug path the result is a 500. Errors from Resend (domain not verified, bad key) would break sign-in visibly and could signal differences. Use `Mailer.deliver/1` and log errors, or enqueue an Oban job with string-keyed args `%{"email" => ..., "token" => ...}`. Note that this stores the token in the `oban_jobs` table until pruning (1 day). That's acceptable for a 10-minute token, but worth knowing.
5. **Controller neutrality.** `success/4` doesn't handle `{:magic_link, :request}`, so a no-JS request flashes "You are now signed in" and calls `store_in_session(nil)`. `failure/3` says "Incorrect email or password", which is wrong for magic links and differs from the success copy. Both phases need explicit clauses.
6. **The rate limiter must return `:ok` and not send** rather than return an error. An error on the Plug path routes to `failure/3`, a different response. The LV component treats errors and `:ok` the same, but don't rely on that.
7. **Remote IP.**
   - The Dispatcher uses socket `peer_data`, not `conn.remote_ip`.
   - The LV path has no IP unless you inject it through `Ash.PlugHelpers` context before `/sign-in` renders.
   - Behind a proxy or load balancer you'll get the proxy IP unless you parse `X-Forwarded-For` or use `Plug.RewriteOn`. Only trust that header if the proxy sets it.
   - Without real IPs, one IP bucket would throttle everyone.
8. **Misplaced config key.** config.exs:96 puts `return_error_on_invalid_magic_link_token?: true` under `:mam_code, :ash_authentication`. The lib reads `Application.get_env(:ash_authentication, ...)` (`AA/strategies/magic_link/sign_in_preparation.ex:101-102`). It's a no-op, but it only affects the read-style sign-in. With `registration_enabled? true`, the create action already errors on bad tokens, so this is cosmetic. Fix or remove it.
9. **Remember-me is only half-wired.** There's no `sign_in_with_remember_me` plug in `:browser` and no cookie deletion on sign-out. The checkbox on MagicSignInLive currently does nothing useful, and it would survive sign-out if the plug were added. Decide whether to keep it.
10. **The expired-link UX is deferred.** MagicSignInLive doesn't validate the token on mount, so users click "Sign in" and only then hit `failure/3`. Put the "request a new link" CTA in that flash or redirect target. Expired and reused links are indistinguishable (same `InvalidToken` reason).
11. **Theme bleed.** AAP default classes use `dark:` variants, and the root layout switches `data-theme` from the system setting. The sign-in page goes dark while the homepage is fixed-light. Override every component class, or use a dedicated `layout:`.
12. **Email enumeration via timing.** Both the new-user and existing-user paths mint a token and send, so timing is similar. A rate-limited request returns faster without sending. That's acceptable at these limits.
13. **XSS in the email body.** The email is interpolated raw into HTML (sender :35). `:ci_string` doesn't validate format. Escape it with `Phoenix.HTML.html_escape/1`, or don't echo it. Consider an email format validation on `:request_magic_link`. A validation error is swallowed by the LV component, so it stays neutral.
14. **`PHX_HOST` defaults to example.com in prod** (runtime.exs:73), so links in emails would point to example.com if it's unset. The prod domain is still an open question (interview Q5).
