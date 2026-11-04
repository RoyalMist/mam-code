# Implementation recipes: magic-link auth (Approach B)

Verified 2026-11-04 against the installed deps and the running dev app (Tidewave `project_eval`).
Versions: phoenix 1.8.16, phoenix_live_view 1.2.13, ash 3.37.2, ash_authentication (AA) 4.15.1,
ash_authentication_phoenix (AAP) 2.17.4, ash_phoenix 2.3.26, plug 1.20.3, swoosh 1.29.3.
Hammer 7.5.1 source was fetched with `mix hex.package fetch hammer 7.5.1 --unpack` (not yet a dep).

Path abbreviations:
- `AAP` = `deps/ash_authentication_phoenix/lib/ash_authentication_phoenix`
- `AA` = `deps/ash_authentication/lib/ash_authentication`
- `LV` = `deps/phoenix_live_view/lib/phoenix_live_view`

Runtime facts (from `project_eval`):
- magic_link strategy: `request_action_name: :request_magic_link`, `sign_in_action_name: :sign_in_with_magic_link`, `token_param_name: :token`, `token_lifetime: {10, :minutes}`, `single_use_token?: true`, `require_interaction?: true`, `prevent_hijacking?: true`.
- remember_me strategy: `cookie_name: :remember_me`, `sign_in_action_name: :sign_in_with_remember_me` (an auto-generated `:read` action exists), `token_lifetime: {30, :days}`.
- `Helpers.remember_me_field(strategy)` returns `:remember_me`.
- Subject name: `:user`. Domain: `MamCode.Accounts`.
- Strategy routes: `{"/user/magic_link", :accept}` (GET), `{"/user/magic_link/request", :request}` (POST), `{"/user/magic_link", :sign_in}` (POST).

---

## 1. Custom request LiveView (`:request_magic_link`, a generic action)

### What the library does

`AAP/components/magic_link.ex`:
- `blank_form/3` (:182-200) builds the form with `AshPhoenix.Form.for_action(resource, strategy.request_action_name, ...)` and these options:
  - `domain: Info.authentication_domain!(resource)`, which is `MamCode.Accounts`
  - `as: "user"` (the subject name as a string), so inputs are named `user[email]`
  - `id: "user-magic-link-request-magic-link"` (slugified)
  - `tenant:` and `transform_errors:`
  - `context: deep_merge(ctx, %{strategy: strategy, private: %{ash_authentication?: true}})`
- `handle_event("submit")` (:138-170):
  - Calls `Form.submit(form, params: params["user"])`.
  - Treats `:ok`, `{:ok, _}` and `{:error, form}` the same way: `{:error, form}` is only debug-logged.
  - Always resets the form and flashes the neutral text.

### What I verified at runtime
- `AshPhoenix.Form.submit/2` on this generic action returns **bare `:ok`** on success. The action has no `returns`, so `Ash.run_action` returns `:ok`, which passes through the `other -> other` branch (`deps/ash_phoenix/lib/ash_phoenix/form/form.ex:2298-2308`, `:2411`).
- With a blank email, `submit/2` returns `{:error, %AshPhoenix.Form{}}` with errors `[email: "is required"]`.
- **Without** `private: %{ash_authentication?: true}`, submit returns `{:error, _}` (Forbidden). The only policy on User is the `AshAuthenticationInteraction` bypass (`AA/checks/ash_authentication_interaction.ex`), so the private flag is mandatory.
- After `to_form`, the field name is `form[:email].name == "user[email]"`.

### How context reaches the run module (verified)
1. `Form.for_action(..., context: ctx)` passes `context:` into `Ash.ActionInput.for_action/4`, both at build time (`form.ex:600-650`) and again at submit time (`changeset_opts = drop_form_opts(form.opts)`, `form.ex:2203-2204`, `:2298-2308`).
2. Inspected `input.context` was `%{private: %{authorize?: true, ash_authentication?: true}, client_ip: "1.2.3.4"}` (verified).
3. `Ash.Actions.Action.run_with_lifecycle` builds the run context with `source_context: input.context` (`deps/ash/lib/ash/actions/action.ex:39-48`).
4. **So `context.source_context.client_ip` is visible inside `run/3`.**

### Recipe

