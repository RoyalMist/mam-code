defmodule MamCode.FailingMailAdapter do
  @moduledoc """
  Swoosh adapter that always fails, returning the `:error` from its config.
  """

  use Swoosh.Adapter

  @impl true
  def deliver(_email, config), do: {:error, Keyword.fetch!(config, :error)}
end
