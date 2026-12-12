defmodule ExOwm.Application do
  @moduledoc false
  use Application

  alias ExOwm.{Cache, Endpoint}

  require Logger

  # Eviction settings applied when the host application does not configure `ExOwm.Cache`.
  # The library's own config/config.exs is not loaded when ExOwm is a dependency, so
  # without these defaults the cache would never evict entries (Nebulex treats `:ttl`
  # as a read-time check only).
  @cache_defaults [
    backend: :ets,
    gc_interval: :timer.hours(1),
    max_size: 1_000,
    allocated_memory: 20_000_000,
    gc_cleanup_min_timeout: :timer.seconds(10),
    gc_cleanup_max_timeout: :timer.minutes(10)
  ]

  def start(_type, _args) do
    warn_about_cache(Cache.enabled?())

    Supervisor.start_link(
      [{Task.Supervisor, name: ExOwm.TaskSupervisor} | cache_children()],
      strategy: :one_for_one,
      name: ExOwm.Supervisor
    )
  end

  defp cache_children do
    if Cache.enabled?(), do: [{Cache, cache_opts()}], else: []
  end

  defp cache_opts do
    Keyword.merge(@cache_defaults, Application.get_env(:ex_owm, Cache, []))
  end

  defp warn_about_cache(true) do
    Logger.warning(
      "[ex_owm] The built-in cache (cache_enabled: true) will be removed in ExOwm 3.0. " <>
        "Cache the results in your application instead."
    )
  end

  # An explicit `cache_enabled: false` ignored these settings in 2.1 as well.
  defp warn_about_cache(false) do
    ignored = Enum.filter(cache_settings(), &(Application.fetch_env(:ex_owm, &1) != :error))

    if ignored != [] and Application.fetch_env(:ex_owm, :cache_enabled) == :error do
      Logger.warning(
        "[ex_owm] The cache is off by default since ExOwm 2.2, so these :ex_owm settings " <>
          "have no effect: #{Enum.map_join(ignored, ", ", &inspect/1)}. " <>
          "Remove them, or set cache_enabled: true to turn the cache on."
      )
    end
  end

  defp cache_settings do
    [Cache, :default_ttl | Enum.map(Endpoint.names(), &:"#{&1}_ttl")]
  end
end
