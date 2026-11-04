defmodule MamCode.RateLimit do
  @moduledoc """
  Node-local fixed-window rate limiter backed by ETS.

  Fixed windows allow up to 2x the limit in a burst straddling a window
  boundary, and counters are per node (not shared across a cluster).
  """

  use Hammer, backend: :ets
end
