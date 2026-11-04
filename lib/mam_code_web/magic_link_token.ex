defmodule MamCodeWeb.MagicLinkToken do
  @moduledoc """
  Read-only check of a magic-link token, for UX hints on the landing page.

  It verifies the signature, expiry and revocation list exactly like the
  sign-in action does, but never consumes the token. The result is only a
  hint: the token can expire or be used between this check and the sign-in
  POST, which remains the authoritative check. Performs a database read.
  """

  alias AshAuthentication.{Info, Jwt}
  alias MamCode.Accounts.User

  @doc """
  Returns `{:valid, identity}` (the email the link was issued for, or `nil`)
  or `:invalid` for expired, used, tampered or foreign tokens.
  """
  @spec status(term()) :: {:valid, String.t() | nil} | :invalid
  def status(token) when is_binary(token) do
    expected_act = to_string(Info.strategy!(User, :magic_link).sign_in_action_name)

    case Jwt.verify(token, User) do
      {:ok, %{"act" => ^expected_act, "sub" => sub} = claims, _resource} ->
        if URI.parse(sub).path == "user",
          do: {:valid, identity(claims)},
          else: :invalid

      _ ->
        :invalid
    end
  end

  def status(_token), do: :invalid

  defp identity(%{"identity" => identity}) when is_binary(identity), do: identity
  defp identity(_claims), do: nil
end
