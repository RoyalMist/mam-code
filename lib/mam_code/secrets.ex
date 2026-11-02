defmodule MamCode.Secrets do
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