```elixir
defmodule MamCodeWeb.SignInLive do
  use MamCodeWeb, :live_view

  alias AshAuthentication.Info
  alias MamCode.Accounts.User

  on_mount {MamCodeWeb.LiveUserAuth, :live_no_user} # or via the live_session on_mount

  @impl true
  def mount(_params, _session, socket) do
    client_ip = if connected?(socket), do: MamCodeWeb.ClientIP.from_socket(socket)

    {:ok,
     socket
     |> assign(:client_ip, client_ip)
     |> assign(:sent?, false)
     |> assign_form()}
  end

  @impl true
  def handle_event("validate", %{"user" => params}, socket) do
    {:noreply, assign(socket, :form, AshPhoenix.Form.validate(socket.assigns.form, params, errors: false))}
  end

  def handle_event("request", %{"user" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      :ok ->
        {:noreply, socket |> assign(:sent?, true) |> assign_form()}

      {:error, %AshPhoenix.Form{} = form} ->
        # Only input errors (blank email) should come back here. The run module returns :ok
        # for unknown emails AND for rate-limited requests, so this branch can't enumerate.
        {:noreply, assign(socket, :form, form)}
    end
  end

  defp assign_form(socket) do
    strategy = Info.strategy!(User, :magic_link)

    form =
      AshPhoenix.Form.for_action(User, strategy.request_action_name,
        domain: MamCode.Accounts,
        as: "user",
        id: "magic-link-request-form",
        context: %{
          strategy: strategy,
          private: %{ash_authentication?: true},
          client_ip: socket.assigns[:client_ip]
        }
      )
      |> to_form()

    assign(socket, :form, form)
  end
end
```

Template: `<.form for={@form} id="magic-link-request-form" phx-change="validate" phx-submit="request">` with `<.input field={@form[:email]} type="email" .../>`.
- No `action=` or `phx-trigger-action` is needed. The request runs entirely over the socket.
- Note: `Form.submit` raises an `IO.warn` if `params:` is omitted. Always pass it.

Notes:
- `:ci_string` doesn't validate the email format, so `"foo"` would register a user row the first time its link is clicked. Consider an `<.input type="email" required>` plus a server-side `~r/^[^\s@]+@[^\s@]+$/` check, either in the run module (return `:ok` silently) or as an action validation.
- If the error branch shows a generic error for non-input errors (DB down), that is acceptable. It doesn't depend on whether the email exists.

---

## 2. Client IP in a LiveView

### Endpoint (`lib/mam_code_web/endpoint.ex:14-16`)
Today the endpoint only has `connect_info: [session: @session_options]`. Change it to:

```elixir
socket "/live", Phoenix.LiveView.Socket,
  websocket: [connect_info: [:peer_data, :x_headers, session: @session_options]],
  longpoll: [connect_info: [:peer_data, :x_headers, session: @session_options]]
```

### How `get_connect_info/2` behaves (`LV.ex` → `deps/phoenix_live_view/lib/phoenix_live_view.ex:1330-1380`)
- It is only callable during `mount`. Anywhere else it raises.
- On a disconnected render, the value is read from the `Plug.Conn`.
- On a connected mount, only the keys declared in `connect_info` are present. Undeclared keys return `nil`.
- `:x_headers` contains **only headers whose name starts with `x-`** (`:1376-1380`). `fly-client-ip`, `cf-connecting-ip`, `true-client-ip` and `forwarded` are **not** included. If prod turns out to sit behind Fly or Cloudflare and you want their header, you'd have to rely on `x-forwarded-for` (both set it) or read the header in a plug and pass it through the session.
- `:peer_data` is `%{address: :inet.ip_address(), port: integer, ssl_cert: nil | binary}`.

```elixir
defmodule MamCodeWeb.ClientIP do
  @moduledoc false
  import Phoenix.LiveView, only: [get_connect_info: 2]

  # Call only from mount/3.
  def from_socket(socket) do
    peer = get_connect_info(socket, :peer_data)
    xff = for {"x-forwarded-for", v} <- get_connect_info(socket, :x_headers) || [], do: v
    MamCode.ClientIP.resolve(peer && peer.address, xff)
  end
end

defmodule MamCode.ClientIP do
  @moduledoc false
  # Pure function, shared with the Ash run module (domain layer must not depend on web).
  # trusted_proxy_hops = number of proxies in front of the app that APPEND to X-Forwarded-For.
  def resolve(peer_address, xff_values, hops \\ Application.get_env(:mam_code, :trusted_proxy_hops, 0))

  def resolve(peer, _xff, 0), do: ntoa(peer)

  def resolve(peer, xff, hops) do
    ips = xff |> Enum.flat_map(&String.split(&1, ",")) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    # Take the entry appended by the outermost trusted proxy (rightmost-minus-(hops-1)); never the leftmost (client-forgeable).
    Enum.at(ips, -hops) || ntoa(peer)
  end

  defp ntoa(nil), do: nil
  defp ntoa(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> to_string()
  defp ntoa(ip) when is_binary(ip), do: ip
end
```

