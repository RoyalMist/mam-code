defmodule MamCode.Accounts.User.Senders.SendMagicLinkEmailTest do
  # Swaps the global Mailer config, so it cannot run alongside other tests.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias MamCode.Accounts.User.Senders.SendMagicLinkEmail

  @token "tok-SECRET-#{System.unique_integer([:positive])}"

  setup do
    original = Application.get_env(:mam_code, MamCode.Mailer)
    on_exit(fn -> Application.put_env(:mam_code, MamCode.Mailer, original) end)
  end

  for {label, error} <- [
        http: {503, "upstream rejected #{@token}"},
        exception: %RuntimeError{message: "boom #{@token}"}
      ] do
    test "a #{label} delivery failure returns :ok and keeps the token out of the log" do
      Application.put_env(:mam_code, MamCode.Mailer,
        adapter: MamCode.FailingMailAdapter,
        error: unquote(Macro.escape(error))
      )

      log =
        capture_log(fn ->
          assert :ok = SendMagicLinkEmail.send("mia@example.com", @token, [])
        end)

      assert log =~ "delivery failed"
      refute log =~ @token
      refute log =~ "mia@example.com"
    end
  end
end
