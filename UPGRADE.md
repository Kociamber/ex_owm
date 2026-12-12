# Upgrading from 2.2 to 2.3

- **Req 0.6.2 or later is required**, because versions before 0.6.1 have a vulnerability
  (CVE-2026-49755). If your application is locked to an older version, allow a newer one in
  `mix.exs` if you list Req there, and run `mix deps.update req finch`. Finch 0.22.0 can
  return `:pool_not_available` on the first requests to a host; 0.23 fixes this.
- **`:retry_delay` wins over `retry-after`.** Since Req 0.7, a `:retry_delay` in
  `:req_options` is used even if a 503 response has a `retry-after` header.
- **Long `retry-after` delays are not waited for.** A 503 that asks for more than 60 seconds
  is returned at once. `ExOwm.Error.normalize/1` gives the delay as `retry_after`. If you set
  your own `:retry` in `:req_options`, this limit does not apply.

# Upgrading from 2.1 to 2.2

**The built-in cache is off by default.** Every call is now a request to OpenWeatherMap and
counts towards your plan. No code changes are required, but check how often your
application calls ExOwm, especially if it does so on every page view.

To keep the cache as it was in 2.1:

```elixir
config :ex_owm, cache_enabled: true
```

Set it before `:ex_owm` starts. The cache process no longer runs by default, so setting it to
`true` at runtime, for example to restore it after a test, makes calls raise.

The cache will be removed in 3.0, so prefer caching the results in your application.

- If you set `cache_enabled: false`, nothing changes. You can remove it.
- The `default_ttl`, `<endpoint>_ttl` and cache size settings and the `:ttl` option have no
  effect while the cache is off. ExOwm logs a warning at start if it finds such settings
  without `cache_enabled`, or if the cache is on.
- Telemetry events carry `cache: :disabled` instead of `:hit` and `:miss`.

# Upgrading from 2.0.0 to 2.1.0

No code changes are required. Behaviour that changed:

- **Cache keys include request options.** Calls that differ only in `units`, `lang`, `cnt`,
  time ranges, `limit` and similar options used to share one cache entry, so the second
  call returned data for the first call's options. They are now cached separately, which
  can mean more API calls if you relied on that sharing.
- **Errors are no longer cached.** After a timeout, 429 or 5xx the next call goes to the API
  instead of returning the cached error for the TTL (up to 24 hours).
- **Batches no longer crash the caller.** A location that times out or raises returns
  `{:error, {:task_exit, reason}}` in its own position. Before, it terminated the calling
  process. If the caller exits during a batch, the requests still in flight are stopped
  with it, as before. `:max_concurrency` and `:timeout` can be passed to batch functions.
- **HTTP 429 is not retried.** Req used to retry it 3 times, spending more quota. 5xx and
  transport errors are still retried.
- **Telemetry is paired.** Every `[:ex_owm, :request, :start]` now has a matching `:stop`,
  including cache hits (`cache: :hit`), and `:stop` reports the same `cache` value as `:start`
  (it used to say `:miss` when the cache was disabled). Exceptions raised while sending the
  request emit `[:ex_owm, :request, :exception]`; invalid options (e.g. `units: :kelvin`)
  raise before `:start` and emit no event. If you counted `:stop` events as HTTP requests,
  count only those with `cache: :miss` or `cache: :disabled`.
- **Cache eviction defaults apply in host applications.** Without `config :ex_owm, ExOwm.Cache`,
  the cache previously never evicted entries. It now defaults to 1,000 entries, 20 MB and
  hourly garbage collection.
- **The API key is sent as `appid`**, the name used in the OpenWeatherMap documentation (was `APPID`).
- `units: :standard` and `geocode/2` / `reverse_geocode/3` work. They used to raise.

New functions: `one_call_v3/2`, `historical_v3/2`, `day_summary/2`, `weather_overview/2`
(One Call API 3.0), `forecast_30day/2`, `weather_history/2` (History API), their `*_batch/2`
variants, and `geocode_zip/2`.

## Moving off One Call API 2.5

`one_call/2` and `historical/2` keep calling One Call API 2.5, which OpenWeatherMap deprecated
in June 2024. ExOwm does not switch them to 3.0 for you, because 3.0 needs a separate
"One Call API" subscription that is billed per call, and the timemachine response is shaped
differently:

