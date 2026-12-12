# Caching

By default every call is a request to OpenWeatherMap. To limit their number, cache the
results in your application, where you know how old the data may be.

ExOwm also has a simple built-in cache. It is off by default since 2.2 and will be removed
in 3.0.

## Enabling the built-in cache

```elixir
config :ex_owm, cache_enabled: true
```

Set this before `:ex_owm` starts. Enabling the cache at runtime does not work, because the
cache process is started together with the application. The settings below have no effect
while the cache is off.

The cache keeps successful responses in memory, on each node separately. Errors are never
cached.

Two calls share a cached response only if they go to the same endpoint with the same
location and the same options sent to OpenWeatherMap, such as `units` or `lang`.
Coordinates are not rounded, so `52.37` and `52.3701` are different locations.

## Time to live

| Functions | Default |
|---|---|
| `current_weather`, `one_call_v3`, `one_call`, air pollution, geocoding | 10 minutes |
| `forecast_5day`, `forecast_hourly`, `historical_v3`, `day_summary`, `weather_overview` | 1 hour |
| `forecast_16day`, `forecast_30day` | 6 hours |
| `weather_history`, `historical` | 24 hours |

The first of these that is set wins:

```elixir
# 1. For one call
ExOwm.current_weather(location, ttl: :timer.minutes(1))

# 2. For one endpoint
config :ex_owm, current_weather_ttl: :timer.minutes(5)

# 3. For all endpoints, replacing the defaults above
config :ex_owm, default_ttl: :timer.minutes(10)
```

`:ttl` applies when a response is stored. It does not refresh a response that is already cached.

## Size

The cache holds up to 1,000 entries or 20 MB and is cleaned every hour, so an entry can be
removed before its time to live ends. To change that, use the options of
[`Nebulex.Adapters.Local`](https://hexdocs.pm/nebulex/2.6.5/Nebulex.Adapters.Local.html):

```elixir
config :ex_owm, ExOwm.Cache, max_size: 10_000
```

## Is the cache useful?

[Telemetry](telemetry.md) events carry `cache: :hit` or `cache: :miss`. If you see almost no
hits, leave the cache off.