Only call `from_socket` inside `if connected?(socket)`. The value is needed at submit time, which is always connected.

### Production proxy situation (unknown; there are hints)
- The `Dockerfile` runs `/app/bin/server` on plain HTTP and does `EXPOSE 4000`. Its HEALTHCHECK uses `http://localhost:4000/`.
- `config/prod.exs:13-21` has `force_ssl: [rewrite_on: [:x_forwarded_proto], ...]`. **This implies a TLS-terminating reverse proxy in front.** In prod, `peer_data` is therefore the proxy's IP. Using it would put all users in one IP bucket.
- No fly.toml, render.yaml, railway.json or Procfile was found, and `rel/` only has the generator defaults. The provider is unknown.
- **Decision for the planner:** default `trusted_proxy_hops` to `0` in dev/test. Set it from an env var in `runtime.exs` for prod, for example `TRUSTED_PROXY_HOPS=1`. Never trust the leftmost XFF entry.

### The plug path gets IP data differently
`POST /auth/user/magic_link/request` goes through `AA/plug/dispatcher.ex:75-91`, which sets this context:

```elixir
%{ash_authentication_request: %{remote_ip: "<peer ip string>", x_forwarded_for: [header values], forwarded: [...], ...}}
```

`remote_ip` there is peer data, which is the proxy IP in prod. The run module should resolve both shapes with the same `MamCode.ClientIP.resolve/2` (see §5).

---

## 3. Custom magic-link landing LiveView (the trigger-action POST)

### What the library does
`AAP/components/magic_link/form.ex`:
- `update/2` (:77-88) builds `Form.for_action(resource, :sign_in_with_magic_link, as: "user", domain:, context: %{strategy:, private: %{ash_authentication?: true}})`. That's only used for naming. The action is **not** run in the LiveView.
- The form markup (:103-139):
  - `<.form for={@form} phx-submit="submit" phx-trigger-action={@trigger_action} action={auth_path(..., :sign_in)} method="POST">`
  - `hidden_input(form, :token, value: @token)` renders `user[token]`
  - a remember-me checkbox named `user[remember_me]`
- `handle_event("submit")` (:149-158) only sets `trigger_action: true`. The browser then does a native POST.
- `auth_path/5` (`AAP/components/helpers.ex:28-53`): when `auth_routes_prefix` is set, it is `Path.join("/auth", "/user/magic_link")`. **Result: `"/auth/user/magic_link"`, POST.**

### What the server reads (`AA/strategies/magic_link/plug.ex:61-77`)
- `sign_in/2` takes `conn.params["user"]` if present, otherwise the top-level params.
- It then calls `Strategy.action(strategy, :sign_in, params, opts)`, which runs `Changeset.for_create(:sign_in_with_magic_link, params)`.
- **Param names:** `user[token]` (required) and `user[remember_me]` (boolean, so `"true"`/`"false"` cast fine).

### CSRF
- `POST /auth/...` goes through `:browser`, which includes `protect_from_forgery`.
- `<.form action=... method="post">` auto-renders `<input name="_csrf_token">` (`deps/phoenix_live_view/lib/phoenix_component.ex:2519-2531`, `:2559`), using `Plug.CSRFProtection.get_csrf_token_for(action)`.
- Inside the LiveView process the CSRF state is loaded from the session (`LV/channel.ex:1405-1407`), so the token is valid.
- Nothing extra to do. Don't pass `csrf_token={false}`.

