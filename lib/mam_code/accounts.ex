defmodule MamCode.Accounts do
  use Ash.Domain, otp_app: :mam_code, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource MamCode.Accounts.Token
    resource MamCode.Accounts.User
  end
end
