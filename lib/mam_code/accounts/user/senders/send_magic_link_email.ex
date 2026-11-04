defmodule MamCode.Accounts.User.Senders.SendMagicLinkEmail do
  @moduledoc """
  Sends the magic sign-in link email.

  Delivery failures are logged (without the token) and swallowed, so the
  request action responds the same way whether or not the provider accepted
  the message.
  """

  use AshAuthentication.Sender
  use MamCodeWeb, :verified_routes

  import Swoosh.Email

  require Logger

  alias MamCode.Mailer

  @impl true
  def send(user_or_email, token, _opts) do
    email =
      case user_or_email do
        %{email: email} -> email
        email -> email
      end

    link = url(~p"/magic_link/#{token}")

    message =
      new()
      |> from(Application.fetch_env!(:mam_code, :mailer_from))
      |> to(to_string(email))
      |> subject("Your sign-in link")
      |> html_body(render_html(link))
      |> text_body(render_text(link))

    case Mailer.deliver(message) do
      {:ok, _metadata} ->
        :ok

      {:error, reason} ->
        Logger.error("Magic link email delivery failed: #{inspect(error_summary(reason))}")
        :ok
    end
  end

  defp error_summary({status, _body}) when is_integer(status), do: {:http_status, status}
  defp error_summary(%{__exception__: true} = exception), do: exception.__struct__
  defp error_summary(_reason), do: :unknown

  defp render_text(link) do
    """
    Sign in to Mam

    Open this link to sign in:
    #{link}

    This link expires in 10 minutes and can be used once.

    Didn't request this? You can ignore this email.
    """
  end

  defp render_html(link) do
    href = link |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    """
    <!doctype html>
    <html lang="en">
      <body style="margin:0;padding:0;background:#faf9f6;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#faf9f6;padding:40px 16px;">
          <tr>
            <td align="center">
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:480px;background:#ffffff;border:1px solid #ebe9e4;border-radius:16px;">
                <tr>
                  <td style="padding:40px 36px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;color:#17161a;">
                    <div style="display:inline-block;width:32px;height:32px;border-radius:8px;background:#17161a;"></div>
                    <h1 style="margin:24px 0 8px;font-family:Georgia,'Times New Roman',serif;font-weight:400;font-size:30px;line-height:1.15;letter-spacing:-0.01em;color:#17161a;">
                      Sign in to <em style="color:#6366f1;">Mam</em>
                    </h1>
                    <p style="margin:0 0 28px;font-size:15px;line-height:1.6;color:#6f6c75;">
                      Click the button below to sign in. This link expires in 10 minutes and can be used once.
                    </p>
                    <a href="#{href}" style="display:inline-block;padding:12px 24px;border-radius:999px;background:#6366f1;color:#ffffff;font-size:15px;font-weight:600;text-decoration:none;">
                      Sign in
                    </a>
                    <p style="margin:28px 0 0;font-size:13px;line-height:1.6;color:#6f6c75;">
                      Or paste this link into your browser:<br />
                      <a href="#{href}" style="color:#17161a;word-break:break-all;">#{href}</a>
                    </p>
                    <p style="margin:28px 0 0;padding-top:20px;border-top:1px solid #ebe9e4;font-size:13px;line-height:1.6;color:#6f6c75;">
                      Didn't request this? You can ignore this email.
                    </p>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
        </table>
      </body>
    </html>
    """
  end
end
