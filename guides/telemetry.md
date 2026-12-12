# Telemetry

ExOwm emits [telemetry](https://hexdocs.pm/telemetry) events for every call.

| Event | Measurements | Metadata |
|---|---|---|
| `[:ex_owm, :request, :start]` | `system_time`, `monotonic_time` | `endpoint`, `location`, `cache` |
| `[:ex_owm, :request, :stop]` | `duration`, `monotonic_time` | the same and `result` |
| `[:ex_owm, :request, :exception]` | `duration`, `monotonic_time` | the same as start and `kind`, `reason`, `stacktrace` |

- `endpoint` - the function name, such as `:current_weather` or `:geocode`
- `location` - an `ExOwm.Location` struct
- `cache` - `:disabled`, or `:hit` (no HTTP request) and `:miss` if the
  [built-in cache](caching.md) is on
- `result` - the value returned to the caller
- `duration` - in native time units, including retries

A returned error is a `:stop` event. `:exception` means that sending the request raised, for
example because of an invalid `:req_options` entry. Invalid options and locations, such as
`units: :kelvin`, raise before any event.

## Example

Log the duration of every call that reached OpenWeatherMap:

```elixir
defmodule MyApp.OwmTelemetry do
  require Logger

  def attach do
    :telemetry.attach("my-app-owm", [:ex_owm, :request, :stop], &__MODULE__.handle_event/4, nil)
  end

  def handle_event(_event, _measurements, %{cache: :hit}, _config), do: :ok

  def handle_event(_event, %{duration: duration}, %{endpoint: endpoint}, _config) do
    Logger.info("#{endpoint} took #{System.convert_time_unit(duration, :native, :millisecond)} ms")
  end
end
```

Call `MyApp.OwmTelemetry.attach()` in your application's `start/2`.

## API key in HTTP traces

ExOwm events never contain the API key. OpenWeatherMap takes it as the `appid` query
parameter, though, so tools that trace HTTP requests (Finch telemetry, OpenTelemetry) see
it in the URL. Remove query strings there.
