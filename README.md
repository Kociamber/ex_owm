# ExOwm

[![Hex Version](https://img.shields.io/hexpm/v/ex_owm.svg)](https://hex.pm/packages/ex_owm) [![Downloads](https://img.shields.io/hexpm/dt/ex_owm.svg)](https://hex.pm/packages/ex_owm) [![Hex Docs](https://img.shields.io/badge/docs-hexpm-blue.svg)](https://hexdocs.pm/ex_owm/) [![CI](https://github.com/Kociamber/ex_owm/actions/workflows/test.yml/badge.svg)](https://github.com/Kociamber/ex_owm/actions/workflows/test.yml)

[OpenWeatherMap](https://openweathermap.org/api) API client for Elixir.

- Current weather, forecasts, historical data, One Call 3.0, air pollution and geocoding
- Retries for timeouts and server errors
- One [error struct](#errors) for every failure
- [Telemetry](guides/telemetry.md) events for every call
- Built on [Req](https://hexdocs.pm/req), so it is easy to configure and to [stub in tests](guides/testing.md)

## Installation

Add `ex_owm` to your dependencies in `mix.exs`. It requires Elixir 1.17 or later.

```elixir
def deps do
  [
    {:ex_owm, "~> 2.2"}
  ]
end
```

Create a free [API key](https://home.openweathermap.org/api_keys) and add it to your
configuration:

```elixir
# config/runtime.exs
config :ex_owm, api_key: System.fetch_env!("OWM_API_KEY")
```

A new key can take up to two hours to activate. Until then calls return
`{:error, :api_key_invalid, _}`.

## Usage

```elixir
location = ExOwm.Location.by_coords(52.2297, 21.0122)

{:ok, weather} = ExOwm.current_weather(location, units: :metric, lang: :pl)
weather["main"]["temp"]
#=> 21.5
```

Results are the decoded JSON from OpenWeatherMap, with string keys.

Use geocoding to find the coordinates of a place:

```elixir
{:ok, [%{"lat" => lat, "lon" => lon} | _]} = ExOwm.geocode("Warsaw,PL", limit: 1)
```

### Errors

Errors are tuples of two or three elements. `ExOwm.Error.normalize/1` turns them into one
struct:

```elixir
case location |> ExOwm.current_weather() |> ExOwm.Error.normalize() do
  {:ok, weather} -> {:ok, weather}
  {:error, %ExOwm.Error{reason: :not_found}} -> {:error, "unknown city"}
  {:error, %ExOwm.Error{} = error} -> {:error, error.message}
end
```

All reasons are listed in the [`ExOwm.Error`](https://hexdocs.pm/ex_owm/ExOwm.Error.html) docs.

### HTTP options

Set [Req options](https://hexdocs.pm/req/Req.html#new/1) for all calls, or pass
`:req_options` to a single call:

```elixir
config :ex_owm, req_options: [receive_timeout: 5_000]
```

## Supported APIs

| Data | Functions | [Plan](https://openweathermap.org/price) |
|---|---|---|
| Current weather | `current_weather` | Free |
| Forecast, 5 days / 3 hours | `forecast_5day` | Free |
| Air pollution | `air_pollution`, `air_pollution_forecast`, `air_pollution_history` | Free |
| Geocoding | `geocode`, `geocode_zip`, `reverse_geocode` | Free |
| One Call 3.0 | `one_call_v3`, `historical_v3`, `day_summary`, `weather_overview` | One Call subscription |
| Forecast, 16 days | `forecast_16day` | Startup or higher |
| Forecast, hourly and 30 days | `forecast_hourly`, `forecast_30day` | Developer or higher |
| Hourly history | `weather_history` | Professional or higher |

See [HexDocs](https://hexdocs.pm/ex_owm/ExOwm.html) for the options of each function.

## Documentation

- [API reference](https://hexdocs.pm/ex_owm/ExOwm.html)
- [Caching](guides/caching.md)
- [Testing your application](guides/testing.md)
- [Telemetry](guides/telemetry.md)
- [Upgrading from an older version](UPGRADE.md)

## License

MIT, see [LICENSE.md](LICENSE.md).
