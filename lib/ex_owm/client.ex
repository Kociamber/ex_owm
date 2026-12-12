defmodule ExOwm.Client do
  @moduledoc """
  Unified client for making OpenWeatherMap API requests.

  This module replaces the old Coordinator/Worker pattern with a simpler
  approach using direct function calls and `Task.Supervisor.async_stream/4`
  for batching.
  """

  require Logger

  alias ExOwm.{Api, Cache, Endpoint, Location, RequestURL}

  @default_batch_timeout 30_000

  @type endpoint ::
          unquote(Endpoint.names() |> Enum.reverse() |> Enum.reduce(&{:|, [], [&1, &2]}))

  @type options :: keyword()
  @type result :: {:ok, map() | [map()]} | {:error, term()} | {:error, term(), term()}

  @doc """
  Fetches weather data for a single location.

  ## Parameters

    * `endpoint` - The API endpoint to call (`:current_weather`, `:one_call`, etc.)
    * `location` - A `%ExOwm.Location{}` struct or location map
    * `opts` - Request options (units, lang, cnt, etc.)

  ## Returns

    * `{:ok, data}` - Successfully fetched weather data
    * `{:error, reason}` - API error (not_found, bad_request, etc.)
    * `{:error, reason, details}` - API error with response details

  Only successful results are cached. The cache key is built from the endpoint and every
  query parameter sent upstream (location, `units`, `lang`, `cnt`, `start`/`end`, ...),
  so calls that ask for different data never share a cache entry.
  """
  @spec fetch(endpoint(), Location.t() | map(), options()) :: result()
  def fetch(endpoint, location, opts \\ [])

  def fetch(endpoint, %Location{} = location, opts) do
    request = endpoint |> Endpoint.fetch!() |> RequestURL.build_request(location, opts)
    metadata = %{endpoint: endpoint, location: location}

    if cache_enabled?() do
      fetch_with_cache(endpoint, request, opts, metadata)
    else
      span(metadata, :disabled, fn -> Api.request(request, opts) end)
    end
  end

  def fetch(endpoint, location_map, opts) when is_map(location_map) do
    fetch(endpoint, Location.from_map(location_map), opts)
  end

  @doc """
  Fetches weather data for multiple locations concurrently.

  ## Parameters

    * `endpoint` - The API endpoint to call
    * `locations` - List of `%ExOwm.Location{}` structs or location maps
    * `opts` - Request options. Besides the request options, accepts:
      * `:max_concurrency` - maximum number of requests in flight for this batch
        (default: `System.schedulers_online() * 2`)
      * `:timeout` - time in milliseconds each location may take (default: `30_000`)

  ## Returns

  A list with one result per location, in the order of `locations`. A location whose
  task times out yields `{:error, {:task_exit, :timeout}}`; one whose task crashes (for
  example an invalid location map) yields `{:error, {:task_exit, reason}}` and is logged.
  Neither affects the other locations or the calling process.

  The tasks are linked to the calling process: if it exits during the batch, the tasks
  still running are killed, so they send no further requests and cache nothing.
  """
  @spec fetch_batch(endpoint(), [Location.t() | map()], options()) :: [result()]
  def fetch_batch(endpoint, locations, opts \\ []) do
    ExOwm.TaskSupervisor
    |> Task.Supervisor.async_stream(locations, &fetch_in_task(endpoint, &1, opts),
      max_concurrency: Keyword.get(opts, :max_concurrency, System.schedulers_online() * 2),
      timeout: Keyword.get(opts, :timeout, @default_batch_timeout),
      on_timeout: :kill_task
    )
    |> Enum.map(fn
      {:ok, result} -> result
      {:exit, reason} -> {:error, {:task_exit, reason}}
    end)
  end

  @doc false
  @spec endpoints() :: [endpoint()]
  defdelegate endpoints, to: Endpoint, as: :names

  # Batch tasks are linked to the caller, so a crash must not escape the task body.
  defp fetch_in_task(endpoint, location, opts) do
    fetch(endpoint, location, opts)
  catch
    kind, reason ->
      stacktrace = strip_frame_args(__STACKTRACE__)

      Logger.error(
        "ExOwm #{endpoint} batch task failed: " <> Exception.format(kind, reason, stacktrace)
      )

      {:error, {:task_exit, task_exit_reason(kind, reason, stacktrace)}}
  end

  # Frame arguments can hold the request (and its `appid` query param), so keep only arities.
  defp strip_frame_args(stacktrace) do
    Enum.map(stacktrace, fn
      {module, function, args, location} when is_list(args) ->
        {module, function, length(args), location}

      frame ->
        frame
    end)
  end

  defp task_exit_reason(:error, reason, stacktrace), do: {reason, stacktrace}
  defp task_exit_reason(:exit, reason, _stacktrace), do: reason
  defp task_exit_reason(:throw, reason, stacktrace), do: {{:nocatch, reason}, stacktrace}

  defp cache_enabled? do
    Application.get_env(:ex_owm, :cache_enabled, true)
  end

  defp fetch_with_cache(endpoint, request, opts, metadata) do
    cache_key = {endpoint, request.path, request.params}

    case Cache.get(cache_key) do
      nil ->
        span(metadata, :miss, fn ->
          request
          |> Api.request(opts)
          |> cache_success(cache_key, get_ttl(endpoint, opts))
        end)

      cached_result ->
        span(metadata, :hit, fn -> cached_result end)
    end
  end

  defp cache_success({:ok, _data} = result, cache_key, ttl) do
    Cache.put(cache_key, result, ttl: ttl)
    result
  end

  defp cache_success(error, _cache_key, _ttl), do: error

  defp span(metadata, cache_status, fun) do
    metadata = Map.put(metadata, :cache, cache_status)

    :telemetry.span([:ex_owm, :request], metadata, fn ->
      result = fun.()
      {result, Map.put(metadata, :result, result)}
    end)
  end

  defp get_ttl(endpoint, opts) do
    Keyword.get(opts, :ttl) || default_ttl(endpoint)
  end

  defp default_ttl(endpoint) do
    config_key = :"#{endpoint}_ttl"

    Application.get_env(:ex_owm, config_key) ||
      Application.get_env(:ex_owm, :default_ttl) ||
      Endpoint.fetch!(endpoint).default_ttl
  end
end
