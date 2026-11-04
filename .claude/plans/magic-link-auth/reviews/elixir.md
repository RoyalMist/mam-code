# Elixir review: magic-link-auth (feat/magic-link-auth vs main)

Reviewer: elixir-reviewer (read-only). Scope: new and changed code. I did not re-open the decisions recorded in scratchpad.md: hand-rolled Hammer, synchronous Mailer, Layouts.auth, removed library routes.

**Verdict: no BLOCKERs.** The core flows are correct, and I checked them against deps source:

- `RequestMagicLink.run/3`: `context.source_context` is `input.context` (`ash/lib/ash/actions/action.ex:46`). `Request.run/3` ignores its opts (`magic_link/request.ex:16`). The Plug dispatcher puts `remote_ip` (a string) and `x_forwarded_for` (a list) under `:ash_authentication_request` (`plug/dispatcher.ex:78-88`). Both `client_ip/1` clauses match those shapes.
- `string_length` and `match` support `Ash.ActionInput` and stringify `Ash.CiString` (`validation/match.ex:54,150`, `validation/string_length.ex:73,91`).
- Hammer `hit(key, scale_ms, limit)` is called with the arguments in the right order. The child spec is fine.
- `MagicLinkToken.status/1` makes the same `act` and `sub` checks as `SignInChange` (`sign_in_change.ex:26-35`). Revocation is checked through the `jti` validator (`jwt/config.ex:51-53,129-132`).
- The deleted `ash_authentication: [return_error_on_invalid_magic_link_token?: true]` was under `config :mam_code`, so it never took effect. The library reads `:ash_authentication` (`sign_in_preparation.ex:102`), and only in the read preparation, not in our create action. Removing it is safe.
- The `phx-trigger-action` form in MagicLinkLive is correct. Re-assigning `remember_me` in `"sign_in"` stops the re-render from re-checking a box the user unchecked before the native POST.

---

## WARNING

### W1. The sign-in form has no `action`, so a submit before connect or without JS is a GET that puts the email in the URL
`lib/mam_code_web/live/sign_in_live.ex:108-114`

- **Problem:** `<.form phx-submit="request">` sets neither `action` nor `method`. Before the LiveView socket connects (slow network, a quick Enter keypress) or with JS disabled, the browser does a native `GET /sign-in?user[email]=...`. The page reloads with an empty form, no link is requested, and the address ends up in the browser history, proxy and access logs, and the `Referer` header. The no-JS endpoint exists and is tested (`auth_controller_test.exs:8-21`), and `AuthController.success/4` handles it ("Reached by no-JS form posts", `auth_controller.ex:7`), but nothing in the UI ever posts to it. That comment is currently untrue.
- **Why it matters:** the email leaks into URLs and logs, and slow connections lose the submission without any message. MagicLinkLive already does this correctly.
- **Fix:** add `action={~p"/auth/user/magic_link/request"} method="post"` to the form. `phx-submit` still takes over once connected, `.form` adds `_csrf_token` automatically, and the param name `user` already matches.

### W2. Two errors can produce duplicate `id="sign-in-email-error"` elements, and there is no `maxlength`
`lib/mam_code_web/live/sign_in_live.ex:138-144`, and `:127` (`aria-describedby`)

- **Problem:** `:for` puts the fixed id on every error `<p>`. An input over 254 characters that also fails the regex gets two errors and therefore two elements with the same id. LiveViewTest treats duplicate ids as errors, and `aria-describedby` then points at an ambiguous id.
- **Why it matters:** the DOM is invalid, screen readers may read the wrong error, and a future test could fail.
- **Fix:** wrap the errors in one container with that id, or render only the first error. Also add `maxlength="254"` to the input so the browser enforces the server limit.

### W3. A global-limit denial logs at `:warning` on every request, which floods the logs under attack
`lib/mam_code/accounts/user/actions/request_magic_link.ex:34-36` and `:44-47`

- **Problem:** once the global bucket is full, every further request logs a warning. Under a distributed flood that is hundreds of lines a minute, and the global ceiling is exactly what such a flood hits. `check(:ip, nil, _)` behaves the same way: if the proxy or connect_info is misconfigured, every request warns.
- **Why it matters:** the logs become noisy and costly, and the real signal gets buried.
- **Fix:** log the global denial only on the first deny of each window. Either check `retry_after`, or emit `:telemetry` and alert on it. Alternatively, lower these to `:info` and keep one warning per window.