| 2.5 (deprecated) | 3.0 | Response change |
|---|---|---|
| `one_call/2` | `one_call_v3/2` | Same top-level keys (`current`, `minutely`, `hourly`, `daily`, `alerts`) |
| `historical/2` | `historical_v3/2` | Weather for the timestamp is `data` (a one-element list); no `current`/`hourly` |
| - | `day_summary/2`, `weather_overview/2` | New |

```elixir
# Before
{:ok, %{"current" => current}} = ExOwm.historical(location)

# After
{:ok, %{"data" => [current]}} = ExOwm.historical_v3(location)
```

For hourly history over a period, `weather_history/2` (History API, Professional plan and
above) is an alternative that does not use One Call.

# Upgrading to v2.0

ExOwm v2.0 is a major refactor with breaking changes. Your v1.x code will still work with deprecation warnings, but you should migrate to the new API for better performance and cleaner code.

## Quick Migration

If you just want to get rid of deprecation warnings with minimal changes, replace the old function names:

```elixir
# Old v1.x functions -> New v2.0 functions
get_current_weather     -> current_weather / current_weather_batch
get_weather             -> one_call / one_call_batch  
get_five_day_forecast   -> forecast_5day / forecast_5day_batch
get_hourly_forecast     -> forecast_hourly / forecast_hourly_batch
get_sixteen_day_forecast -> forecast_16day / forecast_16day_batch
get_historical_weather  -> historical / historical_batch
```

## Return Value Changes

Single location requests now return `{:ok, data}` instead of `[{:ok, data}]`:

```elixir
# v1.x - always returns a list
ExOwm.get_current_weather([%{city: "Warsaw"}])
# => [{:ok, data}]

# v2.0 - single location returns tuple
ExOwm.current_weather(%{city: "Warsaw"})
# => {:ok, data}

# v2.0 - batch returns list
ExOwm.current_weather_batch([%{city: "Warsaw"}])
# => [{:ok, data}]
```

Pattern matching update:

```elixir
# v1.x
case ExOwm.get_current_weather([location]) do
  [{:ok, data}] -> handle_success(data)
  [{:error, reason}] -> handle_error(reason)
end

# v2.0
case ExOwm.current_weather(location) do
  {:ok, data} -> handle_success(data)
  {:error, reason} -> handle_error(reason)
end
```

## Location Validation (Recommended)

Use `ExOwm.Location` constructors for type safety and validation:

```elixir
# Old style - maps (still works)
location = %{city: "Warsaw", country_code: "pl"}

# New style - validated constructors
location = ExOwm.Location.by_city("Warsaw", country: "pl")
location = ExOwm.Location.by_coords(52.374031, 4.88969)
location = ExOwm.Location.by_id(2759794)
location = ExOwm.Location.by_zip("94040", country: "us")
```

Benefits:

Raises `ArgumentError` immediately if coordinates are invalid (lat not in [-90, 90], lon not in [-180, 180])

Validates required fields (e.g., ZIP code requires country)

Type-safe and self-documenting

## Batch Requests

Explicit `*_batch` functions for multiple locations:

```elixir
# v1.x - implicit batch
locations = [%{city: "Warsaw"}, %{city: "London"}]
results = ExOwm.get_current_weather(locations)
# => [{:ok, data1}, {:ok, data2}]

# v2.0 - explicit batch function
locations = [
  ExOwm.Location.by_city("Warsaw"),
  ExOwm.Location.by_city("London")
]
results = ExOwm.current_weather_batch(locations)
# => [{:ok, data1}, {:ok, data2}]
```

## Error Handling

Results are `{:ok, data}`, `{:error, reason}` or `{:error, reason, details}`:

```elixir
{:ok, data}                                                  # Success
{:error, :not_found, body}                                   # HTTP 404
{:error, :bad_request, body}                                 # HTTP 400
{:error, :api_key_invalid, body}                             # HTTP 401
{:error, :unknown_api_response, %{status: s, response: r}}   # any other status (403, 429, 5xx)
{:error, %Req.TransportError{}}                              # timeout, connection refused
{:error, {:json_decode_error, reason}}                       # 200 with a non-JSON body
```

In v1.x the details of 400/401/404 errors were `{:ok, body}`; in v2.0 they are the decoded
`body` map itself.

Handle both tuple sizes, or a 3-element error raises `CaseClauseError`:

