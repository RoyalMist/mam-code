defmodule MamCodeWeb.AshJsonApiRouter do
  @moduledoc """
  JSON:API router exposing Ash domains, with the OpenAPI spec served at `/open_api`.
  """

  use AshJsonApi.Router,
    domains: [],
    open_api: "/open_api"
end
