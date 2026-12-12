defmodule ExOwm.ApplicationTest do
  # Restarts :ex_owm with different settings: not async.
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers

  alias ExOwm.{Cache, Location}

  setup :setup_owm_stub

  setup %{bypass: bypass} do
    stub_owm(bypass, fn conn -> {200, %{"name" => conn.query_params["q"]}} end)

    env = Application.get_all_env(:ex_owm)
    on_exit(fn -> restart_ex_owm(env) end)

    {:ok, env: env}
  end

  @warsaw Location.by_city("Warsaw")

  describe "by default" do
    test "there is no cache: every call reaches the API", %{env: env} do
      refute Keyword.has_key?(env, :cache_enabled)
      restart_ex_owm(env)
      assert Process.whereis(Cache) == nil

      assert {:ok, %{"name" => "Warsaw"}} = ExOwm.current_weather(@warsaw)
      # :ttl is accepted and has no effect
      assert {:ok, %{"name" => "Warsaw"}} = ExOwm.current_weather(@warsaw, ttl: 60_000)
      assert [{:ok, _}, {:ok, _}] = ExOwm.current_weather_batch([@warsaw, @warsaw])
      assert length(owm_requests()) == 4
    end

    test "nothing is logged at start", %{env: env} do
      refute restart_ex_owm(env) =~ "[ex_owm]"
    end
  end

  test "cache_enabled: true starts the cache and warns about its removal", %{env: env} do
    log = restart_ex_owm([cache_enabled: true, current_weather_ttl: 60_000] ++ env)

    assert [_, _] = String.split(log, "[ex_owm]")
    assert log =~ "removed in ExOwm 3.0"

    assert {:ok, first} = ExOwm.current_weather(@warsaw)
    assert {:ok, ^first} = ExOwm.current_weather(@warsaw)
    assert length(owm_requests()) == 1
  end

  test "cache settings without :cache_enabled are reported in one warning", %{env: env} do
    for {setting, value} <- [
          {Cache, [max_size: 10]},
          {:default_ttl, 60_000},
          {:geocode_zip_ttl, 60_000}
        ] do
      log = restart_ex_owm([{setting, value} | env])
      assert log =~ "settings have no effect: #{inspect(setting)}."
      assert Process.whereis(Cache) == nil
    end

    log = restart_ex_owm([default_ttl: 60_000, geocode_ttl: 60_000] ++ env)
    assert [_, _] = String.split(log, "[ex_owm]")
    assert log =~ ":default_ttl, :geocode_ttl."
  end

  test "cache_enabled: false is silent, also next to other cache settings", %{env: env} do
    refute restart_ex_owm([cache_enabled: false, default_ttl: 60_000] ++ env) =~ "[ex_owm]"
    assert Process.whereis(Cache) == nil
  end
end
