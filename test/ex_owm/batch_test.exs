defmodule ExOwm.BatchTest do
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers
  import ExUnit.CaptureLog

  alias ExOwm.Location

  setup :setup_owm_stub

  setup %{bypass: bypass} do
    stub_owm(bypass, fn conn ->
      case conn.query_params["q"] do
        "Slow" ->
          Process.sleep(500)
          {200, %{"name" => "Slow"}}

        "Missing" ->
          {404, %{"cod" => "404", "message" => "city not found"}}

        name ->
          {200, %{"name" => name}}
      end
    end)

    :ok
  end

  defp names(results), do: Enum.map(results, fn {:ok, %{"name" => name}} -> name end)

  test "returns one result per location, in order" do
    cities = Enum.map(1..20, &"City#{&1}")

    results = ExOwm.current_weather_batch(Enum.map(cities, &Location.by_city/1))

    assert names(results) == cities
  end

  test "an API error stays in its own element" do
    results =
      ExOwm.current_weather_batch([
        Location.by_city("A"),
        Location.by_city("Missing"),
        Location.by_city("B")
      ])

    assert [{:ok, %{"name" => "A"}}, {:error, :not_found, _}, {:ok, %{"name" => "B"}}] = results
  end

  test "a slow location times out alone and the caller keeps running", %{bypass: bypass} do
    results =
      ExOwm.current_weather_batch(
        [Location.by_city("A"), Location.by_city("Slow"), Location.by_city("B")],
        timeout: 100
      )

    assert [{:ok, %{"name" => "A"}}, {:error, {:task_exit, :timeout}}, {:ok, %{"name" => "B"}}] =
             results

    assert Process.alive?(self())
    # The stub handler is still sleeping when the task is killed; tell Bypass that is fine.
    Bypass.pass(bypass)
  end

  test "an invalid location among valid ones fails alone and the caller keeps running" do
    log =
      capture_log(fn ->
        results =
          ExOwm.current_weather_batch([
            %{city: "A"},
            %{foo: "bar"},
            %{lat: 100, lon: 0},
            %{city: "B"}
          ])

        assert [
                 {:ok, %{"name" => "A"}},
                 {:error,
                  {:task_exit, {%ArgumentError{message: "Invalid location map" <> _}, _}}},
                 {:error, {:task_exit, {%ArgumentError{message: "latitude must be" <> _}, _}}},
                 {:ok, %{"name" => "B"}}
               ] = results
      end)

    assert log =~ "Invalid location map"
  end

  test "an exception raised while building a request fails alone" do
    capture_log(fn ->
      assert [
               {:error,
                {:task_exit, {:function_clause, [{ExOwm.RequestURL, :map_units, _, _} | _]}}}
             ] =
               ExOwm.current_weather_batch([Location.by_city("A")], units: :kelvin)
    end)
  end

  test "an exit in one task fails alone" do
    plug = fn conn ->
      if conn.query_params["q"] == "Exit", do: exit(:pool_timeout)
      Req.Test.json(conn, %{"name" => conn.query_params["q"]})
    end

    capture_log(fn ->
      assert [{:ok, %{"name" => "A"}}, {:error, {:task_exit, :pool_timeout}}] =
               ExOwm.current_weather_batch([Location.by_city("A"), Location.by_city("Exit")],
                 req_options: [plug: plug]
               )
    end)
  end

  test "a failed task keeps call arguments, and so the API key, out of the log and result" do
    plug = fn %Plug.Conn{method: "POST"} = conn -> conn end

    log =
      capture_log(fn ->
        assert [{:error, {:task_exit, {:function_clause, [{__MODULE__, _, 1, _} | _]}}} = result] =
                 ExOwm.current_weather_batch([Location.by_city("A")],
                   req_options: [plug: plug, retry: false]
                 )

        refute inspect(result, limit: :infinity, printable_limit: :infinity) =~ test_api_key()
      end)

    assert log =~ "FunctionClauseError"
    refute log =~ test_api_key()
  end

  test "killing the caller stops its batch: no further requests, nothing cached",
       %{bypass: bypass} = context do
    setup_cache(context)

    stub_owm(bypass, fn conn ->
      Process.sleep(200)
      {200, %{"name" => conn.query_params["q"]}}
    end)

    caller =
      spawn(fn ->
        ExOwm.current_weather_batch(Enum.map(1..6, &Location.by_city("C#{&1}")),
          max_concurrency: 2
        )
      end)

    assert_receive {:owm_request, "GET", _, _}, 2_000
    assert_receive {:owm_request, "GET", _, _}, 2_000

    caller_ref = Process.monitor(caller)
    Process.exit(caller, :kill)
    assert_receive {:DOWN, ^caller_ref, :process, ^caller, :killed}

    Process.sleep(400)

    assert owm_requests() == []
    assert ExOwm.Cache.count_all() == 0
    # The killed tasks closed their connections while the stub handlers were sleeping.
    Bypass.pass(bypass)
  end

  test "deprecated v1 functions keep returning a list" do
    # apply/3 avoids the compile-time deprecation warning
    # credo:disable-for-lines:4 Credo.Check.Refactor.Apply
    assert [{:ok, %{"name" => "A"}}] = apply(ExOwm, :get_current_weather, [%{city: "A"}])

    assert [{:ok, %{"name" => "A"}}, {:ok, %{"name" => "B"}}] =
             apply(ExOwm, :get_current_weather, [[%{city: "A"}, %{city: "B"}], []])
  end

  test ":max_concurrency limits requests in flight", %{bypass: bypass} do
    {:ok, gauge} = Agent.start_link(fn -> %{now: 0, max: 0} end)

    stub_owm(bypass, fn _conn ->
      Agent.update(gauge, fn %{now: now, max: max} -> %{now: now + 1, max: max(max, now + 1)} end)
      Process.sleep(30)
      Agent.update(gauge, fn state -> %{state | now: state.now - 1} end)
      {200, %{}}
    end)

    locations = Enum.map(1..8, &Location.by_city("C#{&1}"))

    assert Enum.all?(
             ExOwm.current_weather_batch(locations, max_concurrency: 2),
             &match?({:ok, _}, &1)
           )

    assert Agent.get(gauge, & &1.max) <= 2
  end
end
