defmodule MamCode.ClientIPTest do
  use ExUnit.Case, async: true

  alias MamCode.ClientIP

  describe "resolve/3 with no trusted proxies" do
    test "uses the peer address and ignores X-Forwarded-For" do
      assert ClientIP.resolve({203, 0, 113, 7}, ["1.2.3.4"], 0) == "203.0.113.7"
    end

    test "accepts a peer given as a string" do
      assert ClientIP.resolve("203.0.113.7", [], 0) == "203.0.113.7"
    end

    test "returns nil when nothing is known" do
      assert ClientIP.resolve(nil, [], 0) == nil
      assert ClientIP.resolve("not-an-ip", [], 0) == nil
    end
  end

  describe "resolve/3 behind trusted proxies" do
    test "takes the entry appended by the trusted proxy, not the spoofed leftmost one" do
      xff = ["6.6.6.6, 198.51.100.9"]
      assert ClientIP.resolve({10, 0, 0, 1}, xff, 1) == "198.51.100.9"
    end

    test "counts entries across multiple header values" do
      xff = ["6.6.6.6", "198.51.100.9, 10.0.0.2"]
      assert ClientIP.resolve({10, 0, 0, 1}, xff, 2) == "198.51.100.9"
    end

    test "falls back to the peer when the header has fewer entries than hops" do
      assert ClientIP.resolve({203, 0, 113, 7}, [], 1) == "203.0.113.7"
    end

    test "returns nil for an unparseable trusted entry" do
      assert ClientIP.resolve({10, 0, 0, 1}, ["garbage"], 1) == nil
    end

    test "reads an IPv6 entry" do
      assert ClientIP.resolve({10, 0, 0, 1}, ["6.6.6.6, 2001:db8:1:2::9"], 1) ==
               "2001:db8:1::/56"
    end

    test "ignores empty segments when counting entries" do
      assert ClientIP.resolve({10, 0, 0, 1}, ["198.51.100.9, , 10.0.0.2,"], 2) ==
               "198.51.100.9"
    end

    test "returns nil with no peer and too few entries" do
      assert ClientIP.resolve(nil, ["198.51.100.9"], 2) == nil
    end

    test "strips ports and brackets" do
      assert ClientIP.resolve(nil, ["198.51.100.9:5678"], 1) == "198.51.100.9"
      assert ClientIP.resolve(nil, ["[2001:db8:1:2::9]:443"], 1) == "2001:db8:1::/56"
      assert ClientIP.resolve(nil, ["[2001:db8:1:2::9]"], 1) == "2001:db8:1::/56"
      assert ClientIP.resolve(nil, ["[2001:db8::9]junk"], 1) == nil
    end
  end

  describe "resolve/3 with an invalid hop count" do
    test "falls back to the peer instead of crashing" do
      ExUnit.CaptureLog.capture_log(fn ->
        assert ClientIP.resolve({203, 0, 113, 7}, ["1.2.3.4"], -1) == "203.0.113.7"
        assert ClientIP.resolve({203, 0, 113, 7}, ["1.2.3.4"], "1") == "203.0.113.7"
      end)
    end
  end

  describe "normalization" do
    test "groups IPv6 addresses by /56" do
      a = ClientIP.resolve("2001:db8:1:2:aaaa::1", [], 0)
      b = ClientIP.resolve({0x2001, 0xDB8, 1, 0xFF, 0xBBBB, 0, 0, 9}, [], 0)

      assert a == "2001:db8:1::/56"
      assert a == b
      assert ClientIP.resolve("2001:db8:1:1ff::1", [], 0) == "2001:db8:1:100::/56"
      refute a == ClientIP.resolve("2001:db8:1:100::1", [], 0)
    end

    test "maps IPv4-mapped IPv6 addresses to IPv4" do
      assert ClientIP.resolve("::ffff:192.0.2.1", [], 0) == "192.0.2.1"
      assert ClientIP.resolve({0, 0, 0, 0, 0, 0xFFFF, 0xC000, 0x0201}, [], 0) == "192.0.2.1"
    end
  end

  describe "from_connect_info/2" do
    test "reads peer data and x-forwarded-for headers" do
      peer = %{address: {127, 0, 0, 1}, port: 1, ssl_cert: nil}
      assert ClientIP.from_connect_info(peer, [{"x-forwarded-for", "1.2.3.4"}]) == "127.0.0.1"
      assert ClientIP.from_connect_info(nil, nil) == nil
    end
  end
end
