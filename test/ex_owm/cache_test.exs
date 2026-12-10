defmodule ExOwm.CacheTest do
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers

  alias ExOwm.Location
  alias Nebulex.Adapters.Local.Generation

  setup :setup_owm_stub

  setup %{bypass: bypass} do
    # Echo back the query so each test can tell which request produced a result.
    stub_owm(bypass, fn conn -> {200, Map.delete(conn.query_params, "appid")} end)
    :ok
  end

  @warsaw Location.by_city("Warsaw")
  @coords Location.by_coords(52.37, 4.89)

  test "different units are cached separately" do
    assert {:ok, %{"units" => "metric"}} = ExOwm.current_weather(@warsaw, units: :metric)
    assert {:ok, %{"units" => "imperial"}} = ExOwm.current_weather(@warsaw, units: :imperial)
    assert length(owm_requests()) == 2
  end

  test "identical calls hit the cache" do
    assert {:ok, first} = ExOwm.current_weather(@warsaw, units: :metric, lang: :pl)
    assert {:ok, ^first} = ExOwm.current_weather(@warsaw, lang: :pl, units: :metric)
    assert length(owm_requests()) == 1
  end

  test "lang and cnt are part of the cache key" do
    assert {:ok, %{"cnt" => "3", "lang" => "pl"}} =
             ExOwm.forecast_16day(@warsaw, cnt: 3, lang: :pl)

    assert {:ok, %{"cnt" => "16", "lang" => "pl"}} =
             ExOwm.forecast_16day(@warsaw, cnt: 16, lang: :pl)

    assert {:ok, %{"cnt" => "16", "lang" => "en"}} =
             ExOwm.forecast_16day(@warsaw, cnt: 16, lang: :en)

    assert length(owm_requests()) == 3
  end

  test "time ranges are part of the cache key" do
    assert {:ok, %{"start" => "1"}} = ExOwm.air_pollution_history(@coords, start: 1, end: 2)
    assert {:ok, %{"start" => "100"}} = ExOwm.air_pollution_history(@coords, start: 100, end: 200)

    with_dt = &Location.with_timestamp(@coords, &1)
    assert {:ok, %{"dt" => "1700000000"}} = ExOwm.historical_v3(with_dt.(1_700_000_000))
    assert {:ok, %{"dt" => "1700003600"}} = ExOwm.historical_v3(with_dt.(1_700_003_600))

    assert {:ok, %{"date" => "2024-01-01"}} = ExOwm.day_summary(@coords, date: ~D[2024-01-01])
    assert {:ok, %{"date" => "2024-01-02"}} = ExOwm.day_summary(@coords, date: ~D[2024-01-02])

    assert length(owm_requests()) == 6
  end

  test "geocoding limit is part of the cache key", %{bypass: bypass} do
    stub_owm(bypass, fn conn -> {200, [%{"limit" => conn.query_params["limit"]}]} end)

    assert {:ok, [%{"limit" => "1"}]} = ExOwm.geocode("London", limit: 1)
    assert {:ok, [%{"limit" => "5"}]} = ExOwm.geocode("London", limit: 5)
    assert length(owm_requests()) == 2
  end

  test "the same location on different endpoints is cached separately" do
    assert {:ok, _} = ExOwm.current_weather(@coords)
    assert {:ok, _} = ExOwm.forecast_5day(@coords)
    assert length(owm_requests()) == 2
  end

  test "local options do not split the cache" do
    assert {:ok, first} = ExOwm.current_weather(@warsaw, ttl: 60_000)

    assert {:ok, ^first} =
             ExOwm.current_weather(@warsaw, ttl: 120_000, req_options: [retry: false])

    assert length(owm_requests()) == 1
  end

  test "a failed call is not cached, so the next call can succeed", %{bypass: bypass} do
    Bypass.down(bypass)
    assert {:error, %Req.TransportError{reason: :econnrefused}} = ExOwm.current_weather(@warsaw)

    Bypass.up(bypass)
    assert {:ok, %{"q" => "Warsaw"}} = ExOwm.current_weather(@warsaw)
  end

  test "HTTP errors are not cached", %{bypass: bypass} do
    stub_owm(bypass, fn _conn -> {429, %{"cod" => 429}} end)
    assert {:error, :unknown_api_response, %{status: 429}} = ExOwm.current_weather(@warsaw)
    assert {:error, :unknown_api_response, %{status: 429}} = ExOwm.current_weather(@warsaw)
    assert length(owm_requests()) == 2
  end

  test ":ttl controls how long a result is cached" do
    assert {:ok, _} = ExOwm.current_weather(@warsaw, ttl: 50)
    Process.sleep(100)
    assert {:ok, _} = ExOwm.current_weather(@warsaw, ttl: 50)
    assert length(owm_requests()) == 2
  end

  test "with the cache disabled every call reaches the API" do
    Application.put_env(:ex_owm, :cache_enabled, false)

    assert {:ok, _} = ExOwm.current_weather(@warsaw)
    assert {:ok, _} = ExOwm.current_weather(@warsaw)
    assert length(owm_requests()) == 2
  end

  test "calls and batches work without the cache process, as with cache_enabled: false at start" do
    Application.put_env(:ex_owm, :cache_enabled, false)
    :ok = Supervisor.terminate_child(ExOwm.Supervisor, ExOwm.Cache)
    on_exit(fn -> {:ok, _pid} = Supervisor.restart_child(ExOwm.Supervisor, ExOwm.Cache) end)

    assert Process.whereis(ExOwm.Cache) == nil
    assert {:ok, %{"q" => "Warsaw"}} = ExOwm.current_weather(@warsaw)

    assert [{:ok, %{"q" => "A"}}, {:ok, %{"q" => "B"}}] =
             ExOwm.current_weather_batch([Location.by_city("A"), Location.by_city("B")])

    assert [{"GET", _, %{"q" => "Warsaw"}}, {"GET", _, _}, {"GET", _, _}] = owm_requests()
  end

  test "the cache evicts entries even when the host app does not configure it" do
    # config/config.exs no longer configures ExOwm.Cache, like a host application.
    assert Application.get_env(:ex_owm, ExOwm.Cache) == nil

    state = Generation.get_state(ExOwm.Cache)
    assert state.gc_interval == :timer.hours(1)
    assert state.max_size == 1_000
    assert state.allocated_memory == 20_000_000
  end

  test "the default backend is :ets, as host applications got in 2.0.0" do
    assert Generation.get_state(ExOwm.Cache).backend == :ets
  end
end
