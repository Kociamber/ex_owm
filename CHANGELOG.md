# Changelog

## Unreleased

See [UPGRADE.md](UPGRADE.md) for the behaviour changes.

### Changed

- Requires Req 0.6.2 or later. Versions before 0.6.1 have a denial of service vulnerability,
  [CVE-2026-49755](https://osv.dev/vulnerability/CVE-2026-49755), and 0.6.1 does not allow
  Finch 0.23, which fixes `:pool_not_available` errors on the first requests to a host.
- A 503 response with a `retry-after` above 60 seconds is returned at once instead of being
  retried. Before, the call blocked for as long as the header asked, for example an hour.

## 2.2.0 - 12-12-2026

See [UPGRADE.md](UPGRADE.md) for the behaviour changes.

### Changed

- **The built-in cache is off by default and will be removed in 3.0.** Every call is now a
  request to OpenWeatherMap. To keep the cache, set `config :ex_owm, cache_enabled: true`.
  ExOwm logs a warning at start if the cache is on, or if cache settings are left over
  without `cache_enabled`.
- Shorter README. Caching, testing and telemetry moved to guides on HexDocs.

### Added

- `ExOwm.Error` and `ExOwm.Error.normalize/1`, which turns any result into `{:ok, data}` or
  `{:error, %ExOwm.Error{}}` with `reason`, `status`, `message`, `body`, `retry_after` and
  `cause`. All functions still return the same tuples; 3.0 will return this struct directly.

### Fixed

- A 200 response with JSON such as `null` or a number, not an object or array, raised
  `FunctionClauseError` or was returned as `{:ok, value}`. It is now
  `{:error, {:json_decode_error, {:unexpected_body, value}}}`.
- A 503 response with a malformed or repeated `retry-after` header raised an exception. A
  malformed header is now ignored, and the first of repeated ones is used. The
  `%Req.Response{}` returned with a 429 or 503 error contains the header after this cleanup.

## 2.1.0 - 10-12-2026

See [UPGRADE.md](UPGRADE.md) for the behaviour changes.

### Fixed

- Cache keys now include every query parameter sent upstream (`units`, `lang`, `cnt`,
  `exclude`, `date`, `start`/`end`, `limit`, ...). Before, a second call with different
  options for the same location returned the first call's cached data.
- Only successful results are cached. Timeouts, 429 and 5xx responses used to be cached for
  the full TTL (up to 24 hours), so later calls failed even after the API recovered.
- Batch functions no longer terminate the calling process when one location times out or
  raises (e.g. an invalid location map). The failure is returned as
  `{:error, {:task_exit, reason}}` in that location's position. As in 2.0.0, tasks still
  running when the calling process exits are killed with it.
- `geocode/2` and `reverse_geocode/3` raised `FunctionClauseError` on every successful
  response, because the response is a JSON array.
- `units: :standard`, documented as supported, raised `FunctionClauseError`.
- Telemetry: cache hits now emit a `:stop` event, `:stop` reports the same `cache` value as
  `:start` (it said `:miss` when the cache was disabled), and exceptions raised while
  sending the request emit `[:ex_owm, :request, :exception]` (via `:telemetry.span/3`).
  Invalid options and location maps raise before `:start` and emit no event.
- The cache had no eviction when ExOwm was used as a dependency, because the settings
  lived only in the library's own `config/config.exs`. They are now defaults in code
  (1,000 entries, 20 MB, hourly GC), overridable with `config :ex_owm, ExOwm.Cache, ...`.
  The backend stays `:ets`, the one host applications used in 2.0.0.
- HTTP 429 is no longer retried by Req, which spent 3 more calls of an exhausted quota.
- The Hex package no longer includes the 3.8 MB Dialyzer PLT from `priv/plts`, and now
  includes `UPGRADE.md`, which the README links to.
- README and UPGRADE error-handling examples raised `CaseClauseError` for 3-element errors;
  UPGRADE listed error shapes the library never returns.

### Added

- One Call API 3.0: `one_call_v3/2`, `historical_v3/2` (timemachine), `day_summary/2`,
  `weather_overview/2`, with `*_batch/2` variants. One Call 2.5 functions are unchanged.
- `forecast_30day/2` and `forecast_30day_batch/2`: 30 day climatic forecast.
- `weather_history/2` and `weather_history_batch/2`: hourly History API.
- `geocode_zip/2`: zip/post code to coordinates.
- Options `:exclude`, `:date` and `:tz`.
- `:req_options`, as config and per call, passed to Req (timeouts, retries, proxies,
  `Req.Test` stubs in host application tests). `:method`, `:url` and `:params` are set by
  ExOwm and raise `ArgumentError`; `:base_url` is not part of the cache key.
- Batch options `:max_concurrency` and `:timeout`.
- Local test suite for HTTP requests, cache, batch and telemetry through a Bypass stub,
  running without an API key.

### Changed

- The API key is sent as `appid`, the parameter name used in the OpenWeatherMap
  documentation (was `APPID`).
- Deprecation messages of `one_call`, `historical`, `get_weather` and
  `get_historical_weather` point to the One Call 3.0 functions.
- The application supervisor also starts a `Task.Supervisor` named `ExOwm.TaskSupervisor`, used by batch functions.

## 2.0.0 - 22-01-2026

Major breaking release with significant architectural improvements and API changes. See [UPGRADE.md](UPGRADE.md) for migration guide.

### Added

New weather and forecast APIs: `current_weather`, `one_call`, `forecast_5day`, `forecast_hourly`, `forecast_16day`, `historical`

Air quality APIs with pollution data and forecasts: `air_pollution`, `air_pollution_forecast`, `air_pollution_history`

Geocoding APIs to convert between location names and coordinates: `geocode`, `reverse_geocode`

Explicit batch functions with `*_batch` suffix for concurrent multi-location requests

Location validation via `ExOwm.Location` module with constructors: `by_city`, `by_coords`, `by_id`, `by_zip`

Telemetry support with `[:ex_owm, :request, :start]` and `[:ex_owm, :request, :stop]` events

Configurable cache TTL per endpoint with per-request overrides

Optional caching - can be disabled via `:cache_enabled` config (enabled by default)

Modern HTTP client using Req instead of HTTPoison for better retry and telemetry

Consistent error tuples with detailed feedback

Upgrade guide in UPGRADE.md with migration examples

### Changed

Breaking changes:

`get_weather` renamed to `one_call` for API clarity

Single location requests return `{:ok, data}` instead of `[{:ok, data}]`

Batch requests require explicit `*_batch` function calls

All Coordinator GenServers removed - simplified to direct function calls

Worker modules unified into `ExOwm.Client`

HTTPoison replaced with Req

Improvements:

Error tuples are now consistent (always 2 or 3 elements)

Location maps still work but `ExOwm.Location` constructors recommended

Simplified supervision tree - only Cache supervised

Removed ~400 lines of code for better maintainability

### Deprecated

Old v1.x function names (will be removed in v3.0.0):

`get_current_weather/2` - Use `current_weather/2` or `current_weather_batch/2`

`get_weather/2` - Use `one_call/2` or `one_call_batch/2`

`get_five_day_forecast/2` - Use `forecast_5day/2` or `forecast_5day_batch/2`

`get_hourly_forecast/2` - Use `forecast_hourly/2` or `forecast_hourly_batch/2`

`get_sixteen_day_forecast/2` - Use `forecast_16day/2` or `forecast_16day_batch/2`

`get_historical_weather/2` - Use `historical/2` or `historical_batch/2`

OpenWeatherMap deprecated APIs:

`one_call/2` and `one_call_batch/2` - One Call API 2.5 deprecated by OpenWeatherMap in June 2024. Consider using specific endpoint APIs instead.

`historical/2` and `historical_batch/2` - Historical data via One Call API 2.5 deprecated. Use `air_pollution_history` for air quality historical data.

All deprecated functions currently work with deprecation warnings.

### Removed

`ExOwm.Supervisor` module - replaced by inline supervision in Application

All `ExOwm.*Weather.Coordinator` modules - 6 GenServers removed

All `ExOwm.*Weather.Worker` modules - 6 modules removed

`ExOwm.WorkerHelper` module - functionality moved to Client

Direct GenServer access - use main ExOwm module functions

### Migration Path

**Minimal changes** (keep using deprecated API):
```elixir
# Your v1.x code continues to work with deprecation warnings
ExOwm.get_current_weather([%{city: "Warsaw"}])
# => Warning: deprecated, use current_weather_batch instead
```

**Recommended migration**:
```elixir
# Before
ExOwm.get_current_weather([%{city: "Warsaw"}], units: :metric)
# => [{:ok, data}]

# After
location = ExOwm.Location.by_city("Warsaw")
ExOwm.current_weather(location, units: :metric)
# => {:ok, data}
```

See [UPGRADE.md](UPGRADE.md) for complete migration guide with all patterns.

### Technical Details

**Architecture Changes:**
- Removed 6 stateless Coordinator GenServers that added no value
- Removed 6 duplicate Worker modules (240 lines of duplicated code)
- Unified request logic into single `ExOwm.Client` module
- Direct Task.async_stream for concurrent requests (no GenServer indirection)
- Simplified supervision tree from 7 processes to 1 (Cache)

**Dependencies:**
- Added: `req ~> 0.5` (modern HTTP client)
- Added: `telemetry ~> 1.0` (observability)
- Removed: `httpoison` (replaced by Req)

**Performance:**
- Reduced process overhead (no unnecessary GenServer serialization)
- Better concurrent request handling with Task.async_stream
- Smart default TTL per endpoint type
- Maintained backward compatibility for smooth migration

---

### 1.1.1 - 16-12-2018
### Added
    - Formatter and changelog files.
### Modified
    - Split coordinator into separate GenServer processes.
    - Re-factor and re-name main modules.
    - Format whole project.
