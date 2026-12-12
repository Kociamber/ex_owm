defmodule ExOwm do
  @moduledoc """
  ExOwm, OpenWeatherMap API Elixir client.

  This module provides the main public interface for fetching weather data
  from OpenWeatherMap APIs.

  ## Quick Start

      # Using location constructors (recommended)
      location = ExOwm.Location.by_city("Warsaw", country: "pl")
      {:ok, weather} = ExOwm.current_weather(location, units: :metric)

      # Using location maps (backward compatibility)
      {:ok, weather} = ExOwm.current_weather(%{city: "Warsaw"}, units: :metric)

  ## Batch Requests

      locations = [
        ExOwm.Location.by_city("Warsaw"),
        ExOwm.Location.by_city("London", country: "uk"),
        ExOwm.Location.by_coords(52.374031, 4.88969)
      ]

      results = ExOwm.current_weather_batch(locations, units: :metric, lang: :pl)
      # Returns: [ok: data1, ok: data2, ok: data3]

  ## Available Endpoints

  ### Weather Data
    * `current_weather/2` - Current weather data
    * `forecast_5day/2` - 5 day / 3 hour forecast
    * `forecast_hourly/2` - 4 day hourly forecast (requires paid plan)
    * `forecast_16day/2` - 1-16 day daily forecast (requires paid plan)
    * `forecast_30day/2` - 30 day climatic forecast (requires paid plan)
    * `weather_history/2` - Hourly historical weather, History API (requires paid plan)

  ### One Call API 3.0 (requires a "One Call API" subscription)
    * `one_call_v3/2` - Current weather, minute, hourly and daily forecast and alerts
    * `historical_v3/2` - Weather data for one timestamp (1979 to 4 days ahead)
    * `day_summary/2` - Daily aggregation for one date
    * `weather_overview/2` - Human-readable weather overview for today or tomorrow

  ### One Call API 2.5 (deprecated by OpenWeatherMap in June 2024)
    * `one_call/2` - Current + forecast
    * `historical/2` - Historical weather data (last 5 days)

  ### Air Quality
    * `air_pollution/2` - Current air pollution data (AQI, CO, NO, NO2, O3, SO2, NH3, PM2.5, PM10)
    * `air_pollution_forecast/2` - 4-day hourly air pollution forecast
    * `air_pollution_history/2` - Historical air pollution data (requires `start` and `end` timestamps)

  ### Geocoding
    * `geocode/2` - Convert location name to coordinates
    * `geocode_zip/2` - Convert a zip/post code to coordinates
    * `reverse_geocode/3` - Convert coordinates to location name

  Each weather endpoint has a corresponding `*_batch/2` variant for multiple locations.
  A batch returns one result per location, in order; a location that times out or
  crashes yields `{:error, {:task_exit, reason}}` without affecting the others.

  The batch tasks are linked to the calling process. If it exits, the requests still in
  flight are stopped with it. A task killed from outside, for example when the `:ex_owm`
  application stops, takes the calling process down unless that process traps exits.

  `:max_concurrency` limits one batch, not the request rate. Limit the rate in your
  application to stay within your plan (60 calls per minute on the free plan).

  ## Options

  Sent to OpenWeatherMap:

    * `:units` - `:metric`, `:imperial`, or `:standard` (default: Kelvin)
    * `:lang` - Language code as atom (e.g., `:pl`, `:en`, `:ru`)
    * `:cnt` - Number of timestamps (5-day/hourly forecast) or days (16/30-day forecast)
    * `:exclude` - One Call: parts to leave out, e.g. `[:minutely, :alerts]`
    * `:date` - One Call day summary / overview: `Date` or `"YYYY-MM-DD"`
    * `:tz` - One Call day summary: timezone offset such as `"+03:00"`
    * `:start`, `:end` - Unix timestamps (air pollution history, weather history)
    * `:limit` - Geocoding: maximum number of results

  Responses are always decoded as JSON, so `mode: :xml` returns an error.

  Local to ExOwm (never sent upstream):

    * `:ttl` - How long to cache the response, in milliseconds. Has no effect unless the
      [built-in cache](caching.md) is turned on
    * `:req_options` - Extra `Req` options for this call (see "Req options" below)
    * `:max_concurrency` - Batch functions only: requests in flight for this batch
      (default: `System.schedulers_online() * 2`)
    * `:timeout` - Batch functions only: milliseconds each location may take
      (default: `30_000`)

  ## Req options

  Every request is made with `Req.request/1`. Extra Req options can be given in the
  `:req_options` application environment key and in the `:req_options` call option (the
  call option wins), for example to tune timeouts, point the library at a local stub or
  proxy (`:base_url`), or plug in `Req.Test` in your own test suite:

      config :ex_owm, :req_options, receive_timeout: 5_000, max_retries: 1

  ExOwm sets `:method`, `:url` and `:params` itself; giving any of them in `:req_options`
  raises `ArgumentError`. If the built-in cache is turned on, `:base_url` is not part of
  its key: a response fetched through a stub or proxy is also returned to calls made
  without it, and the other way round.

  By default ExOwm retries transport errors and HTTP 408/500/502/503/504 (Req's
  defaults), but not HTTP 429: OpenWeatherMap answers 429 when a per-minute or daily
  quota is used up, and retrying within seconds only spends more of that quota.

  A 503 with a valid `retry-after` header is retried after the delay the header asks for,
  up to 60 seconds. If the delay is longer, the error is returned at once, and
  `ExOwm.Error.normalize/1` gives the delay as `retry_after`.

  A `:retry` in `:req_options` replaces all these rules, including the 60 second limit. A
  `:retry_delay` keeps them, but since Req 0.7 it is used instead of the delay in the header.

  ## Telemetry

  Every call is wrapped in `:telemetry.span/3`, so it emits:

    * `[:ex_owm, :request, :start]` - measurements `system_time`, `monotonic_time`
    * `[:ex_owm, :request, :stop]` - measurements `duration`, `monotonic_time` (native units)
    * `[:ex_owm, :request, :exception]` - if sending the request raises, for example
      because of an invalid `:req_options` entry

  Invalid options (such as `units: :kelvin`) and invalid location maps raise before
  `:start`, so they emit no event.

  Metadata: `endpoint`, `location`, `cache` and, on stop, `result`. `cache` is `:disabled`,
  or `:miss` and `:hit` if the built-in cache is turned on. `:hit` calls do not reach
  OpenWeatherMap.

  """

  alias ExOwm.{Client, Location}

  @typedoc "Location specification - either a Location struct or a location map"
  @type location :: Location.t() | map()

  @typedoc "Request options"
  @type options :: keyword()

  @typedoc """
  Error result. `ExOwm.Error.normalize/1` converts all of these to one struct.

    * `{:error, :not_found | :bad_request | :api_key_invalid, body}` - HTTP 404, 400, 401.
      OpenWeatherMap also answers 401 when the key is valid but its subscription does not
      include the endpoint (e.g. One Call 3.0 without a "One Call API" subscription).
    * `{:error, :unknown_api_response, %{status: status, response: %Req.Response{}}}` -
      any other HTTP status, e.g. 403, 429 (quota exhausted) or 5xx
    * `{:error, exception}` - transport error such as `%Req.TransportError{reason: :timeout}`
    * `{:error, {:json_decode_error, reason}}` - HTTP 200 with a body that is not JSON, or
      with JSON such as `null` or a number (`reason` is `{:unexpected_body, value}`)
    * `{:error, %Jason.DecodeError{}}` - a body declared as JSON that is not valid JSON
    * `{:error, {:task_exit, reason}}` - batch only: the location timed out or crashed
  """
  @type error :: {:error, term()} | {:error, term(), term()}

  @typedoc "Single request result"
  @type result :: {:ok, map()} | error()

  @typedoc "Result of endpoints that return a JSON array (direct and reverse geocoding)"
  @type list_result :: {:ok, [map()]} | error()

  @typedoc "Batch request results"
  @type batch_results :: [result()]

  # ============================================================================
  # API (v2.0)
  # ============================================================================

  @doc """
  Fetches current weather data for a location.

  ## Parameters

    * `location` - A `%ExOwm.Location{}` struct or location map
    * `opts` - Request options (units, lang, etc.)

  ## Examples

      iex> location = ExOwm.Location.by_city("Warsaw")
      iex> ExOwm.current_weather(location, units: :metric, lang: :pl)
      {:ok, %{"name" => "Warszawa", ...}}

      iex> ExOwm.current_weather(%{city: "London", country_code: "uk"})
      {:ok, %{"name" => "London", ...}}

  """
  @spec current_weather(location(), options()) :: result()
  def current_weather(location, opts \\ []) do
    Client.fetch(:current_weather, location, opts)
  end

  @doc """
  Fetches current weather data for multiple locations concurrently.

  ## Examples

      iex> locations = [
      ...>   ExOwm.Location.by_city("Warsaw"),
      ...>   ExOwm.Location.by_city("London", country: "uk")
      ...> ]
      iex> ExOwm.current_weather_batch(locations, units: :metric)
      [{:ok, %{"name" => "Warszawa"}}, {:ok, %{"name" => "London"}}]

  """
  @spec current_weather_batch([location()], options()) :: batch_results()
  def current_weather_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:current_weather, locations, opts)
  end

  @doc """
  Fetches weather data using the One Call API.

  The One Call API provides current weather, minute forecast for 1 hour,
  hourly forecast for 48 hours, daily forecast for 7 days, and more.

  > #### Deprecated {: .warning}
  >
  > One Call API 2.5 was deprecated by OpenWeatherMap in June 2024.
  > Use `one_call_v3/2`, which calls One Call API 3.0 and requires a separate
  > "One Call API" subscription. The response has the same top-level keys.
  > See: https://openweathermap.org/api/one-call-3

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.one_call(location, units: :metric)
      {:ok, %{"current" => %{"temp" => 15.2}, ...}}

  """
  @deprecated "One Call API 2.5 was deprecated in June 2024. Use ExOwm.one_call_v3/2 (One Call API 3.0)."
  @spec one_call(location(), options()) :: result()
  def one_call(location, opts \\ []) do
    Client.fetch(:one_call, location, opts)
  end

  @doc """
  Fetches One Call API data for multiple locations concurrently.

  > #### Deprecated {: .warning}
  >
  > One Call API 2.5 was deprecated in June 2024.
  > See `one_call/2` for more information.
  """
  @deprecated "One Call API 2.5 was deprecated in June 2024. Use ExOwm.one_call_v3_batch/2 (One Call API 3.0)."
  @spec one_call_batch([location()], options()) :: batch_results()
  def one_call_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:one_call, locations, opts)
  end

  @doc """
  Fetches 5 day / 3 hour weather forecast.

  ## Examples

      iex> location = ExOwm.Location.by_city("Warsaw")
      iex> ExOwm.forecast_5day(location, units: :metric)
      {:ok, %{"list" => [%{"dt" => ..., "main" => %{"temp" => 15.2}}, ...]}}

  """
  @spec forecast_5day(location(), options()) :: result()
  def forecast_5day(location, opts \\ []) do
    Client.fetch(:forecast_5day, location, opts)
  end

  @doc """
  Fetches 5 day forecast for multiple locations concurrently.
  """
  @spec forecast_5day_batch([location()], options()) :: batch_results()
  def forecast_5day_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:forecast_5day, locations, opts)
  end

  @doc """
  Fetches 4 day hourly weather forecast.

  Note: This endpoint requires a paid OpenWeatherMap plan.

  ## Examples

      iex> location = ExOwm.Location.by_city("Warsaw")
      iex> ExOwm.forecast_hourly(location, units: :metric)
      {:ok, %{"list" => [...]}}

  """
  @spec forecast_hourly(location(), options()) :: result()
  def forecast_hourly(location, opts \\ []) do
    Client.fetch(:forecast_hourly, location, opts)
  end

  @doc """
  Fetches hourly forecast for multiple locations concurrently.
  """
  @spec forecast_hourly_batch([location()], options()) :: batch_results()
  def forecast_hourly_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:forecast_hourly, locations, opts)
  end

  @doc """
  Fetches 1-16 day daily weather forecast.

  Use the `:cnt` option to specify the number of days (1-16).

  Note: This endpoint requires a paid OpenWeatherMap plan.

  ## Examples

      iex> location = ExOwm.Location.by_city("Warsaw")
      iex> ExOwm.forecast_16day(location, cnt: 16, units: :metric)
      {:ok, %{"list" => [...]}}

  """
  @spec forecast_16day(location(), options()) :: result()
  def forecast_16day(location, opts \\ []) do
    Client.fetch(:forecast_16day, location, opts)
  end

  @doc """
  Fetches 16 day forecast for multiple locations concurrently.
  """
  @spec forecast_16day_batch([location()], options()) :: batch_results()
  def forecast_16day_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:forecast_16day, locations, opts)
  end

  @doc """
  Fetches the 30 day climatic forecast (one entry per day).

  Uses `pro.openweathermap.org/data/2.5/forecast/climate` and requires a paid plan
  (Developer and above). Use the `:cnt` option to request 1-30 days.

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.forecast_30day(location, cnt: 30, units: :metric)
      {:ok, %{"city" => %{...}, "list" => [%{"dt" => ..., "temp" => %{"day" => 12.1}}, ...]}}

  """
  @spec forecast_30day(location(), options()) :: result()
  def forecast_30day(location, opts \\ []) do
    Client.fetch(:forecast_30day, location, opts)
  end

  @doc """
  Fetches the 30 day climatic forecast for multiple locations concurrently.
  """
  @spec forecast_30day_batch([location()], options()) :: batch_results()
  def forecast_30day_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:forecast_30day, locations, opts)
  end

  @doc """
  Fetches historical weather data.

  The location must include a timestamp (use `Location.with_timestamp/2`).
  Historical data is available for the last 5 days.

  > #### Deprecated {: .warning}
  >
  > One Call API 2.5 timemachine endpoint was deprecated in June 2024.
  > Use `historical_v3/2` (One Call API 3.0, separate "One Call API" subscription).
  > Its response differs: weather for the timestamp is in a `"data"` list instead of
  > `"current"` and `"hourly"`.
  > See: https://openweathermap.org/api/one-call-3#history

  ## Examples

      iex> yesterday = System.system_time(:second) - 86400
      iex> location = ExOwm.Location.by_coords(52.37, 4.89) |> ExOwm.Location.with_timestamp(yesterday)
      iex> ExOwm.historical(location, units: :metric)
      {:ok, %{"current" => %{"temp" => 12.5}, ...}}

  """
  @deprecated "One Call API 2.5 timemachine was deprecated in June 2024. Use ExOwm.historical_v3/2 (One Call API 3.0)."
  @spec historical(location(), options()) :: result()
  def historical(location, opts \\ []) do
    Client.fetch(:historical, location, opts)
  end

  @doc """
  Fetches historical weather data for multiple locations concurrently.

  > #### Deprecated {: .warning}
  >
  > One Call API 2.5 timemachine endpoint was deprecated in June 2024.
  > See `historical/2` for more information.
  """
  @deprecated "One Call API 2.5 timemachine was deprecated in June 2024. Use ExOwm.historical_v3_batch/2 (One Call API 3.0)."
  @spec historical_batch([location()], options()) :: batch_results()
  def historical_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:historical, locations, opts)
  end

  @doc """
  Fetches current weather and forecasts using One Call API 3.0.

  Returns current weather, a 1-minute forecast for 1 hour, an hourly forecast for
  48 hours, a daily forecast for 8 days and government weather alerts. The location
  must be given by coordinates.

  > #### Subscription and billing {: .info}
  >
  > One Call API 3.0 needs a separate "One Call API" subscription. It includes 1,000
  > calls per day for free; further calls are billed per call. Without it
  > OpenWeatherMap answers HTTP 401, returned as
  > `{:error, :api_key_invalid, %{"message" => "Please note that using One Call 3.0 requires a separate subscription ..."}}`.
  > A batch makes one call per location.

  ## Options

    * `:exclude` - parts to leave out of the response, a list of `:current`,
      `:minutely`, `:hourly`, `:daily` and `:alerts` (or a comma-separated string)
    * `:units`, `:lang`

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.one_call_v3(location, units: :metric, exclude: [:minutely, :alerts])
      {:ok, %{"current" => %{"temp" => 15.2}, "hourly" => [...], "daily" => [...]}}

  """
  @spec one_call_v3(location(), options()) :: result()
  def one_call_v3(location, opts \\ []) do
    Client.fetch(:one_call_v3, location, opts)
  end

  @doc """
  Fetches One Call API 3.0 current weather and forecasts for multiple locations
  concurrently. Each location is one billable call. See `one_call_v3/2`.
  """
  @spec one_call_v3_batch([location()], options()) :: batch_results()
  def one_call_v3_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:one_call_v3, locations, opts)
  end

  @doc """
  Fetches weather data for one timestamp using One Call API 3.0 (`/onecall/timemachine`).

  The location must be given by coordinates with a timestamp
  (`ExOwm.Location.with_timestamp/2`). Data is available from 1 January 1979 up to
  4 days ahead. Requires a "One Call API" subscription, see `one_call_v3/2`.

  The response differs from the deprecated `historical/2`: the weather for the
  timestamp is the single element of the `"data"` list, and there is no `"hourly"` key.

  ## Examples

      iex> location =
      ...>   ExOwm.Location.by_coords(52.37, 4.89)
      ...>   |> ExOwm.Location.with_timestamp(1_700_000_000)
      iex> ExOwm.historical_v3(location, units: :metric)
      {:ok, %{"timezone" => "Europe/Amsterdam", "data" => [%{"dt" => 1700000000, "temp" => 9.1, ...}]}}

  """
  @spec historical_v3(location(), options()) :: result()
  def historical_v3(location, opts \\ []) do
    Client.fetch(:historical_v3, location, opts)
  end

  @doc """
  Fetches One Call API 3.0 timestamp data for multiple locations concurrently.
  Each location is one billable call. See `historical_v3/2`.
  """
  @spec historical_v3_batch([location()], options()) :: batch_results()
  def historical_v3_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:historical_v3, locations, opts)
  end

  @doc """
  Fetches aggregated weather for one day using One Call API 3.0 (`/onecall/day_summary`).

  The location must be given by coordinates. Requires a "One Call API" subscription,
  see `one_call_v3/2`.

  ## Options

    * `:date` - required, a `Date` or `"YYYY-MM-DD"`, from 1979-01-02 up to 1.5 years
      ahead
    * `:tz` - timezone offset such as `"+03:00"`; defaults to the location's timezone
    * `:units`, `:lang`

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.day_summary(location, date: ~D[2024-01-01], units: :metric)
      {:ok, %{"date" => "2024-01-01", "temperature" => %{"min" => 3.2, "max" => 7.9, ...}, ...}}

  """
  @spec day_summary(location(), options()) :: result()
  def day_summary(location, opts \\ []) do
    Client.fetch(:day_summary, location, opts)
  end

  @doc """
  Fetches One Call API 3.0 day summaries for multiple locations concurrently.
  Each location is one billable call. See `day_summary/2`.
  """
  @spec day_summary_batch([location()], options()) :: batch_results()
  def day_summary_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:day_summary, locations, opts)
  end

  @doc """
  Fetches a human-readable weather overview using One Call API 3.0 (`/onecall/overview`).

  The location must be given by coordinates. Requires a "One Call API" subscription,
  see `one_call_v3/2`.

  ## Options

    * `:date` - a `Date` or `"YYYY-MM-DD"`; only today and tomorrow are available
      (default: today in the location's timezone)
    * `:units`

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.weather_overview(location, units: :metric)
      {:ok, %{"date" => "2024-05-13", "weather_overview" => "The current weather is ..."}}

  """
  @spec weather_overview(location(), options()) :: result()
  def weather_overview(location, opts \\ []) do
    Client.fetch(:weather_overview, location, opts)
  end

  @doc """
  Fetches One Call API 3.0 weather overviews for multiple locations concurrently.
  Each location is one billable call. See `weather_overview/2`.
  """
  @spec weather_overview_batch([location()], options()) :: batch_results()
  def weather_overview_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:weather_overview, locations, opts)
  end

  @doc """
  Fetches hourly historical weather from the History API
  (`history.openweathermap.org/data/2.5/history/city`, `type=hour`).

  Requires a plan that includes the History API (Professional and above, or the student
  plan). OpenWeatherMap recommends coordinates; city name and city ID locations still
  work but are deprecated upstream. On Professional and Expert plans one response holds at
  most one week of data, counted from `:start`.

  ## Options

    * `:start` - start of the period, Unix time (UTC)
    * `:end` - end of the period, Unix time (UTC), or
    * `:cnt` - number of hourly timestamps, instead of `:end`
    * `:units`

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.weather_history(location, start: 1_700_000_000, cnt: 24, units: :metric)
      {:ok, %{"cnt" => 24, "list" => [%{"dt" => 1700000000, "main" => %{"temp" => 9.1}}, ...]}}

  """
  @spec weather_history(location(), options()) :: result()
  def weather_history(location, opts \\ []) do
    Client.fetch(:weather_history, location, opts)
  end

  @doc """
  Fetches hourly historical weather for multiple locations concurrently.
  See `weather_history/2`.
  """
  @spec weather_history_batch([location()], options()) :: batch_results()
  def weather_history_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:weather_history, locations, opts)
  end

  @doc """
  Fetches current air pollution data for a location.

  Returns Air Quality Index, from 1 (good) to 5 (very poor), and concentrations of
  pollutants: CO, NO, NO2, O3, SO2, NH3, PM2.5, and PM10.

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.air_pollution(location)
      {:ok, %{"list" => [%{"main" => %{"aqi" => 2}, "components" => %{...}}]}}

  """
  @spec air_pollution(location(), options()) :: result()
  def air_pollution(location, opts \\ []) do
    Client.fetch(:air_pollution, location, opts)
  end

  @doc """
  Fetches air pollution data for multiple locations concurrently.
  """
  @spec air_pollution_batch([location()], options()) :: batch_results()
  def air_pollution_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:air_pollution, locations, opts)
  end

  @doc """
  Fetches air pollution forecast for 4 days with 1-hour step.

  ## Examples

      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.air_pollution_forecast(location)
      {:ok, %{"list" => [%{"dt" => ..., "main" => %{"aqi" => 1}, ...}]}}

  """
  @spec air_pollution_forecast(location(), options()) :: result()
  def air_pollution_forecast(location, opts \\ []) do
    Client.fetch(:air_pollution_forecast, location, opts)
  end

  @doc """
  Fetches air pollution forecast for multiple locations concurrently.
  """
  @spec air_pollution_forecast_batch([location()], options()) :: batch_results()
  def air_pollution_forecast_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:air_pollution_forecast, locations, opts)
  end

  @doc """
  Fetches historical air pollution data for a time range.

  Requires `start` and `end` Unix timestamps in options. Data is available from
  27 November 2020.

  ## Examples

      iex> now = System.system_time(:second)
      iex> yesterday = now - 86400
      iex> location = ExOwm.Location.by_coords(52.374031, 4.88969)
      iex> ExOwm.air_pollution_history(location, start: yesterday, end: now)
      {:ok, %{"list" => [...]}}

  """
  @spec air_pollution_history(location(), options()) :: result()
  def air_pollution_history(location, opts \\ []) do
    Client.fetch(:air_pollution_history, location, opts)
  end

  @doc """
  Fetches historical air pollution data for multiple locations concurrently.
  """
  @spec air_pollution_history_batch([location()], options()) :: batch_results()
  def air_pollution_history_batch(locations, opts \\ []) when is_list(locations) do
    Client.fetch_batch(:air_pollution_history, locations, opts)
  end

  @doc """
  Geocodes a location query to coordinates.

  Returns a list of matching locations with lat/lon coordinates.

  ## Parameters

    * `query` - City name, optionally with state code and country code (e.g., "London", "London,GB", "London,Ontario,CA")
    * `opts` - Options including `:limit` (default: 5, max results)

  ## Examples

      iex> ExOwm.geocode("London", limit: 5)
      {:ok, [%{"name" => "London", "lat" => 51.5073219, "lon" => -0.1276474, "country" => "GB"}, ...]}

      iex> ExOwm.geocode("Warsaw,PL")
      {:ok, [%{"name" => "Warsaw", "lat" => 52.2319581, "lon" => 21.0067249, ...}]}

  """
  @spec geocode(String.t(), options()) :: list_result()
  def geocode(query, opts \\ []) when is_binary(query) do
    location = %Location{type: :geocode_query, query: query}
    Client.fetch(:geocode, location, Keyword.put(opts, :q, query))
  end

  @doc """
  Geocodes a zip/post code to the coordinates of its centroid.

  This is a geocoding call (`/geo/1.0/zip`). To get weather for a zip code, pass
  `ExOwm.Location.by_zip/2` to a weather function instead.

  Unlike `geocode/2`, the result is a single map, not a list.

  ## Parameters

    * `zip` - Zip/post code
    * `opts` - Options including `:country` (required, ISO 3166 country code)

  ## Examples

      iex> ExOwm.geocode_zip("E14", country: "GB")
      {:ok, %{"zip" => "E14", "name" => "London", "lat" => 51.5073, "lon" => -0.0172, "country" => "GB"}}

  """
  @spec geocode_zip(String.t(), options()) :: result()
  def geocode_zip(zip, opts) when is_binary(zip) and is_list(opts) do
    Client.fetch(:geocode_zip, Location.by_zip(zip, opts), opts)
  end

  @doc """
  Reverse geocodes coordinates to location names.

  Returns a list of locations at or near the given coordinates.

  ## Parameters

    * `lat` - Latitude
    * `lon` - Longitude
    * `opts` - Options including `:limit` (default: 5, max results)

  ## Examples

      iex> ExOwm.reverse_geocode(52.374031, 4.88969, limit: 1)
      {:ok, [%{"name" => "Amsterdam", "lat" => 52.374031, "lon" => 4.88969, ...}]}

  """
  @spec reverse_geocode(number(), number(), options()) :: list_result()
  def reverse_geocode(lat, lon, opts \\ []) when is_number(lat) and is_number(lon) do
    location = Location.by_coords(lat, lon)
    Client.fetch(:reverse_geocode, location, opts)
  end

  # ============================================================================
  # Deprecated API (v1.x compatibility)
  # ============================================================================

  @deprecated "Use ExOwm.current_weather/2 or ExOwm.current_weather_batch/2 instead"
  @doc false
  def get_current_weather(locations, opts \\ [])

  def get_current_weather(locations, opts) when is_list(locations) do
    current_weather_batch(locations, opts)
  end

  def get_current_weather(location, opts) when is_map(location) do
    [current_weather(location, opts)]
  end

  @deprecated "Use ExOwm.one_call_v3/2 or ExOwm.one_call_v3_batch/2 (One Call API 3.0) instead"
  @doc false
  def get_weather(locations, opts \\ [])

  def get_weather(locations, opts) when is_list(locations) do
    one_call_batch(locations, opts)
  end

  def get_weather(location, opts) when is_map(location) do
    [one_call(location, opts)]
  end

  @deprecated "Use ExOwm.forecast_5day/2 or ExOwm.forecast_5day_batch/2 instead"
  @doc false
  def get_five_day_forecast(locations, opts \\ [])

  def get_five_day_forecast(locations, opts) when is_list(locations) do
    forecast_5day_batch(locations, opts)
  end

  def get_five_day_forecast(location, opts) when is_map(location) do
    [forecast_5day(location, opts)]
  end

  @deprecated "Use ExOwm.forecast_hourly/2 or ExOwm.forecast_hourly_batch/2 instead"
  @doc false
  def get_hourly_forecast(locations, opts \\ [])

  def get_hourly_forecast(locations, opts) when is_list(locations) do
    forecast_hourly_batch(locations, opts)
  end

  def get_hourly_forecast(location, opts) when is_map(location) do
    [forecast_hourly(location, opts)]
  end

  @deprecated "Use ExOwm.forecast_16day/2 or ExOwm.forecast_16day_batch/2 instead"
  @doc false
  def get_sixteen_day_forecast(locations, opts \\ [])

  def get_sixteen_day_forecast(locations, opts) when is_list(locations) do
    forecast_16day_batch(locations, opts)
  end

  def get_sixteen_day_forecast(location, opts) when is_map(location) do
    [forecast_16day(location, opts)]
  end

  @deprecated "Use ExOwm.historical_v3/2 or ExOwm.historical_v3_batch/2 (One Call API 3.0) instead"
  @doc false
  def get_historical_weather(locations, opts \\ [])

  def get_historical_weather(locations, opts) when is_list(locations) do
    historical_batch(locations, opts)
  end

  def get_historical_weather(location, opts) when is_map(location) do
    [historical(location, opts)]
  end
end
