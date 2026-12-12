defmodule ExOwm.Endpoint do
  @moduledoc false

  @typedoc """
  What differs between endpoints.

  `api_type` is the call type `ExOwm.RequestURL.build_url/3` accepts, `default_ttl` is the
  cache TTL in ms when neither the call nor the config sets one, and `fixed_params` are
  always sent, overriding a caller option of the same name.
  """
  @type t :: %{
          name: atom(),
          api_type: atom(),
          host: String.t(),
          path: String.t(),
          default_ttl: pos_integer(),
          fixed_params: [{String.t(), String.t()}]
        }

  @api "api.openweathermap.org"
  @pro "pro.openweathermap.org"
  @history "history.openweathermap.org"

  @defaults %{fixed_params: []}

  @entries [
    %{
      name: :current_weather,
      api_type: :get_current_weather,
      host: @api,
      path: "/data/2.5/weather",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :one_call,
      api_type: :get_weather,
      host: @api,
      path: "/data/2.5/onecall",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :one_call_v3,
      api_type: :get_weather_v3,
      host: @api,
      path: "/data/3.0/onecall",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :forecast_5day,
      api_type: :get_five_day_forecast,
      host: @api,
      path: "/data/2.5/forecast",
      default_ttl: :timer.hours(1)
    },
    %{
      name: :forecast_hourly,
      api_type: :get_hourly_forecast,
      host: @pro,
      path: "/data/2.5/forecast/hourly",
      default_ttl: :timer.hours(1)
    },
    %{
      name: :forecast_16day,
      api_type: :get_sixteen_day_forecast,
      host: @api,
      path: "/data/2.5/forecast/daily",
      default_ttl: :timer.hours(6)
    },
    %{
      name: :forecast_30day,
      api_type: :get_thirty_day_forecast,
      host: @pro,
      path: "/data/2.5/forecast/climate",
      default_ttl: :timer.hours(6)
    },
    %{
      name: :historical,
      api_type: :get_historical_weather,
      host: @api,
      path: "/data/2.5/onecall/timemachine",
      default_ttl: :timer.hours(24)
    },
    %{
      name: :historical_v3,
      api_type: :get_historical_weather_v3,
      host: @api,
      path: "/data/3.0/onecall/timemachine",
      default_ttl: :timer.hours(1)
    },
    %{
      name: :day_summary,
      api_type: :get_day_summary,
      host: @api,
      path: "/data/3.0/onecall/day_summary",
      default_ttl: :timer.hours(1)
    },
    %{
      name: :weather_overview,
      api_type: :get_weather_overview,
      host: @api,
      path: "/data/3.0/onecall/overview",
      default_ttl: :timer.hours(1)
    },
    %{
      name: :weather_history,
      api_type: :get_weather_history,
      host: @history,
      path: "/data/2.5/history/city",
      default_ttl: :timer.hours(24),
      fixed_params: [{"type", "hour"}]
    },
    %{
      name: :air_pollution,
      api_type: :get_air_pollution,
      host: @api,
      path: "/data/2.5/air_pollution",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :air_pollution_forecast,
      api_type: :get_air_pollution_forecast,
      host: @api,
      path: "/data/2.5/air_pollution/forecast",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :air_pollution_history,
      api_type: :get_air_pollution_history,
      host: @api,
      path: "/data/2.5/air_pollution/history",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :geocode,
      api_type: :geocode_direct,
      host: @api,
      path: "/geo/1.0/direct",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :geocode_zip,
      api_type: :geocode_zip,
      host: @api,
      path: "/geo/1.0/zip",
      default_ttl: :timer.minutes(10)
    },
    %{
      name: :reverse_geocode,
      api_type: :geocode_reverse,
      host: @api,
      path: "/geo/1.0/reverse",
      default_ttl: :timer.minutes(10)
    }
  ]

  @endpoints Enum.map(@entries, &Map.merge(@defaults, &1))

  @fields [:api_type, :default_ttl, :fixed_params, :host, :name, :path]

  for endpoint <- @endpoints do
    valid? =
      Enum.sort(Map.keys(endpoint)) == @fields and
        is_atom(endpoint.name) and is_atom(endpoint.api_type) and
        endpoint.host in [@api, @pro, @history] and
        match?("/" <> _, endpoint.path) and
        is_integer(endpoint.default_ttl) and endpoint.default_ttl > 0 and
        Enum.all?(endpoint.fixed_params, &match?({"" <> _, "" <> _}, &1))

    if not valid?, do: raise(ArgumentError, "malformed endpoint: #{inspect(endpoint)}")
  end

  @by_name Map.new(@endpoints, &{&1.name, &1})
  @by_api_type Map.new(@endpoints, &{&1.api_type, &1})

  if map_size(@by_name) != length(@endpoints) or map_size(@by_api_type) != length(@endpoints) do
    raise ArgumentError, "duplicate endpoint :name or :api_type"
  end

  @spec names() :: [atom()]
  def names, do: Enum.map(@endpoints, & &1.name)

  @spec fetch!(atom()) :: t()
  def fetch!(name), do: Map.fetch!(@by_name, name)

  @spec fetch_by_api_type!(atom()) :: t()
  def fetch_by_api_type!(api_type), do: Map.fetch!(@by_api_type, api_type)
end
