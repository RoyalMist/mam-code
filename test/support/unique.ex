defmodule MamCode.Unique do
  @moduledoc """
  Unique test values for state shared across the suite.

  Rate-limit buckets live in a global ETS table, so tests use their own IPs
  and email addresses instead of clearing it. IPs come from the shared
  address space `100.64.0.0/10`, which nothing else in the suite uses.
  """

  @doc "A unique IPv4 address tuple in `100.64.0.0/10`."
  def unique_ip_tuple do
    n = System.unique_integer([:positive, :monotonic])
    {100, 64 + rem(div(n, 65_536), 64), rem(div(n, 256), 256), rem(n, 256)}
  end

  @doc "A unique IPv4 address string in `100.64.0.0/10`."
  def unique_ip, do: unique_ip_tuple() |> :inet.ntoa() |> to_string()

  @doc "A unique email address, prefixed with `tag`."
  def unique_email(tag \\ "user"), do: "#{tag}#{System.unique_integer([:positive])}@example.com"
end
