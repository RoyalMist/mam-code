defmodule MamCode.Accounts.User.Actions.RequestMagicLink do
  @moduledoc """
  Rate-limited `run` implementation for the `:request_magic_link` action.

  Buckets are checked in order, stopping at the first deny so a throttled IP
  cannot spend a victim's email budget:

    1. `:ip`, keyed by client IP.
    2. `:global`, a ceiling on links sent to addresses with no account
       (registrations). It caps sign-up spam, ETS growth and the email quota,
       and is skipped for existing users so draining it can't lock them out.
    3. `:email`, keyed by the address with any `+tag` removed.

  A denied request sends nothing and still returns `:ok`, so callers see the
  same response whether a link was sent, the address is unknown, or the
  request was throttled. Every deny emits
  `[:mam_code, :magic_link, :rate_limited]` telemetry with `%{bucket: bucket}`
  metadata, and is logged at most once per window per bucket.

  The client IP comes from `context.private.mam_client_ip` (set only by
  `MamCodeWeb.SignInLive`) or, on the Plug path, from the request data that
  AshAuthentication puts in the context.

  Limits come from `opts` and fall back to `config :mam_code,
  :magic_link_rate_limits`, as `{limit, window_ms}` per bucket.
  """

  use Ash.Resource.Actions.Implementation

  require Logger

  alias AshAuthentication.Strategy.MagicLink.Request
  alias MamCode.Accounts.User
  alias MamCode.ClientIP
  alias MamCode.RateLimit

  @impl true
  def run(input, opts, context) do
    limits = Keyword.merge(Application.get_env(:mam_code, :magic_link_rate_limits, []), opts)
    email = input |> Ash.ActionInput.get_argument(:email) |> normalize_email()
    ip = client_ip(context.source_context)

    with :ok <- check_ip(ip, limits),
         :ok <- check_global(email, limits),
         :ok <- check(:email, bucket_email(email), limits) do
      Request.run(input, [], context)
    else
      {:deny, bucket, window_ms} ->
        :telemetry.execute([:mam_code, :magic_link, :rate_limited], %{count: 1}, %{
          bucket: bucket
        })

        log_once(bucket, window_ms, deny_level(bucket), fn ->
          "Magic link request denied: #{bucket} rate limit reached"
        end)

        :ok
    end
  end

  defp check_ip(nil, limits) do
    {_limit, window_ms} = Keyword.get(limits, :ip, {0, :timer.minutes(1)})

    log_once(:no_client_ip, window_ms, :warning, fn ->
      "Magic link request has no client IP; skipping the IP rate limit"
    end)

    :ok
  end

  defp check_ip(ip, limits), do: check(:ip, ip, limits)

  # Both paths do the lookup, so its cost doesn't reveal whether the account exists.
  defp check_global(email, limits) do
    if existing_user?(email), do: :ok, else: check(:global, :all, limits)
  end

  defp check(bucket, key, limits) do
    case Keyword.fetch(limits, bucket) do
      {:ok, {limit, window_ms}} ->
        case RateLimit.hit({:magic_link, bucket, key}, window_ms, limit) do
          {:allow, _count} -> :ok
          {:deny, _retry_after_ms} -> {:deny, bucket, window_ms}
        end

      :error ->
        :ok
    end
  end

  # A failed lookup counts as a new address, so the global ceiling still applies.
  defp existing_user?(email) do
    User
    |> Ash.Query.for_read(:get_by_email, %{email: email},
      context: %{private: %{ash_authentication?: true}}
    )
    |> Ash.read_one()
    |> case do
      {:ok, %User{}} -> true
      _ -> false
    end
  end

  defp log_once(key, window_ms, level, message_fun) do
    case RateLimit.hit({:magic_link_log, key}, window_ms, 1) do
      {:allow, _count} -> Logger.log(level, message_fun)
      {:deny, _retry_after_ms} -> :ok
    end
  end

  defp deny_level(:global), do: :warning
  defp deny_level(_bucket), do: :info

  defp normalize_email(email), do: email |> to_string() |> String.trim() |> String.downcase()

  # "a+news@x.io" and "a@x.io" share a bucket; the address the link goes to is untouched.
  defp bucket_email(email) do
    case String.split(email, "@", parts: 2) do
      [local, domain] -> (local |> String.split("+", parts: 2) |> hd()) <> "@" <> domain
      _ -> email
    end
  end

  # LiveView path: SignInLive puts the resolved IP in the action context.
  defp client_ip(%{private: %{mam_client_ip: ip}}) when is_binary(ip), do: ip

  # Plug path: AshAuthentication's dispatcher replaces the context with request data.
  defp client_ip(%{ash_authentication_request: %{remote_ip: peer} = request}),
    do: ClientIP.resolve(peer, Map.get(request, :x_forwarded_for, []))

  defp client_ip(_source_context), do: nil
end
