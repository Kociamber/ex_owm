defmodule ExOwm.EndpointTest do
  # Global application env and cache: not async.
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers

  alias ExOwm.{Cache, Client, Location, RequestURL}

  setup [:setup_owm_stub, :setup_cache]

  @api "api.openweathermap.org"
  @pro "pro.openweathermap.org"
  @history "history.openweathermap.org"

  @coords Location.by_coords(52.37, 4.89)
  @coords_params [{"lat", "52.37"}, {"lon", "4.89"}]

  # {endpoint, build_url/3 call type, host, path, default cache TTL in ms}
  @golden [
    {:current_weather, :get_current_weather, @api, "/data/2.5/weather", 600_000},
    {:one_call, :get_weather, @api, "/data/2.5/onecall", 600_000},
    {:one_call_v3, :get_weather_v3, @api, "/data/3.0/onecall", 600_000},
    {:forecast_5day, :get_five_day_forecast, @api, "/data/2.5/forecast", 3_600_000},
    {:forecast_hourly, :get_hourly_forecast, @pro, "/data/2.5/forecast/hourly", 3_600_000},
    {:forecast_16day, :get_sixteen_day_forecast, @api, "/data/2.5/forecast/daily", 21_600_000},
    {:forecast_30day, :get_thirty_day_forecast, @pro, "/data/2.5/forecast/climate", 21_600_000},
    {:historical, :get_historical_weather, @api, "/data/2.5/onecall/timemachine", 86_400_000},
    {:historical_v3, :get_historical_weather_v3, @api, "/data/3.0/onecall/timemachine",
     3_600_000},
    {:day_summary, :get_day_summary, @api, "/data/3.0/onecall/day_summary", 3_600_000},
    {:weather_overview, :get_weather_overview, @api, "/data/3.0/onecall/overview", 3_600_000},
    {:weather_history, :get_weather_history, @history, "/data/2.5/history/city", 86_400_000},
    {:air_pollution, :get_air_pollution, @api, "/data/2.5/air_pollution", 600_000},
    {:air_pollution_forecast, :get_air_pollution_forecast, @api,
     "/data/2.5/air_pollution/forecast", 600_000},
    {:air_pollution_history, :get_air_pollution_history, @api, "/data/2.5/air_pollution/history",
     600_000},
    {:geocode, :geocode_direct, @api, "/geo/1.0/direct", 600_000},
    {:geocode_zip, :geocode_zip, @api, "/geo/1.0/zip", 600_000},
    {:reverse_geocode, :geocode_reverse, @api, "/geo/1.0/reverse", 600_000}
  ]

  setup do
    test_pid = self()

    Application.put_env(:ex_owm, :req_options,
      plug: fn conn ->
        send(test_pid, {:sent, "#{conn.scheme}://#{conn.host}#{conn.request_path}"})
        Req.Test.json(conn, %{})
      end
    )
  end

  for {endpoint, api_type, host, path, ttl} <- @golden do
    @endpoint endpoint
    @api_type api_type
    @url "https://#{host}#{path}"
    @path path
    @params if endpoint == :weather_history,
              do: @coords_params ++ [{"type", "hour"}],
              else: @coords_params
    @ttl ttl

    test "#{endpoint}: host, path, params and default TTL" do
      assert {:ok, %{}} = Client.fetch(@endpoint, @coords)
      assert_received {:sent, @url}
      assert_cached_for(@ttl, {@endpoint, @path, @params})
    end

    test "#{endpoint}: build_url/3 accepts #{inspect(api_type)}" do
      query = URI.encode_query(@params ++ [{"appid", test_api_key()}])
      assert RequestURL.build_url(@api_type, @coords, []) == "#{@url}?#{query}"
    end

    test "#{endpoint}: TTL precedence is call option, endpoint env, default env, built-in" do
      on_exit(fn ->
        Application.delete_env(:ex_owm, :default_ttl)
        Application.delete_env(:ex_owm, :"#{@endpoint}_ttl")
      end)

      key = {@endpoint, @path, @params}

      Application.put_env(:ex_owm, :default_ttl, 1_000_000)
      Client.fetch(@endpoint, @coords)
      assert_cached_for(1_000_000, key)

      Application.put_env(:ex_owm, :"#{@endpoint}_ttl", 2_000_000)
      Client.fetch(@endpoint, @coords)
      assert_cached_for(2_000_000, key)

      Client.fetch(@endpoint, @coords, ttl: 3_000_000)
      assert_cached_for(3_000_000, key)
    end
  end

  test "the golden table covers every endpoint" do
    assert @golden |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.sort(Client.endpoints())
  end

  defp assert_cached_for(ttl, key) do
    assert_in_delta Cache.ttl(key), ttl, 5_000
    Cache.delete(key)
  end
end