```elixir
case ExOwm.current_weather(location) do
  {:ok, data} ->
    process_weather(data)

  {:error, :not_found, details} ->
    Logger.warning("Location not found: #{inspect(details)}")

  {:error, :api_key_invalid, _} ->
    Logger.error("Invalid API key or missing subscription")

  {:error, reason, details} ->
    Logger.error("API error #{inspect(reason)}: #{inspect(details)}")

  {:error, reason} ->
    Logger.error("Request failed: #{inspect(reason)}")
end
```

## Configuration

No configuration changes needed. Same as v1.x (the key is read at call time, so
`config/runtime.exs` works too):

```elixir
config :ex_owm, api_key: System.get_env("OWM_API_KEY")

# Optional cache TTL per endpoint
config :ex_owm, :default_ttl, :timer.minutes(10)
config :ex_owm, :current_weather_ttl, :timer.minutes(5)
```

Override TTL per request:

```elixir
ExOwm.current_weather(location, ttl: :timer.minutes(1))
```

## Dependency Changes

Update your `mix.exs`:

```elixir
defp deps do
  [
    {:ex_owm, "~> 2.0"}
  ]
end
```

Run `mix deps.update ex_owm` to pull new dependencies:

HTTPoison removed, Req added (handles retries and telemetry better)

Telemetry added for observability

## New Features in v2.0

Air quality APIs:

```elixir
location = ExOwm.Location.by_coords(52.37, 4.89)

{:ok, data} = ExOwm.air_pollution(location)
{:ok, forecast} = ExOwm.air_pollution_forecast(location)

now = System.system_time(:second)
yesterday = now - 86_400
{:ok, history} = ExOwm.air_pollution_history(location, start: yesterday, end: now)
```

Geocoding APIs:

```elixir
# Name to coordinates
{:ok, locations} = ExOwm.geocode("London", limit: 5)
{:ok, [location]} = ExOwm.geocode("London,GB", limit: 1)

# Coordinates to name
{:ok, locations} = ExOwm.reverse_geocode(52.374031, 4.88969, limit: 1)
```

Telemetry integration:

```elixir
:telemetry.attach_many(
  "owm-handler",
  [
    [:ex_owm, :request, :start],
    [:ex_owm, :request, :stop]
  ],
  &MyApp.handle_owm_event/4,
  nil
)
```

## Deprecated APIs

One Call API 2.5 was deprecated by OpenWeatherMap in June 2024:

```elixir
# These still work but emit deprecation warnings
ExOwm.one_call(location)           # One Call 2.5 deprecated
ExOwm.historical(location)         # Part of One Call 2.5

# One Call API 3.0 (since 2.1, separate subscription)
ExOwm.one_call_v3(location)
ExOwm.historical_v3(location)

# Or endpoints available on the free plan
ExOwm.current_weather(location)    # Current weather only
ExOwm.forecast_5day(location)      # 5-day forecast
```

See "Moving off One Call API 2.5" near the top of this guide.

## Complete Migration Example

Before (v1.x):

```elixir
defmodule MyApp.Weather do
  def get_weather(city) do
    case ExOwm.get_current_weather([%{city: city}], units: :metric) do
      [{:ok, data}] -> 
        {:ok, extract_temp(data)}
      [{:error, reason}] -> 
        {:error, reason}
    end
  end
  
  defp extract_temp(data) do
    data["main"]["temp"]
  end
end
```

After (v2.0):

```elixir
defmodule MyApp.Weather do
  def get_weather(city) do
    location = ExOwm.Location.by_city(city)
    
    case ExOwm.current_weather(location, units: :metric) do
      {:ok, data} -> 
        {:ok, extract_temp(data)}
      {:error, reason} -> 
        {:error, reason}
    end
  end
  
  defp extract_temp(data) do
    data["main"]["temp"]
  end
end
```

## Breaking Changes Summary

Function names changed (old ones deprecated)

Single location requests return `{:ok, data}` not `[{:ok, data}]`

Batch requests require explicit `*_batch` functions

HTTPoison replaced with Req

GenServer coordinators and workers removed

`ExOwm.Supervisor` module removed

Direct GenServer calls no longer supported (use ExOwm module functions)

## Need Help?

Check the [documentation](https://hexdocs.pm/ex_owm)

See [CHANGELOG](CHANGELOG.md) for complete list of changes

Open an issue on GitHub if you encounter problems
