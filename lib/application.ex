defmodule ExOwm.Application do
  @moduledoc false
  use Application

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
    Supervisor.start_link(
      [{Task.Supervisor, name: ExOwm.TaskSupervisor} | cache_children()],
      strategy: :one_for_one,
      name: ExOwm.Supervisor
    )
  end

  defp cache_children do
    if cache_enabled?(), do: [{ExOwm.Cache, cache_opts()}], else: []
  end

  defp cache_opts do
    Keyword.merge(@cache_defaults, Application.get_env(:ex_owm, ExOwm.Cache, []))
  end

  defp cache_enabled? do
    Application.get_env(:ex_owm, :cache_enabled, true)
  end
end