### Verified routes
- `auth_routes` is a `forward "/auth", AshAuthentication.Phoenix.StrategyRouter` (`AAP/router.ex:212-234`).
- At runtime, `MamCodeWeb.Router.__verify_route__(["auth","user","magic_link"])` returned the forward match, **not `:error`**. So `~p"/auth/user/magic_link"` compiles with **no warning**.
- The catch: `~p"/auth/anything"` also verifies, so typos under `/auth` are not caught. Only `~p"/nope"` returns `:error`. **Pin the exact path in a test** (assert that the POST signs the user in).

### Recipe

```elixir
defmodule MamCodeWeb.MagicLinkLive do
  use MamCodeWeb, :live_view

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      socket
      |> assign(:token, token)
      |> assign(:trigger_submit, false)
      |> assign(:status, :checking)
      |> assign(:form, to_form(%{"token" => token, "remember_me" => "false"}, as: "user", id: "magic-link-sign-in-form"))

    # Pre-validation (see §4) hits the DB, so only on the connected mount.
    socket = if connected?(socket), do: assign(socket, :status, MamCodeWeb.MagicLinkToken.status(token)), else: socket
    {:ok, socket}
  end

  @impl true
  def handle_event("sign_in", %{"user" => params}, socket) do
    {:noreply,
     socket
     |> assign(:form, to_form(Map.put(params, "token", socket.assigns.token), as: "user", id: "magic-link-sign-in-form"))
     |> assign(:trigger_submit, true)}
  end
end
```

```heex
<.form
  for={@form}
  id="magic-link-sign-in-form"
  action={~p"/auth/user/magic_link"}
  method="post"
  phx-submit="sign_in"
  phx-trigger-action={@trigger_submit}
>
  <input type="hidden" name={@form[:token].name} value={@token} />
  <.input field={@form[:remember_me]} type="checkbox" label="Keep me signed in for 30 days" />
  <.button id="magic-link-sign-in-button" phx-disable-with="Signing in…">Sign in</.button>
</.form>
```

- Use `<.link navigate={~p"/sign-in"}>` for the "request a new link" path when `@status == :invalid`.
- **Note: the token comes from the path param** (`live "/magic_link/:token", MagicLinkLive`), and it must stay on that exact path, because the sender uses `url(~p"/magic_link/#{token}")`.
- The result of the POST is handled by `AuthController.success/4` or `failure/3` with activity `{:magic_link, :sign_in}`.

---

## 4. Pre-validating the token on mount without consuming it

The safe API is `AshAuthentication.Jwt.verify(token, MamCode.Accounts.User)` (`AA/jwt.ex:192-222`). For a resource it:
- checks the signature with the resource's signer;
- validates `exp`/`nbf`/`iat`, `iss`, `aud`;
- validates **`jti` against the token resource's revocation list** (`AA/jwt/config.ex:126-139` → `TokenResource.Actions.valid_jti?` → `jti_revoked?`, `AA/token_resource/actions.ex:169,255`).

It does not write anything.

Verified at runtime (inside a rolled-back transaction):
- A freshly minted magic-link token verifies to `{:ok, %{"act" => "sign_in_with_magic_link", "sub" => "user", "identity" => "probe@example.test", ...}, User}`.
- After `TokenResource.revoke(tr, token, single_use?: true)` (exactly what `SignInChange` does on use, `AA/strategies/magic_link/sign_in_change.ex:81-94`), it returns **`:error`**.
- A tampered or garbage token returns `:error`.

There is **no `"purpose"` claim** in the JWT. Purpose is only stored in the token table row. The equivalent check is the `"act"` claim plus the subject path, which mirrors `SignInChange` (`sign_in_change.ex:25-34`):

```elixir
defmodule MamCodeWeb.MagicLinkToken do
  @moduledoc false
  alias AshAuthentication.{Info, Jwt}
  alias MamCode.Accounts.User

  @spec status(String.t()) :: :valid | :invalid
  def status(token) when is_binary(token) do
    strategy = Info.strategy!(User, :magic_link)
    expected_act = to_string(strategy.sign_in_action_name)

    case Jwt.verify(token, User) do
      {:ok, %{"act" => ^expected_act, "sub" => sub}, _} ->
        if URI.parse(sub).path == "user", do: :valid, else: :invalid

      _ ->
        :invalid
    end
  end

  def status(_), do: :invalid
end
```

