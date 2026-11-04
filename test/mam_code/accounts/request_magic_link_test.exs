defmodule MamCode.Accounts.RequestMagicLinkTest do
  use MamCode.DataCase, async: true

  # Denies log by design; keep them out of the test output.
  @moduletag :capture_log

  import ExUnit.CaptureLog
  import MamCode.Unique

  alias MamCode.Accounts.User
  alias MamCode.Accounts.User.Actions.RequestMagicLink

  # Rate-limit buckets live in a global ETS table, so every test uses its own
  # IP and email addresses instead of clearing the table.
  setup do
    %{ip: unique_ip()}
  end

  defp request(email, ip) do
    User
    |> Ash.ActionInput.for_action(:request_magic_link, %{email: email},
      context: %{private: %{ash_authentication?: true, mam_client_ip: ip}}
    )
    |> Ash.run_action()
  end

  # Calls the run module directly, to override limits through opts.
  defp run_with(email, ip, opts) do
    input =
      Ash.ActionInput.for_action(User, :request_magic_link, %{email: email},
        context: %{private: %{ash_authentication?: true}}
      )

    source_context =
      if ip,
        do: %{private: %{ash_authentication?: true, mam_client_ip: ip}},
        else: %{private: %{ash_authentication?: true}}

    context = %Ash.Resource.Actions.Implementation.Context{source_context: source_context}

    RequestMagicLink.run(input, opts, context)
  end

  test "sends one email to an existing user", %{ip: ip} do
    address = unique_email()
    Ash.Seed.seed!(User, %{email: address})

    assert :ok = request(address, ip)

    assert_received {:email, %{to: [{_, ^address}], subject: "Your sign-in link"}}
    refute_received {:email, _}
  end

  test "sends one email to an address with no account", %{ip: ip} do
    address = unique_email()

    assert :ok = request(address, ip)

    assert_received {:email, %{to: [{_, ^address}]}}
    refute_received {:email, _}
  end

  test "silently drops the 4th request for one email in the window", %{ip: ip} do
    address = unique_email()

    for _ <- 1..3 do
      assert :ok = request(address, ip)
      assert_received {:email, _}
    end

    assert :ok = request(address, ip)
    refute_received {:email, _}
  end

  test "case and whitespace variants share an email bucket", %{ip: ip} do
    address = unique_email()

    for variant <- [address, String.upcase(address), "  #{address} "] do
      assert :ok = request(variant, ip)
      assert_received {:email, _}
    end

    assert :ok = request(address, ip)
    refute_received {:email, _}
  end

  test "+tag variants share an email bucket but mail the address as typed", %{ip: ip} do
    [local, domain] = String.split(unique_email("tag"), "@")

    for tag <- ["+1", "+2", ""] do
      address = "#{local}#{tag}@#{domain}"
      assert :ok = request(address, ip)
      assert_received {:email, %{to: [{_, ^address}]}}
    end

    assert :ok = request("#{local}+3@#{domain}", ip)
    refute_received {:email, _}
  end

  test "the IP limit applies across different emails", %{ip: ip} do
    for _ <- 1..10 do
      assert :ok = request(unique_email("ip"), ip)
      assert_received {:email, _}
    end

    assert :ok = request(unique_email("ip"), ip)
    refute_received {:email, _}
  end

  test "a request denied by IP does not spend the email budget", %{ip: ip} do
    for _ <- 1..10, do: :ok = request(unique_email("fill"), ip)
    flush_emails()

    victim = unique_email("victim")
    assert :ok = request(victim, ip)
    refute_received {:email, _}

    other_ip = unique_ip()

    for _ <- 1..3 do
      assert :ok = request(victim, other_ip)
      assert_received {:email, _}
    end
  end

  describe "the global ceiling" do
    @drained [global: {0, :timer.minutes(1)}]

    test "denies a new address without sending", %{ip: ip} do
      assert :ok = run_with(unique_email("new"), ip, @drained)
      refute_received {:email, _}
    end

    test "never applies to an existing user", %{ip: ip} do
      address = unique_email()
      Ash.Seed.seed!(User, %{email: address})

      assert :ok = run_with(address, ip, @drained)
      assert_received {:email, %{to: [{_, ^address}]}}
    end
  end

  test "a deny emits rate_limited telemetry", %{ip: ip} do
    ref = make_ref()
    handler_id = {__MODULE__, ref}
    test_pid = self()

    # Handlers run in the emitting process; only forward this test's events.
    :telemetry.attach(
      handler_id,
      [:mam_code, :magic_link, :rate_limited],
      fn _event, measurements, metadata, _config ->
        if self() == test_pid, do: send(test_pid, {ref, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert :ok = run_with(unique_email("new"), ip, global: {0, :timer.minutes(1)})
    assert_received {^ref, %{count: 1}, %{bucket: :global}}
  end

  describe "without a client IP" do
    test "sends, and warns that the IP limit was skipped" do
      # The warning is logged once per window; a unique window gives this
      # test its own log gate.
      window = :timer.minutes(1) + System.unique_integer([:positive])

      log =
        capture_log(fn ->
          assert :ok = run_with(unique_email(), nil, ip: {10, window})
        end)

      assert_received {:email, _}
      assert log =~ "has no client IP"
    end

    test "requests don't share a nil IP bucket" do
      capture_log(fn ->
        for _ <- 1..11, do: assert(:ok = request(unique_email("noip"), nil))
      end)

      for _ <- 1..11, do: assert_received({:email, _})
    end
  end

  test "rejects a malformed email without sending", %{ip: ip} do
    for bad <- [
          "not-an-email",
          "a@b",
          "<a href=x>@evil.com",
          String.duplicate("a", 250) <> "@x.io",
          # Cyrillic "а" in the domain
          "mia@gmаil.com"
        ] do
      assert {:error, %Ash.Error.Invalid{}} = request(bad, ip)
    end

    refute_received {:email, _}
  end

  test "the email has a text part and does not echo the address", %{ip: ip} do
    address = unique_email()
    assert :ok = request(address, ip)

    assert_received {:email, sent}
    assert sent.html_body =~ ~r{/magic_link/[\w\-.]+}
    assert sent.text_body =~ "expires in 10 minutes"
    refute sent.html_body =~ address
  end

  defp flush_emails do
    receive do
      {:email, _} -> flush_emails()
    after
      0 -> :ok
    end
  end
end
