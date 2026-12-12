# ExOwm

[![Hex Version](https://img.shields.io/hexpm/v/ex_owm.svg)](https://hex.pm/packages/ex_owm)
[![Hex Docs](https://img.shields.io/badge/docs-hexpm-blue.svg)](https://hexdocs.pm/ex_owm/)
[![License](https://img.shields.io/hexpm/l/ex_owm.svg)](https://github.com/kociamber/ex_owm/blob/main/LICENSE.md)
[![Total Download](https://img.shields.io/hexpm/dt/ex_owm.svg)](https://hex.pm/packages/ex_owm)
[![Last Updated](https://img.shields.io/github/last-commit/kociamber/ex_owm.svg)](https://github.com/kociamber/ex_owm/commits/main)

**Modern, fast [OpenWeatherMap](http://openweathermap.org/technology) API client for Elixir applications.**

## Features

Clean, intuitive API with validated location types

Batch functions that run requests concurrently, one HTTP call per location

Smart caching with configurable TTL per endpoint

Telemetry integration for production observability

Modern dependencies (Req, Nebulex)

Comprehensive error handling with detailed feedback

## Installation

Add ExOwm as a dependency to your `mix.exs` file:

```elixir
defp deps() do
  [
    {:ex_owm, "~> 2.1"}
  ]
end
```

## Upgrading from 1.x?

See [UPGRADE.md](UPGRADE.md) for a comprehensive migration guide. The v1.x API still works with deprecation warnings.

## Configuration

To use OWM APIs, you need to [register](https://home.openweathermap.org/users/sign_up) for an account (free plan is available) and obtain an API key.

The API key is read at call time, so it can come from `config/runtime.exs`:

```elixir
# config/runtime.exs
config :ex_owm, api_key: System.fetch_env!("OWM_API_KEY")
```

Optional settings:

```elixir
# Disable caching (enabled by default; set before the application starts, see below)
config :ex_owm, :cache_enabled, false

# Cache TTL: one default for every endpoint, or per endpoint (`:<endpoint>_ttl`)
config :ex_owm, :default_ttl, :timer.minutes(10)
config :ex_owm, :current_weather_ttl, :timer.minutes(5)

# Cache size and eviction (Nebulex local adapter options). Defaults:
# gc_interval 1h, max_size 1_000, allocated_memory 20 MB, backend :ets
config :ex_owm, ExOwm.Cache, max_size: 10_000

# Extra Req options for every request (timeouts, retries, proxies, test stubs)
config :ex_owm, :req_options, receive_timeout: 5_000, max_retries: 1
```

Setting `:default_ttl` replaces the per-endpoint defaults listed under [Caching](#caching).

`:cache_enabled` is read when the application starts, to decide whether the cache process
is started, and again on every call. Set it in config before `:ex_owm` starts and do not
change it at runtime: switching it from `false` to `true` makes every call raise
`Nebulex.RegistryLookupError`, because no cache process is running.

## Quick Start

### Basic Usage

```elixir
# Using validated location constructors (recommended)
location = ExOwm.Location.by_city("Warsaw")
{:ok, weather} = ExOwm.current_weather(location, units: :metric)

# Using raw maps (backward compatible)
{:ok, weather} = ExOwm.current_weather(%{city: "Warsaw"}, units: :metric)

# Multiple location types
location = ExOwm.Location.by_city("London", country: "uk")
location = ExOwm.Location.by_coords(52.374031, 4.88969)
location = ExOwm.Location.by_id(2759794)
location = ExOwm.Location.by_zip("94040", country: "us")
```

### Batch Requests

```elixir
locations = [
  ExOwm.Location.by_city("Warsaw"),
  ExOwm.Location.by_city("London", country: "uk"),
  ExOwm.Location.by_coords(52.374031, 4.88969)
]

results = ExOwm.current_weather_batch(locations, units: :metric, lang: :pl)
# => [
#   {:ok, %{"name" => "Warszawa", ...}},
#   {:ok, %{"name" => "London", ...}},
#   {:ok, %{"name" => "Amsterdam", ...}}
# ]
```

A batch returns one result per location, in the same order. Each location runs in its
own supervised task: a location that times out returns `{:error, {:task_exit, :timeout}}`
and one that crashes (for example an invalid location map) returns
`{:error, {:task_exit, reason}}`. Neither affects the other locations or the calling
process.

The tasks are linked to the calling process. If it exits or is killed during a batch,
the tasks still running are killed too: they send no further requests and cache nothing.
The link works both ways: a task killed from outside (for example with
`Process.exit(pid, :kill)`, or by `ExOwm.TaskSupervisor` shutting down while the `:ex_owm`
application stops) takes the calling process down with it, as in 2.0.0, unless that
process traps exits. Crashes and timeouts inside a task do not.

Batch options:

- `:max_concurrency` - requests in flight for this batch (default `System.schedulers_online() * 2`)
- `:timeout` - milliseconds each location may take (default `30_000`)

There is no limit shared between batches, so two processes running batches at the same
time can have twice as many requests in flight. On the free plan (60 calls/minute) keep
`:max_concurrency` low and limit request rate in your application. HTTP 429 is returned
immediately rather than retried.

### Error Handling

Errors are 2- or 3-element tuples, so a `case` needs a clause for both shapes:

```elixir
location = ExOwm.Location.by_city("InvalidCity")

case ExOwm.current_weather(location) do
  {:ok, data} ->
    IO.inspect(data)

  {:error, :not_found, details} ->
    IO.puts("City not found: #{inspect(details)}")

  {:error, :api_key_invalid, details} ->
    # Wrong key, key not active yet, or a subscription that does not include the endpoint
    IO.puts("Unauthorized: #{details["message"]}")

  {:error, :unknown_api_response, %{status: 429}} ->
    IO.puts("Quota exhausted, try again later")

  {:error, reason, details} ->
    IO.puts("API error #{inspect(reason)}: #{inspect(details)}")

  {:error, reason} ->
    IO.puts("Request failed: #{inspect(reason)}")
end
```

| Result | Cause | Retry? |
|---|---|---|
| `{:error, :bad_request, body}` | HTTP 400, invalid parameters | No |
| `{:error, :api_key_invalid, body}` | HTTP 401: invalid or inactive key, or the subscription does not include the endpoint (e.g. One Call 3.0) | No |
| `{:error, :not_found, body}` | HTTP 404, unknown location | No |
| `{:error, :unknown_api_response, %{status: 429, response: response}}` | Per-minute or daily quota exhausted. Not retried by ExOwm | Later, after backing off |
| `{:error, :unknown_api_response, %{status: status, response: response}}` | Any other status (403, 5xx, ...). 5xx was already retried 3 times | 5xx: yes, later |
| `{:error, %Req.TransportError{reason: reason}}` | Timeout, connection refused or closed (already retried 3 times) | Yes, later |
| `{:error, {:json_decode_error, reason}}` | HTTP 200 with a body that is not JSON | No |
| `{:error, {:task_exit, reason}}` | Batch only: the location timed out (`reason == :timeout`) or crashed | Timeout: yes |

`response` is the `Req.Response` struct, so headers such as `retry-after` are available.
Errors are never cached, so the next call goes to the API again.

## Available Endpoints

ExOwm supports the following OpenWeatherMap [APIs](http://openweathermap.org/api):

### Weather Data

#### Current Weather
```elixir
# Single location
ExOwm.current_weather(location, units: :metric)

# Batch
ExOwm.current_weather_batch(locations, units: :metric)
```

#### One Call API 3.0
Requires a separate "One Call API" subscription: 1,000 calls per day are free, further
calls are billed per call. Without it OpenWeatherMap answers 401 and ExOwm returns
`{:error, :api_key_invalid, %{"message" => "Please note that using One Call 3.0 requires a separate subscription ..."}}`.
Every call that is not served from the cache is one billable call, and a batch makes one
call per location. All One Call functions need coordinates.

```elixir
location = ExOwm.Location.by_coords(52.374031, 4.88969)

# Current weather, 1-minute (1 h), hourly (48 h) and daily (8 days) forecast, alerts
ExOwm.one_call_v3(location, units: :metric, exclude: [:minutely, :alerts])

# Weather for one timestamp, 1979-01-01 up to 4 days ahead; returns %{"data" => [...]}
location |> ExOwm.Location.with_timestamp(1_700_000_000) |> ExOwm.historical_v3(units: :metric)

# Aggregated weather for one day (1979-01-02 up to 1.5 years ahead)
ExOwm.day_summary(location, date: ~D[2024-01-31], tz: "+01:00", units: :metric)

# Human-readable overview for today or tomorrow
ExOwm.weather_overview(location, date: Date.utc_today())

# Batch variants: one_call_v3_batch/2, historical_v3_batch/2, day_summary_batch/2,
# weather_overview_batch/2
```

OpenWeatherMap has also published One Call API 4.0 and plans to deprecate 3.0; ExOwm
does not support 4.0 yet.

#### One Call API 2.5 (deprecated)
`one_call/2` and `historical/2` call One Call API 2.5, which OpenWeatherMap deprecated
in June 2024. They are kept for existing users and emit compile-time deprecation warnings.

```elixir
location = ExOwm.Location.by_coords(52.374031, 4.88969)
ExOwm.one_call(location, units: :metric)
ExOwm.one_call_batch(locations, units: :metric)
```

#### 5 Day / 3 Hour Forecast
```elixir
ExOwm.forecast_5day(location, units: :metric)
ExOwm.forecast_5day_batch(locations, units: :metric)
```

#### 4 Day Hourly Forecast
**Note:** Requires paid OpenWeatherMap plan.

```elixir
ExOwm.forecast_hourly(location, units: :metric)
ExOwm.forecast_hourly_batch(locations, units: :metric)
```

#### 1-16 Day Daily Forecast
```elixir
ExOwm.forecast_16day(location, cnt: 16, units: :metric)
ExOwm.forecast_16day_batch(locations, cnt: 16, units: :metric)
```

#### 30 Day Climatic Forecast
**Note:** Requires a paid plan (Developer and above).

```elixir
ExOwm.forecast_30day(location, cnt: 30, units: :metric)
ExOwm.forecast_30day_batch(locations, cnt: 30, units: :metric)
```

#### Hourly Historical Weather (History API)
**Note:** Requires a plan with the History API (Professional and above, or the student plan).
On Professional and Expert plans one response covers at most one week, from `:start`.

```elixir
location = ExOwm.Location.by_coords(52.374031, 4.88969)

ExOwm.weather_history(location, start: 1_700_000_000, end: 1_700_086_400, units: :metric)
ExOwm.weather_history(location, start: 1_700_000_000, cnt: 24)
ExOwm.weather_history_batch(locations, start: 1_700_000_000, cnt: 24)
```

#### Historical Weather Data (One Call 2.5, deprecated)
Available for the last 5 days. For new code use `historical_v3/2` or `weather_history/2`.

```elixir
yesterday = System.system_time(:second) - 86400

location =
  ExOwm.Location.by_coords(52.374031, 4.88969)
  |> ExOwm.Location.with_timestamp(yesterday)

ExOwm.historical(location, units: :metric)
```

### Air Quality

#### Current Air Pollution
Get current air quality index and pollutant concentrations (CO, NO, NO2, O3, SO2, NH3, PM2.5, PM10).

```elixir
location = ExOwm.Location.by_coords(52.374031, 4.88969)
{:ok, data} = ExOwm.air_pollution(location)

# AQI scale: 1 = Good, 2 = Fair, 3 = Moderate, 4 = Poor, 5 = Very Poor
aqi = get_in(data, ["list", Access.at(0), "main", "aqi"])

ExOwm.air_pollution_batch(locations)
```

#### Air Pollution Forecast
Four-day hourly forecast of air quality.

```elixir
ExOwm.air_pollution_forecast(location)
ExOwm.air_pollution_forecast_batch(locations)
```

#### Historical Air Pollution
Historical air quality data from November 27, 2020 onwards.

```elixir
now = System.system_time(:second)
yesterday = now - 86_400

ExOwm.air_pollution_history(location, start: yesterday, end: now)
ExOwm.air_pollution_history_batch(locations, start: yesterday, end: now)
```

### Geocoding

#### Direct Geocoding
Convert location names to coordinates.

```elixir
{:ok, locations} = ExOwm.geocode("London", limit: 5)
{:ok, locations} = ExOwm.geocode("London,GB", limit: 1)

# Returns: [%{"name" => "London", "lat" => 51.5074, "lon" => -0.1278, "country" => "GB"}]
```

#### Zip/Post Code Geocoding
Convert a zip/post code to the coordinates of its centroid. This is a separate operation
from passing `ExOwm.Location.by_zip/2` to a weather function.

```elixir
{:ok, place} = ExOwm.geocode_zip("E14", country: "GB")

# Returns a single map, not a list:
# %{"zip" => "E14", "name" => "London", "lat" => 51.5073, "lon" => -0.0172, "country" => "GB"}

location = ExOwm.Location.by_coords(place["lat"], place["lon"])
```

#### Reverse Geocoding
Convert coordinates to location names.

```elixir
{:ok, locations} = ExOwm.reverse_geocode(52.374031, 4.88969, limit: 1)

# Returns: [%{"name" => "Amsterdam", "lat" => 52.374031, "lon" => 4.88969, "country" => "NL"}]
```

## Request Options

Options sent to OpenWeatherMap (each one is part of the cache key):

| Option | Endpoints | Values |
|---|---|---|
| `:units` | weather, forecasts, One Call, history | `:standard` (default, Kelvin), `:metric`, `:imperial` |
| `:lang` | weather, forecasts, One Call | language code, e.g. `:pl`, `:en`, `"zh_cn"` |
| `:cnt` | 5-day and hourly forecast (timestamps), 16/30-day forecast (days), history (hours) | integer |
| `:exclude` | `one_call_v3`, `one_call` | list of `:current`, `:minutely`, `:hourly`, `:daily`, `:alerts` |
| `:date` | `day_summary` (required), `weather_overview` | `Date` or `"YYYY-MM-DD"` |
| `:tz` | `day_summary` | offset such as `"+03:00"` |
| `:start`, `:end` | `air_pollution_history`, `weather_history` | Unix time, UTC |
| `:limit` | `geocode`, `reverse_geocode` | max results (`geocode`: up to 5) |

Options local to ExOwm (never sent upstream, not part of the cache key):

| Option | Meaning |
|---|---|
| `:ttl` | cache TTL in milliseconds for this call |
| `:req_options` | extra `Req` options for this call, merged over the `:req_options` config. `:method`, `:url` and `:params` are set by ExOwm and raise `ArgumentError` |
| `:max_concurrency`, `:timeout` | batch functions only, see [Batch Requests](#batch-requests) |

Responses are always decoded as JSON, so `mode: :xml` returns `{:error, {:json_decode_error, _}}`.

## Telemetry

Every ExOwm call is wrapped in `:telemetry.span/3` and emits
`[:ex_owm, :request, :start]`, then either `[:ex_owm, :request, :stop]` or, if sending
the request raises (for example because of an invalid `:req_options` entry),
`[:ex_owm, :request, :exception]`. Each start has exactly one matching stop or
exception, including cache hits. Invalid options (such as `units: :kelvin`) and invalid
location maps raise before `:start`, so they emit no event.

```elixir
# In your application.ex
:telemetry.attach_many(
  "ex-owm-handler",
  [
    [:ex_owm, :request, :start],
    [:ex_owm, :request, :stop]
  ],
  &MyApp.Telemetry.handle_owm_event/4,
  nil
)

defmodule MyApp.Telemetry do
  require Logger

  # Count and time only the calls that reached OpenWeatherMap
  def handle_owm_event([:ex_owm, :request, :stop], measurements, %{cache: cache} = metadata, _)
      when cache in [:miss, :disabled] do
    duration_ms = System.convert_time_unit(measurements.duration, :native, :millisecond)

    Logger.info("OpenWeatherMap API call completed",
      endpoint: metadata.endpoint,
      duration_ms: duration_ms
    )
  end

  def handle_owm_event(_event, _measurements, _metadata, _config), do: :ok
end
```

### Event Measurements and Metadata

| Event | Measurements | Metadata |
|---|---|---|
| `:start` | `system_time`, `monotonic_time` | `endpoint`, `location`, `cache`, `telemetry_span_context` |
| `:stop` | `duration`, `monotonic_time` (native units) | start metadata + `result` |
| `:exception` | `duration`, `monotonic_time` | start metadata + `kind`, `reason`, `stacktrace` |

- `endpoint` - `:current_weather`, `:one_call_v3`, `:geocode`, ...
- `location` - the `ExOwm.Location` struct
- `cache` - `:hit` (answered from the cache, no HTTP request), `:miss` (HTTP request, result
  cached if successful) or `:disabled` (HTTP request, cache turned off). Start and stop
  carry the same value.
- `result` - the value returned to the caller

`duration` covers the whole call, including Req retries, so one `:stop` can stand for up
to 4 HTTP requests when OpenWeatherMap answers 5xx. Use `req_options: [retry: false]` if
you need a 1:1 mapping. Telemetry metadata never contains the API key.

OpenWeatherMap authenticates with the `appid` query parameter, so HTTP-level
instrumentation in your application (Finch or Req telemetry, OpenTelemetry HTTP client
spans) sees the key as part of the request URL. Scrub query strings there.

## Caching

ExOwm includes optional built-in caching using [Nebulex](https://github.com/cabol/nebulex). Caching is enabled by default to reduce API costs and improve response times.

The cache key is the endpoint plus every query parameter sent to OpenWeatherMap, so
calls that differ in location, `units`, `lang`, `cnt`, `exclude`, dates, time ranges or
`limit` are cached separately. Local options (`:ttl`, `:req_options`, batch options) do
not affect the key. Only `{:ok, data}` results are cached: after an error the next call
goes to the API again.

**Disable caching:**
```elixir
config :ex_owm, :cache_enabled, false
```

**Default TTL by endpoint:**
- `current_weather`, `one_call`, `one_call_v3`: 10 minutes
- `forecast_5day`, `forecast_hourly`: 1 hour
- `historical_v3`, `day_summary`, `weather_overview`: 1 hour
- `forecast_16day`, `forecast_30day`: 6 hours
- `historical`, `weather_history`: 24 hours
- everything else (air pollution, geocoding): 10 minutes

**Size and eviction:** the cache is limited to 1,000 entries and 20 MB and garbage
collected every hour by default (entries can be evicted before their TTL expires). Tune
it with `config :ex_owm, ExOwm.Cache, ...` using
[Nebulex local adapter options](https://hexdocs.pm/nebulex/Nebulex.Adapters.Local.html).

**Override in config:**
```elixir
config :ex_owm, :default_ttl, :timer.minutes(10)
config :ex_owm, :current_weather_ttl, :timer.minutes(5)
```

**Override per-request:**
```elixir
ExOwm.current_weather(location, ttl: :timer.minutes(1))
```

When caching is disabled, all requests go directly to the OpenWeatherMap API without any caching layer.

## Location Validation

Use `ExOwm.Location` constructors for early validation:

```elixir
# City - any string; the name is not validated, unknown names return {:error, :not_found, _}
location = ExOwm.Location.by_city("Warsaw")
location = ExOwm.Location.by_city("London", country: "uk")

# Coordinates - validates lat/lon ranges
location = ExOwm.Location.by_coords(52.374031, 4.88969)
# Raises ArgumentError if lat not in [-90, 90] or lon not in [-180, 180]

# City ID - validates positive integer
location = ExOwm.Location.by_id(2759794)

# ZIP code - requires country parameter
location = ExOwm.Location.by_zip("94040", country: "us")

# Add timestamp for historical queries
location = 
  ExOwm.Location.by_coords(52.37, 4.89)
  |> ExOwm.Location.with_timestamp(1615546800)
```

## Testing Your Application

Route ExOwm to a stub through `:req_options`, without network access or an API key:

```elixir
# config/test.exs
config :ex_owm, api_key: "test", cache_enabled: false,
  req_options: [plug: {Req.Test, MyApp.OwmStub}, retry: false]

# in a test
Req.Test.stub(MyApp.OwmStub, fn conn ->
  Req.Test.json(conn, %{"name" => "Warsaw", "main" => %{"temp" => 21.5}})
end)
```

To use a local HTTP server instead (e.g. Bypass), set `base_url: "http://localhost:#{port}"`
in `:req_options`; request paths stay the same. `base_url` is not part of the cache key,
so keep the cache disabled where a stub and the real API are used on the same node.

## Running Tests

The default suite runs against a local HTTP stub (Bypass) and needs neither an API key
nor network access:

```bash
mix test
```

Tests tagged `:api_based_test` call the real API. They need a key, and some endpoints need
paid plans:

```bash
export OWM_API_KEY="your_key_here"
mix test --include api_based_test
```

## Architecture changes since v1.x

ExOwm v2.0 uses a simplified architecture:

- **No coordinator GenServers** - Direct function calls, with supervised tasks
  (`Task.Supervisor.async_stream`) for batching
- **Smart caching** - Nebulex local cache (ETS)
- **Modern HTTP** - Req client with built-in retry/telemetry support
- **Telemetry events** - Observability for production monitoring

## API Limitations

The free plan allows 60 calls/minute and 1,000,000 calls/month and includes current
weather, the 5 day / 3 hour forecast, air pollution and geocoding. Other endpoints need
a paid plan:

- Hourly forecast (4 days), 30 day climatic forecast: Developer and above
- 16 day daily forecast: Startup and above
- History API (`weather_history`): Professional and above
- One Call API 3.0: separate "One Call API" pay-per-call subscription (1,000 calls/day free)

OpenWeatherMap describes requests by city name, city ID and zip code as deprecated (still
available, no longer maintained) and recommends coordinates; use `geocode/2` or
`geocode_zip/2` to get them. Air pollution and One Call endpoints accept coordinates only.
City IDs are in OpenWeatherMap's [city list](http://bulk.openweathermap.org/sample/).

Refer to OpenWeatherMap [pricing plans](https://openweathermap.org/price) for details.

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## License

This project is MIT licensed. Please see the [`LICENSE.md`](https://github.com/Kociamber/ex_owm/blob/main/LICENSE.md) file for more details.
