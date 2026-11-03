defmodule MamCode.Secrets do
  @moduledoc """
  Supplies AshAuthentication secrets, such as the token signing secret, from application config.
  """

  use AshAuthentication.Secret

  def secret_for(
        [:authentication, :tokens, :signing_secret],
        MamCode.Accounts.User,
        _opts,
        _context
      ) do
    Application.fetch_env(:mam_code, :token_signing_secret)
  end
end
