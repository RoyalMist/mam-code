defmodule MamCodeWeb.MagicLinkLive do
  @moduledoc """
  Landing page for a magic link: confirms the sign-in with one click.

  The click triggers a real form POST to the AshAuthentication sign-in route,
  which consumes the token and sets the session. The `"sign_in"` event only
  flips `phx-trigger-action` and runs no action itself.

  The read-only token check runs in `start_async/3` on the connected mount, so
  a failure there can't crash this process, whose crash report would include
  the token held in its assigns. The check also rescues inside the task, so
  the task's own crash report can't carry it either. Until the check answers,
  or when it fails (`:unknown`), the page shows a neutral form that still
  works without JS.
  """

  use MamCodeWeb, :live_view

  require Logger

  alias MamCodeWeb.MagicLinkToken

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Sign in")
      |> assign(:token, token)
      |> assign(:status, :checking)
      |> assign(:identity, nil)
      |> assign(:trigger_submit, false)
      |> assign_form(%{"remember_me" => "true"})

    # The token check reads the revocation list, so only on the connected mount.
    socket =
      if connected?(socket),
        do: start_async(socket, :token_status, fn -> safe_status(token) end),
        else: socket

    {:ok, socket}
  end

  @impl true
  # Lowercased so ASCII look-alikes such as "gmaiI.com" (capital I) stand out.
  def handle_async(:token_status, {:ok, {:valid, identity}}, socket) do
    {:noreply, assign(socket, status: :valid, identity: identity && String.downcase(identity))}
  end

  def handle_async(:token_status, {:ok, status}, socket) when status in [:invalid, :unknown] do
    {:noreply, assign(socket, :status, status)}
  end

  def handle_async(:token_status, {:exit, _reason}, socket) do
    {:noreply, assign(socket, :status, :unknown)}
  end

  @impl true
  def handle_event("sign_in", %{"user" => %{} = params}, socket) do
    remember_me = if params["remember_me"] == "true", do: "true", else: "false"

    {:noreply,
     socket
     |> assign_form(%{"remember_me" => remember_me})
     |> assign(:trigger_submit, true)}
  end

  # Malformed or unknown events from a hand-crafted client are dropped.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # Deliberately broad: a crash report or exception message could include the
  # token, so only the exception module is logged. A failed check is
  # `:unknown`, not `:invalid`: the sign-in POST stays the authoritative check,
  # so the form stays usable.
  defp safe_status(token) do
    MagicLinkToken.status(token)
  rescue
    exception ->
      Logger.error("Magic link token check failed: #{inspect(exception.__struct__)}")
      :unknown
  catch
    kind, _reason ->
      Logger.error("Magic link token check failed: #{kind}")
      :unknown
  end

  defp assign_form(socket, params) do
    assign(socket, :form, to_form(params, as: "user", id: "magic-link-sign-in-form"))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <%= if @status == :invalid do %>
        <div id="magic-link-invalid" class="motion-safe:animate-fade-up">
          <span class="grid size-12 place-items-center rounded-2xl bg-amber-500/10 text-amber-600">
            <.icon name="hero-clock" class="size-6" />
          </span>
          <h1 class="mt-6 font-display text-4xl leading-[1.05] tracking-tight">
            This link has <em class="text-brand">expired</em>.
          </h1>
          <p class="mt-3 leading-relaxed text-ink-muted">
            This link has expired or was already used. Sign-in links work once and last 10 minutes.
          </p>
          <.link
            navigate={~p"/sign-in"}
            id="magic-link-request-new"
            class="mt-8 inline-flex h-12 w-full items-center justify-center gap-2 rounded-full bg-ink px-6 text-base font-semibold text-white transition hover:-translate-y-px hover:bg-[#2d2b33]"
          >
            Send a new link <.icon name="hero-arrow-right-mini" class="size-5" />
          </.link>
        </div>
      <% else %>
        <h1 class="font-display text-4xl leading-[1.05] tracking-tight sm:text-[2.75rem]">
          {if(@status == :valid, do: "Welcome to", else: "Sign in to")}
          <em class="text-brand">Mam</em>
        </h1>
        <p class="mt-3 leading-relaxed text-ink-muted">
          <%= if @status == :valid and @identity do %>
            You're signing in as <strong
              id="magic-link-identity"
              class="font-semibold text-ink break-all"
            >{@identity}</strong>.
          <% else %>
            Confirm to finish signing in.
          <% end %>
        </p>

        <.form
          for={@form}
          id="magic-link-sign-in-form"
          action={~p"/auth/user/magic_link"}
          method="post"
          phx-submit="sign_in"
          phx-trigger-action={@trigger_submit}
          class="mt-8"
        >
          <input type="hidden" name="user[token]" value={@token} />

          <label
            for="magic-link-remember-me"
            class="flex cursor-pointer items-center gap-3 rounded-xl border border-black/10 bg-paper px-4 py-3 text-sm transition hover:border-black/20"
          >
            <input type="hidden" name={@form[:remember_me].name} value="false" />
            <input
              type="checkbox"
              id="magic-link-remember-me"
              name={@form[:remember_me].name}
              value="true"
              checked={@form[:remember_me].value == "true"}
              class="size-4 cursor-pointer rounded accent-[var(--color-brand)]"
            />
            <span>
              <span class="block font-semibold text-ink">Keep me signed in</span>
              <span class="block text-ink-muted">For 30 days on this device</span>
            </span>
          </label>

          <button
            type="submit"
            id="magic-link-sign-in-button"
            phx-disable-with="Signing in…"
            class="mt-6 inline-flex h-12 w-full cursor-pointer items-center justify-center gap-2 rounded-full bg-ink px-6 text-base font-semibold text-white transition hover:-translate-y-px hover:bg-[#2d2b33] active:translate-y-0 disabled:cursor-wait disabled:opacity-70"
          >
            Sign in <.icon name="hero-arrow-right-mini" class="size-5" />
          </button>
        </.form>

        <p class="mt-6 text-center text-xs text-ink-muted">
          Not you?
          <.link
            navigate={~p"/sign-in"}
            id="magic-link-use-different-email"
            class="font-semibold text-ink underline decoration-ink/20 underline-offset-4 hover:decoration-ink"
          >Use a different email</.link>
        </p>
      <% end %>
    </Layouts.auth>
    """
  end
end
