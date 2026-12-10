defmodule ExOwm.RequestURL do
  @moduledoc """
  Module responsible for building request URLs for OpenWeatherMap API calls.

  Uses URI structs to construct proper HTTPS URLs with query parameters.
  """

  alias ExOwm.Location

  @api_hosts %{
    regular: "api.openweathermap.org",
    pro: "pro.openweathermap.org",
    history: "history.openweathermap.org"
  }

  @api_paths %{
    get_weather: {:regular, "/data/2.5/onecall"},
    get_current_weather: {:regular, "/data/2.5/weather"},
    get_five_day_forecast: {:regular, "/data/2.5/forecast"},
    get_hourly_forecast: {:pro, "/data/2.5/forecast/hourly"},
    get_sixteen_day_forecast: {:regular, "/data/2.5/forecast/daily"},
    get_thirty_day_forecast: {:pro, "/data/2.5/forecast/climate"},
    get_historical_weather: {:regular, "/data/2.5/onecall/timemachine"},
    get_weather_v3: {:regular, "/data/3.0/onecall"},
    get_historical_weather_v3: {:regular, "/data/3.0/onecall/timemachine"},
    get_day_summary: {:regular, "/data/3.0/onecall/day_summary"},
    get_weather_overview: {:regular, "/data/3.0/onecall/overview"},
    get_weather_history: {:history, "/data/2.5/history/city"},
    get_air_pollution: {:regular, "/data/2.5/air_pollution"},
    get_air_pollution_forecast: {:regular, "/data/2.5/air_pollution/forecast"},
    get_air_pollution_history: {:regular, "/data/2.5/air_pollution/history"},
    geocode_direct: {:regular, "/geo/1.0/direct"},
    geocode_zip: {:regular, "/geo/1.0/zip"},
    geocode_reverse: {:regular, "/geo/1.0/reverse"}
  }

  # Parameters an endpoint always sends, overriding any caller option with the same name.
  @fixed_params %{
    get_weather_history: [{"type", "hour"}]
  }

  @typedoc false
  @type request :: %{
          base_url: String.t(),
          path: String.t(),
          params: [{String.t(), String.t()}]
        }

  @doc """
  Builds a complete HTTPS request URL for the OpenWeatherMap API.

  ## Parameters

    - `api_call_type` (atom): The type of API call (e.g., `:get_weather`, `:get_current_weather`).
    - `location` (%ExOwm.Location{}): The location struct.
    - `opts` (keyword list): Optional parameters (e.g., type, mode, units, cnt, lang).

  ## Returns

    - (String.t()): The constructed HTTPS request URL, including the API key.

  ## Examples

      iex> location = ExOwm.Location.by_city("Warsaw")
      iex> ExOwm.RequestURL.build_url(:get_current_weather, location, units: :metric)
      "https://api.openweathermap.org/data/2.5/weather?q=Warsaw&units=metric&appid=..."

  """
  @spec build_url(atom, Location.t(), keyword) :: String.t()
  def build_url(api_call_type, %Location{} = location, opts) do
    %{base_url: base_url, path: path, params: params} =
      build_request(api_call_type, location, opts)

    "#{base_url}#{path}?#{URI.encode_query(params ++ api_key_params())}"
  end

  @doc false
  @spec build_request(atom, Location.t(), keyword) :: request()
  def build_request(api_call_type, %Location{} = location, opts) do
    {host_type, path} = Map.fetch!(@api_paths, api_call_type)
    fixed_params = Map.get(@fixed_params, api_call_type, [])
    fixed_keys = Enum.map(fixed_params, &elem(&1, 0))

    params =
      add_location_params([], location)
      |> add_optional_params(opts)
      |> Enum.reject(fn {key, _value} -> key in fixed_keys end)
      |> Enum.concat(fixed_params)
      |> Enum.map(fn {key, value} -> {key, to_string(value)} end)
      |> Enum.sort()

    %{base_url: "https://" <> Map.fetch!(@api_hosts, host_type), path: path, params: params}
  end

  @doc false
  @spec api_key_params() :: [{String.t(), String.t()}]
  def api_key_params do
    [{"appid", to_string(Application.get_env(:ex_owm, :api_key))}]
  end

  defp add_location_params(params, %Location{type: :city, city: city, country: nil}),
    do: [{"q", city} | params]

  defp add_location_params(params, %Location{type: :city, city: city, country: country}),
    do: [{"q", "#{city},#{country}"} | params]

  defp add_location_params(params, %Location{type: :id, id: id}),
    do: [{"id", id} | params]

  defp add_location_params(params, %Location{type: :coords, lat: lat, lon: lon, dt: nil}),
    do: [{"lat", lat}, {"lon", lon} | params]

  defp add_location_params(params, %Location{type: :coords, lat: lat, lon: lon, dt: dt}),
    do: [{"lat", lat}, {"lon", lon}, {"dt", dt} | params]

  defp add_location_params(params, %Location{type: :zip, zip: zip, country: country}),
    do: [{"zip", "#{zip},#{country}"} | params]

  defp add_location_params(params, %Location{type: :geocode_query}),
    do: params

  defp add_optional_params(params, opts) do
    params
    |> add_optional_param(opts, :type, &map_type/1)
    |> add_optional_param(opts, :mode, &map_mode/1)
    |> add_optional_param(opts, :units, &map_units/1)
    |> add_optional_param(opts, :cnt, &to_string/1)
    |> add_optional_param(opts, :lang, &to_string/1)
    |> add_optional_param(opts, :limit, &to_string/1)
    |> add_optional_param(opts, :q, &to_string/1)
    |> add_optional_param(opts, :start, &to_string/1)
    |> add_optional_param(opts, :end, &to_string/1)
    |> add_optional_param(opts, :exclude, &map_exclude/1)
    |> add_optional_param(opts, :date, &map_date/1)
    |> add_optional_param(opts, :tz, &to_string/1)
  end

  defp add_optional_param(params, opts, key, mapper) do
    case Keyword.get(opts, key) do
      nil -> params
      value -> [{to_string(key), mapper.(value)} | params]
    end
  end

  defp map_type(:like), do: "like"
  defp map_type(:accurate), do: "accurate"

  defp map_mode(:xml), do: "xml"

  defp map_units(:standard), do: "standard"
  defp map_units(:metric), do: "metric"
  defp map_units(:imperial), do: "imperial"

  defp map_exclude(parts) when is_list(parts), do: Enum.map_join(parts, ",", &to_string/1)
  defp map_exclude(parts) when is_binary(parts), do: parts

  defp map_date(%Date{} = date), do: Date.to_iso8601(date)
  defp map_date(date) when is_binary(date), do: date
end
