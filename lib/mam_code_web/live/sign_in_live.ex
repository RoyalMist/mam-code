defmodule MamCodeWeb.SignInLive do
  @moduledoc """
  Requests a magic sign-in link by email.

  The `"validate"`, `"request"` and `"reset"` events are intentionally open to
  signed-out visitors: the route sits behind `:live_no_user`, and the
  `:request_magic_link` action enforces its own rate limits. Every outcome
  (link sent, unknown address, throttled) renders the same confirmation.
  """

  use MamCodeWeb, :live_view

  alias MamCode.Accounts.User
  alias MamCode.ClientIP

  @impl true
  def mount(_params, _session, socket) do
    client_ip =
      if connected?(socket) do
        ClientIP.from_connect_info(
          get_connect_info(socket, :peer_data),
          get_connect_info(socket, :x_headers)
        )
      end

    {:ok,
     socket
     |> assign(:page_title, "Sign in")
     |> assign(:client_ip, client_ip)
     |> assign(:sent?, false)
     |> assign_form()}
  end

  @impl true
  def handle_event("validate", %{"user" => %{} = params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.form, params, errors: false)
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("request", %{"user" => %{} = params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      :ok ->
        {:noreply, socket |> assign(:sent?, true) |> assign_form()}

      {:error, %Phoenix.HTML.Form{} = form} ->
        {:noreply, assign(socket, :form, form)}
    end
  end

  def handle_event("reset", _params, socket) do
    {:noreply, socket |> assign(:sent?, false) |> assign_form()}
  end

  # Malformed or unknown events from a hand-crafted client are dropped.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The only place the AshAuthentication policy bypass is granted for this
  # page; it is fixed to the request action and never derived from params.
  # `:mam_client_ip` is read by RequestMagicLink; this is the only place that sets it.
  defp assign_form(socket) do
    form =
      User
      |> AshPhoenix.Form.for_action(:request_magic_link,
        domain: MamCode.Accounts,
        as: "user",
        id: "sign-in-form",
        context: %{
          private: %{ash_authentication?: true, mam_client_ip: socket.assigns.client_ip}
        }
      )
      |> to_form()

    assign(socket, :form, form)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <%= if @sent? do %>
        <div id="sign-in-sent" class="motion-safe:animate-fade-up">
          <span class="grid size-12 place-items-center rounded-2xl bg-brand/10 text-brand">
            <.icon name="hero-envelope" class="size-6" />
          </span>
          <h1 class="mt-6 font-display text-4xl leading-[1.05] tracking-tight">
            Check your <em class="text-brand">inbox</em>.
          </h1>
          <p class="mt-3 leading-relaxed text-ink-muted">
            If that address can sign in, a link is on its way. It expires in 10 minutes and works once.
          </p>
          <p class="mt-3 text-sm leading-relaxed text-ink-muted">
            Requested more than one? Use the most recent email. Nothing there? Check your spam folder.
          </p>
          <button
            type="button"
            id="sign-in-reset"
            phx-click="reset"
            class="mt-8 inline-flex cursor-pointer items-center gap-1.5 text-sm font-semibold text-ink underline decoration-ink/20 underline-offset-4 transition-colors hover:decoration-ink"
          >
            <.icon name="hero-arrow-left-mini" class="size-4" /> Use a different email
          </button>
        </div>
      <% else %>
        <h1 class="font-display text-4xl leading-[1.05] tracking-tight sm:text-[2.75rem]">
          Sign in to <em class="text-brand">Mam</em>
        </h1>
        <p class="mt-3 leading-relaxed text-ink-muted">
          Enter your email and we'll send you a link to sign in. New here? The same link creates your account.
        </p>

        <%!-- action/method: before the socket connects (or without JS) the
             browser posts to the neutral no-JS request endpoint instead. --%>
        <.form
          for={@form}
          id="sign-in-form"
          action={~p"/auth/user/magic_link/request"}
          method="post"
          phx-change="validate"
          phx-submit="request"
          class="mt-8"
        >
          <label for="sign-in-email" class="block text-sm font-semibold">Email</label>
          <input
            type="email"
            id="sign-in-email"
            name={@form[:email].name}
            value={field_value(@form[:email])}
            autocomplete="email"
            maxlength="254"
            inputmode="email"
            placeholder="you@example.com"
            required
            autofocus
            phx-debounce="300"
            aria-describedby={@form[:email].errors != [] && "sign-in-email-error"}
            aria-invalid={to_string(@form[:email].errors != [])}
            class={[
              "mt-2 block h-12 w-full rounded-xl border bg-paper px-4 text-base text-ink outline-none transition",
              "placeholder:text-ink-muted/60 focus:bg-white focus:ring-4",
              if(@form[:email].errors != [],
                do: "border-red-400 focus:border-red-500 focus:ring-red-500/15",
                else: "border-black/10 focus:border-brand focus:ring-brand/15"
              )
            ]}
          />
          <div :if={@form[:email].errors != []} id="sign-in-email-error" class="mt-2 space-y-1">
            <p
              :for={
                msg <- Enum.map(@form[:email].errors, &MamCodeWeb.CoreComponents.translate_error/1)
              }
              class="flex items-center gap-1.5 text-sm text-red-600"
            >
              <.icon name="hero-exclamation-circle-mini" class="size-4" /> Email {msg}
            </p>
          </div>

          <button
            type="submit"
            id="sign-in-submit"
            phx-disable-with="Sending link…"
            class="mt-6 inline-flex h-12 w-full cursor-pointer items-center justify-center gap-2 rounded-full bg-ink px-6 text-base font-semibold text-white transition hover:-translate-y-px hover:bg-[#2d2b33] active:translate-y-0 disabled:cursor-wait disabled:opacity-70"
          >
            Email me a sign-in link <.icon name="hero-arrow-right-mini" class="size-5" />
          </button>
        </.form>

        <p class="mt-6 text-center text-xs text-ink-muted">
          No password needed. Links expire after 10 minutes.
        </p>
      <% end %>
    </Layouts.auth>
    """
  end

  defp field_value(%Phoenix.HTML.FormField{value: nil}), do: nil
  defp field_value(%Phoenix.HTML.FormField{value: value}), do: to_string(value)
end