---

## SUGGESTION

### S1. `ClientIP` has three small edge cases
`lib/mam_code/client_ip.ex`

- **`:22-24`:** `resolve/3` only has clauses for `0` and positive integers. `TRUSTED_PROXY_HOPS=-1` passes `String.to_integer` in `config/runtime.exs` and then raises `FunctionClauseError` on every sign-in request, not at boot. Fix: validate `>= 0` in `runtime.exs` so it fails at boot.
- **`:32-33`, `:54-58`:** if the trusted hop's XFF entry includes a port (`1.2.3.4:5678`, `[2001:db8::1]:443`, which Azure and some load balancers append), `normalize/1` returns `nil` and the IP bucket is silently skipped (with W3's warning on every request). Fix: strip a trailing `:port` or the brackets, or fall back to the socket peer instead of `nil`.
- **`:44`:** `peer_data[:address]` uses Access on a map, which is fine. `Map.get/2` would match the rest of the module.

### S2. The email bucket can be bypassed with plus-addressing
`lib/mam_code/accounts/user/actions/request_magic_link.ex:62`

`a+1@x`, `a+2@x` and so on land in the same inbox but use separate email buckets. Only the IP limit (10 per minute) and the global limit stop someone from mailbombing a victim. Fix (optional): key the email bucket on the local part with `+tag` stripped. Only the bucket key changes; the address the email goes to stays the same.

### S3. Error message interpolation is hand-rolled instead of using `translate_error/1`
`lib/mam_code_web/live/sign_in_live.ex:167-171`

`CoreComponents.translate_error/1` (`core_components.ex:481`) already does this, with Gettext and pluralization. Use it, or use `<.input field={@form[:email]} class=...>` with fully custom classes as CLAUDE.md asks. Skip this if the plain `<input>` was chosen deliberately for the custom styling, but the duplicated error rendering is what causes W2.

### S4. In the sender, the private `html_body/1` and `text_body/1` reuse names imported from `Swoosh.Email`
`lib/mam_code/accounts/user/senders/send_magic_link_email.ex:34-35`

`|> html_body(html_body(link))` compiles because the arities differ, but it is easy to misread. Fix: rename them to `render_html/1` and `render_text/1`.

### S5. The `<meta name="referrer">` sits inside `<body>`
`lib/mam_code_web/components/layouts.ex` (the `auth/1` component)

Browsers honor it, but it is non-conforming HTML, and LiveView navigation keeps it in place. `put_secure_browser_headers` already sends `referrer-policy: strict-origin-when-cross-origin`, so cross-origin requests never get the path anyway. A cleaner option: a small plug, or a `put_resp_header("referrer-policy", "no-referrer")` on the `/magic_link` route. It could sit next to the deferred `cache-control: no-store`.

### S6. MagicLinkLive briefly shows the sign-in form for invalid tokens
`lib/mam_code_web/live/magic_link_live.ex:20,60`

`:checking` renders the same branch as `:valid`, so an expired link shows "Welcome to Mam" plus the form until the socket connects. This is a reasonable trade-off, since it keeps no-JS sign-in working. A softer option is to render the form in the dead render but dim it or hide its heading copy while `:checking` (for example with a `phx-connected` class).

### S7. Small copy and robustness points

- `auth_controller.ex:19`: the flash says "Welcome back!", but this flow also creates new accounts (`registration_enabled? true`), so first-time users see it too. Consider "You're signed in."
- `sign_in_live.ex:35,40`: `handle_event("validate" | "request", %{"user" => params}, ...)` crashes the LV process on a crafted payload without `"user"`. That is harmless (it reconnects), but a fallback clause returning `{:noreply, socket}` is tidier.
- `request_magic_link.ex:64-71`: these comments describe durable facts and are fine. The word "replaces" in the Plug-path comment is slightly off, since `Ash.PlugHelpers.set_context/2` sets the context and does not replace it. Consider "provides request data under `:ash_authentication_request`".

---

## Pre-existing (not analyzed)

- `lib/mam_code_web/router.ex:29-40`: an empty `:authenticated_routes` live_session that only contains generator comments.
- `lib/mam_code_web/live_user_auth.ex:24-30`: `:live_user_required` never stores `:return_to`, so `AuthController.safe_return_to/1` always resolves to `/`. It is harmless defense in depth (Phoenix's `redirect/2` already rejects unsafe local URLs, `phoenix/controller.ex:507-517`).