Caveats:
- **This is for UX only, not security.** There is a race: the link can be valid on mount and consumed or expired before the click. The POST re-verifies in `SignInChange`, and `failure/3` must still show the friendly "expired or already used" message. Keep the button visible even when status is `:valid`; for `:invalid`, show the message and the "request a new link" CTA, and optionally still render nothing to post.
- It makes **one DB read** (the revocation lookup), so call it only when `connected?/1` (Iron Law #1), or with `assign_async`.
- It can't tell "expired" from "used" either. Both return `:error`. Use one message.
- Never log the token. Don't put it in flash or assigns that end up in telemetry.
- Session JWTs signed with the same secret have no `"act"` claim, so the `act` match rejects them.
- Risk level: low. It reuses the exact verification code path the library uses. The only extra is a lookup.

---

## 5. Custom `run` module for `:request_magic_link`

Facts:
- The behaviour is `use Ash.Resource.Actions.Implementation` with callback `run(Ash.ActionInput.t(), opts :: keyword, Context.t()) :: :ok | {:ok, term} | {:ok, term, notifs} | {:error, term}` (`deps/ash/lib/ash/resource/actions/action/implementation.ex:60-70`).
- `Context` is the struct `%{actor, tenant, as_of, authorize?, domain, tracer, source_context}` (:44-58).
- `AA/strategies/magic_link/request.ex:16`:
  - `def run(input, _opts, context)`: **opts are ignored.**
  - The strategy is found with `Info.strategy_for_action!(input.resource, input.action.name)` (:17), not from opts or context.
  - **So delegating with `Request.run(input, [], context)` (or the wrapper's own opts) is correct.**
  - It returns `:ok` in all non-DB-error cases. The sender is called synchronously (:48, :66).
- The `run` value comes from the user's own DSL (`user.ex:94`). The transformer only builds a `:read` request action when none exists (`AA/strategies/magic_link/transformer.ex:37-42`, `:157-179`), so it never touches `run`. The verifier doesn't check `run` either (see codebase-scan).

```elixir
defmodule MamCode.Accounts.User.Actions.RequestMagicLink do
  @moduledoc false
  use Ash.Resource.Actions.Implementation
  require Logger

  alias AshAuthentication.Strategy.MagicLink.Request

  @impl true
  def run(input, opts, context) do
    email = input |> Ash.ActionInput.get_argument(:email) |> to_string() |> String.trim() |> String.downcase()
    ip = client_ip(context.source_context)

    email_limit = Keyword.get(opts, :per_email, 3)
    ip_limit = Keyword.get(opts, :per_ip, 10)

    with {:allow, _} <- MamCode.RateLimit.hit({:magic_link_email, email}, :timer.minutes(10), email_limit),
         {:allow, _} <- hit_ip(ip, ip_limit) do
      Request.run(input, [], context)
    else
      {:deny, _retry_ms} ->
        Logger.info("magic link request rate-limited")   # don't log the email/IP at info in prod if PII matters
        :ok                                               # neutral: identical to a successful request
    end
  end

  defp hit_ip(nil, _limit), do: {:allow, 0}
  defp hit_ip(ip, limit), do: MamCode.RateLimit.hit({:magic_link_ip, ip}, :timer.minutes(1), limit)

  # LiveView path: our own key. Plug path: the Dispatcher's request context.
  defp client_ip(%{client_ip: ip}) when is_binary(ip), do: ip

  defp client_ip(%{ash_authentication_request: %{remote_ip: peer, x_forwarded_for: xff}}),
    do: MamCode.ClientIP.resolve(peer, xff)

  defp client_ip(_), do: nil
end
```

In `user.ex:89-95`:

```elixir
action :request_magic_link do
  argument :email, :ci_string, allow_nil?: false
  run {MamCode.Accounts.User.Actions.RequestMagicLink, per_email: 3, per_ip: 10}
end
```

The bare module also works, using the defaults.

Notes:
- **Rate-check order:** check the email bucket first or the IP bucket first? Hammer FixWindow increments even on deny (`fix_window.ex:99-111`). With the `with` above, a denied email bucket doesn't consume the IP bucket. That's fine either way.
- **Timing side channel:** a blocked request returns faster than one that sends mail. If you later make sending async (Oban), both paths become fast and similar.
- **Don't bypass the context:** the LiveView must keep `private: %{ash_authentication?: true}` in the form context (see §1), or the action is Forbidden.
- **Spoofing:** a client can't forge `client_ip`. Context is server-side, and the plug path overwrites the context in `Ash.PlugHelpers.set_context`.

---

## 6. Hammer 7.5.x (latest is 7.5.1, released 2026-10-27)

Source: `/tmp/hammer751/lib/hammer.ex`, `lib/hammer/ets.ex`, `lib/hammer/ets/fix_window.ex`. Dep: `{:hammer, "~> 7.5"}`. Its runtime deps are none (igniter is optional).

```elixir
defmodule MamCode.RateLimit do
  use Hammer, backend: :ets            # algorithm: :fix_window by default; set via `use Hammer, backend: :ets, algorithm: :fix_window`
end

# application.ex children (before the Endpoint):
{MamCode.RateLimit, clean_period: :timer.minutes(1)}
```

API details:
- `child_spec/1` gives `%{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}` (`ets.ex:113-122`).
- `start_link` options (`ets.ex:168-211`):
  - `:clean_period` (ms, default 1 min)
  - `:key_older_than` (ms, default 24h)
  - `:before_clean`
  - GenServer `:debug`/`:spawn_opt`/`:hibernate_after`
  - Unknown opts log a warning.
  - `:algorithm` is compile-time, in the `use` call.
- `hit(key, scale_ms, limit)` and `hit(key, scale_ms, limit, increment)` return **`{:allow, count} | {:deny, retry_after_ms}`** (`hammer.ex:34,43`; `fix_window.ex:99-111`). Keys can be any term with ETS.
- Optional functions generated for FixWindow: `inc/2,3`, `set/3`, `get/2`, `expires_at/2` (`ets.ex:136-164`).
- **There is no delete/reset function.**

Resetting in tests:
- The ETS table is `:named_table, :public` and named after the module (`fix_window.ex:78-86`). So `:ets.delete_all_objects(MamCode.RateLimit)` works.
- **But it is global state shared across async tests.** It is safer to:
  - (a) use unique emails per test (`"u#{System.unique_integer([:positive])}@example.com"`), and
  - (b) give each test a unique client IP. Use `Plug.Test.put_peer_data(conn, %{address: {10, 0, 0, n}, port: 1, ssl_cert: nil})`. Peer data survives `recycle/1` (`deps/phoenix/lib/phoenix/test/conn_test.ex:476-483`), and in LiveViewTest `connect_info` *is* the conn (`LV/test/live_view_test.ex:400`), so `get_connect_info(:peer_data)` reads it. Note that `x-forwarded-for` headers are **not** copied on recycle.
- **Otherwise every test shares the `127.0.0.1` IP bucket.** More than 10 requests per minute across the suite would be silently blocked, and `assert_email_sent` would flake.
- Alternative: read the limits from app env, with high limits in `config/test.exs`, and use explicit low limits only in the rate-limit test.
- For a dedicated rate-limit test, `MamCode.RateLimit.set({:magic_link_email, email}, :timer.minutes(10), 3)` pre-fills a bucket.

---

## 7. Remember-me wiring

- **Plug:** `sign_in_with_remember_me(conn, opts)` (`AAP/plug.ex:22-28`) is already imported by `use AshAuthentication.Phoenix.Router` (`AAP/router.ex:105-111`). There is no name clash with the router's `import AshAuthentication.Plug.Helpers`. In `:browser`, place it **before** `load_from_session`:
  ```elixir
  plug :sign_in_with_remember_me
  plug :load_from_session
  ```
  It skips if the session already has `user_token`. Otherwise it reads the `remember_me` cookie, runs `:sign_in_with_remember_me`, and calls `store_in_session` (`AA/plug/helpers.ex:83-115`). An invalid cookie gets deleted (`AA/strategies/remember_me/plug/helpers.ex:78-81`).
- **Param:** `user[remember_me]` on the sign-in POST. It maps to the `:remember_me` boolean argument (`user.ex:69-72`). `MaybeGenerateTokenChange` only acts when the argument is truthy (`AA/strategies/remember_me/maybe_generate_token_change.ex`).
- **Setting the cookie is automatic. AuthController doesn't need any code.** `Dispatcher.call` pipes the result through `maybe_put_remember_me_cookies(return_to)` *before* `handle_success` (`AA/plug/dispatcher.ex:38-41`). It calls the controller's `put_remember_me_cookie/3`, which by default delegates to `RememberMe.Plug.Helpers.put_remember_me_cookie` (`AAP/controller.ex:231-247`).
  - The default cookie options are `http_only: true, secure: true, same_site: "Lax"` and `max_age` of 30 days (`remember_me/plug/helpers.ex:87-106`).
  - `secure: true` means Safari on `http://localhost` drops it. Chrome and Firefox treat localhost as secure.
  - The tutorial suggests overriding `put_remember_me_cookie/3` in AuthController with `secure: Mix.env() != :dev` (`deps/ash_authentication/documentation/tutorials/remember-me.md:198-215`). Prefer a config flag over `Mix.env()` at runtime.
- **Sign-out:** **already handled.** `AuthController.sign_out` calls `clear_session(conn, :mam_code)`, which is `AshAuthentication.Phoenix.Controller.clear_session/2` (`AAP/controller.ex:273-279`). It calls:
  - `RememberMe.Plug.Helpers.delete_all_remember_me_cookies(otp_app)`, which **revokes** the token and deletes the cookie (`remember_me/plug/helpers.ex:140-167`);
  - `revoke_bearer_tokens` and `revoke_session_tokens`;
  - `Plug.Conn.clear_session`.

  **This contradicts codebase-scan/interview ("sign-out doesn't clear the cookie").** Only the plug is missing.
- The function names, for the record:
  - `delete_all_remember_me_cookies/2`
  - `delete_remember_me_cookie/2`
  - `put_remember_me_cookie/3`

---

## 8. AuthController session handling

- **`store_in_session/2` already renews the session id** with `Conn.configure_session(conn, renew: true)` before writing the token (`AA/plug/helpers.ex:14-42`). Renewing keeps the session contents (`return_to`, flash).
- **Don't add `clear_session` or `configure_session(renew: true)` on success.** Clearing would drop `return_to`/flash for no benefit. Calling `clear_session/2` here would also *revoke* tokens.
- `store_in_session(conn, nil)` is a no-op (`helpers.ex:44`). So the current `{:magic_link, :request}` bug only shows the wrong flash ("You are now signed in"). It doesn't store a nil user. Still add an explicit clause.
- The session key is `"user_token"` (`helpers.ex:488`, `require_token_presence_for_authentication? true`).
- Suggested shape:

```elixir
def success(conn, {:magic_link, :request}, _user, _token) do
  conn |> put_flash(:info, @check_inbox) |> redirect(to: ~p"/sign-in")
end

def success(conn, _activity, user, _token) do
  return_to = get_session(conn, :return_to) || ~p"/"

  conn
  |> delete_session(:return_to)
  |> store_in_session(user)          # renews session id
  |> assign(:current_user, user)
  |> put_flash(:info, "Welcome!")
  |> redirect(to: return_to)
end

def failure(conn, {:magic_link, :request}, _reason),
  do: conn |> put_flash(:info, @check_inbox) |> redirect(to: ~p"/sign-in")

def failure(conn, {:magic_link, :sign_in}, _reason),
  do: conn |> put_flash(:error, "That link has expired or was already used. Request a new one.") |> redirect(to: ~p"/sign-in")

def failure(conn, _activity, _reason),
  do: conn |> put_flash(:error, "Something went wrong. Please try again.") |> redirect(to: ~p"/sign-in")
```

- **Open redirect:** `return_to` only ever comes from the server-side session. Nothing in the app writes it from params today. Keep it that way, or validate that it starts with `/` and not `//`.

---

## 9. Tests: driving the whole flow in LiveViewTest

Facts:
- `Swoosh.Adapters.Test` sends `{:email, email}` to `self()` **and every pid in `$callers`** (`deps/swoosh/lib/swoosh/adapters/test.ex`). The LiveView channel process sets `$callers` to the test pid (`LV/channel.ex:1297`).
- `render_submit/1` is synchronous, so `assert_email_sent`/`assert_received` (no wait) works right after it.
- The Ecto sandbox allowance also flows via `$callers`.
- `follow_trigger_action(form, conn)` serializes the form's DOM (hidden inputs included) merged with the values given to `form/3`. It then dispatches the form's `method`/`action` (`LV/test/live_view_test.ex:2007-2019`).
- `Phoenix.ConnTest` skips CSRF (`conn_test.ex:153`).

```elixir
defmodule MamCodeWeb.MagicLinkFlowTest do
  use MamCodeWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  setup %{conn: conn} do
    n = System.unique_integer([:positive])
    conn = Plug.Test.put_peer_data(conn, %{address: {10, 0, div(n, 250) |> rem(250), rem(n, 250)}, port: 1, ssl_cert: nil})
    %{conn: conn, email: "user#{n}@example.com"}
  end

  test "request → email → landing → POST signs the user in", %{conn: conn, email: email} do
    {:ok, lv, _html} = live(conn, ~p"/sign-in")

    lv |> form("#magic-link-request-form", user: %{email: email}) |> render_submit()
    assert has_element?(lv, "#magic-link-sent")   # neutral confirmation element

    assert_received {:email, sent}
    assert sent.to == [{"", email}]
    [_, token] = Regex.run(~r{/magic_link/([^"<\s]+)}, sent.html_body)

    {:ok, lv, _html} = live(conn, ~p"/magic_link/#{token}")
    form = form(lv, "#magic-link-sign-in-form", user: %{remember_me: "true"})
    render_submit(form)
    conn = follow_trigger_action(form, conn)

    assert conn.method == "POST"
    assert conn.request_path == "/auth/user/magic_link"
    assert redirected_to(conn) == ~p"/"
    assert get_session(conn, "user_token")
    assert conn.resp_cookies["remember_me"]          # only when remember_me checked

    # Reuse of the same link fails (single_use_token?)
    {:ok, lv2, _} = live(recycle(conn) |> Plug.Conn.delete_req_header("cookie"), ~p"/magic_link/#{token}")
    assert has_element?(lv2, "#magic-link-invalid")  # from the §4 pre-validation
  end

  test "unknown and rate-limited emails get the same neutral response", %{conn: conn, email: email} do
    {:ok, lv, _} = live(conn, ~p"/sign-in")
    for _ <- 1..4, do: lv |> form("#magic-link-request-form", user: %{email: email}) |> render_submit()
    assert has_element?(lv, "#magic-link-sent")
    # 3 emails delivered, 4th silently dropped
    for _ <- 1..3, do: assert_received({:email, _})
    refute_received {:email, _}
  end
end
```

Notes:
- For the reuse check, a simpler approach is a fresh `build_conn()` (no session), which avoids `:live_no_user` redirecting the signed-in user to `/`. Or POST directly: `post(build_conn(), ~p"/auth/user/magic_link", user: %{token: token})`, then assert the flash/redirect to `/sign-in`.
- Plug-path coverage (no JS): `post(conn, ~p"/auth/user/magic_link/request", user: %{email: email})` then `assert redirected_to(conn) == ~p"/sign-in"` and `assert_received {:email, _}`. The plug path runs in the test process.
- If sending later moves to Oban: `config/test.exs:3` has `testing: :manual`. Use `Oban.Testing` `assert_enqueued`/`perform_job` instead of `assert_received`.
- The sender currently uses `Mailer.deliver!`. In test, the adapter always returns `{:ok, _}`, so that's fine.

---

## Corrections to earlier research / design

1. **Sign-out already clears and revokes remember-me cookies** through `clear_session/2` (`AAP/controller.ex:273-279`). Only `plug :sign_in_with_remember_me` is missing.
2. **The remember-me cookie is set automatically by the Dispatcher.** AuthController needs no remember-me code. The default cookie is `secure: true`, which is a dev gotcha in Safari.
3. **`store_in_session` already renews the session.** `store_in_session(nil)` is a no-op. The `{:magic_link, :request}` issue is only the wrong flash.
4. **`:x_headers` only contains `x-*` headers.** Prod is clearly behind a TLS proxy (`force_ssl rewrite_on: [:x_forwarded_proto]` with plain HTTP on 4000). A trust policy (`TRUSTED_PROXY_HOPS`) is required, or the IP limit collapses to one shared bucket. The same applies on the plug path, where the Dispatcher's `remote_ip` is the proxy IP.
5. **`~p"/auth/..."` never warns,** because the forward matches everything under `/auth`. Add a test that pins `/auth/user/magic_link`.
6. **Tests share `127.0.0.1` in Hammer's global ETS bucket.** Use per-test peer data or make the limits configurable.
7. **The JWT has no `purpose` claim.** Validate `act == "sign_in_with_magic_link"` plus `sub` path `"user"` with `Jwt.verify/2`, which already checks revocation.
