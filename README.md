# MamCode

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Production configuration

Sign-in is magic-link only, so the release refuses to boot without these:

| Variable | Purpose |
|---|---|
| `PHX_HOST` | Public host. Sign-in links in emails are built from it. |
| `RESEND_API_KEY` | API key for [Resend](https://resend.com), which sends the emails. |
| `MAILER_FROM` | Sender address on a domain verified in Resend. |
| `TRUSTED_PROXY_HOPS` | Required, an integer `>= 0`. The number of reverse proxies in front of the app that append to `X-Forwarded-For` (`0` when clients connect directly). The rate limiter uses it to find the client IP. If it's too low, everyone shares one bucket. If it's too high, clients can spoof their IP. |

Before going live:

- Verify the sending domain in Resend (SPF, DKIM and DMARC), ideally a `send.` subdomain.
- Turn Resend **click tracking off**. It would rewrite sign-in links through a tracking domain.
- Make the app port reachable **only through the proxy**. Otherwise a client can connect directly and send any `X-Forwarded-For` it likes.
- Turn off or trim path logging at the edge (proxy, CDN, load balancer). `/magic_link/<token>` URLs are live credentials for 10 minutes. The app already keeps them out of its own logs.
- If you add an error tracker, scrub URLs containing `/magic_link/` (and the `token` param) from its events and breadcrumbs.
- Smoke test: request a link and check that it points at `PHX_HOST`.

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
