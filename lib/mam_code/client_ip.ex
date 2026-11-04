defmodule MamCode.ClientIP do
  @moduledoc """
  Resolves the client IP used for rate limiting.

  `:trusted_proxy_hops` is the number of reverse proxies in front of the app
  that append to `X-Forwarded-For`. With `0` the socket peer is used and the
  header is ignored. With `n`, the nth entry from the right is used; entries
  further left are client-controlled and never trusted. Any other value is
  treated as `0` (with a warning); prod validates it at boot.

  Entries may carry a port (`1.2.3.4:5678`, `[2001:db8::1]:443`) or brackets,
  which are stripped before parsing. IPv4-mapped IPv6 addresses are reported
  as IPv4, and other IPv6 addresses are truncated to their /56 prefix, since
  a single customer is commonly delegated a whole /56. Returns `nil` when no
  address can be determined.
  """

  import Bitwise

  require Logger

  alias MamCode.RateLimit

  @type peer :: :inet.ip_address() | String.t() | nil

  @spec resolve(peer(), [String.t()], term()) :: String.t() | nil
  def resolve(peer, forwarded_for, hops \\ trusted_proxy_hops())

  def resolve(peer, _forwarded_for, 0), do: normalize(peer)

  def resolve(peer, forwarded_for, hops) when is_integer(hops) and hops > 0 do
    entries =
      forwarded_for
      |> List.wrap()
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    if length(entries) >= hops do
      entries |> Enum.at(-hops) |> normalize()
    else
      normalize(peer)
    end
  end

  def resolve(peer, forwarded_for, _invalid_hops) do
    case RateLimit.hit({:client_ip_log, :invalid_hops}, :timer.hours(1), 1) do
      {:allow, _count} ->
        Logger.warning(":trusted_proxy_hops must be an integer >= 0; using 0")

      {:deny, _retry_after_ms} ->
        :ok
    end

    resolve(peer, forwarded_for, 0)
  end

  @doc """
  Resolves the IP from LiveView `:peer_data` and `:x_headers` connect info.
  """
  @spec from_connect_info(map() | nil, [{String.t(), String.t()}] | nil) :: String.t() | nil
  def from_connect_info(peer_data, x_headers) do
    peer = if is_map(peer_data), do: peer_data[:address]
    forwarded_for = for {"x-forwarded-for", value} <- x_headers || [], do: value

    resolve(peer, forwarded_for)
  end

  defp trusted_proxy_hops, do: Application.get_env(:mam_code, :trusted_proxy_hops, 0)

  defp normalize(nil), do: nil

  defp normalize(ip) when is_binary(ip) do
    case ip |> strip_port() |> String.to_charlist() |> :inet.parse_strict_address() do
      {:ok, address} -> normalize(address)
      {:error, _} -> nil
    end
  end

  defp normalize({_, _, _, _} = ipv4), do: ntoa(ipv4)

  defp normalize({0, 0, 0, 0, 0, 0xFFFF, hi, lo}),
    do: ntoa({hi >>> 8, hi &&& 0xFF, lo >>> 8, lo &&& 0xFF})

  defp normalize({a, b, c, d, _, _, _, _}), do: ntoa({a, b, c, d &&& 0xFF00, 0, 0, 0, 0}) <> "/56"

  defp normalize(_), do: nil

  # "[v6]" or "[v6]:port"
  defp strip_port("[" <> rest) do
    case String.split(rest, "]", parts: 2) do
      [address, ""] -> address
      [address, ":" <> _port] -> address
      _ -> rest
    end
  end

  # "v4:port"; a bare IPv6 address has more than one colon and is left alone.
  defp strip_port(ip) do
    case String.split(ip, ":") do
      [address, _port] -> address
      _ -> ip
    end
  end

  defp ntoa(address), do: address |> :inet.ntoa() |> to_string()
end
