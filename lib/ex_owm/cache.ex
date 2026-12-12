defmodule ExOwm.Cache do
  @moduledoc false
  use Nebulex.Cache, otp_app: :ex_owm, adapter: Nebulex.Adapters.Local

  @doc "Whether the cache is turned on with `config :ex_owm, cache_enabled: true`."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:ex_owm, :cache_enabled, false) not in [false, nil]
end
