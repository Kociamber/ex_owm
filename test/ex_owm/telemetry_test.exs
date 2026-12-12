defmodule ExOwm.TelemetryTest do
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers

  alias ExOwm.Location

  setup [:setup_owm_stub, :setup_cache]

  setup %{bypass: bypass} do
    stub_owm(bypass, fn conn ->
      case conn.query_params["q"] do
        "Missing" -> {404, %{"cod" => "404"}}
        name -> {200, %{"name" => name}}
      end
    end)

    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :telemetry.attach_many(
      handler_id,
      [[:ex_owm, :request, :start], [:ex_owm, :request, :stop], [:ex_owm, :request, :exception]],
      &__MODULE__.handle_event/4,
      test_pid
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
    :ok
  end

  @warsaw Location.by_city("Warsaw")

  def handle_event(event, measurements, metadata, test_pid) do
    send(test_pid, {:event, event, measurements, metadata})
  end

  defp events(acc \\ []) do
    receive do
      {:event, [:ex_owm, :request, kind], measurements, metadata} ->
        events([{kind, measurements, metadata} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "a cache miss emits start and stop with cache: :miss" do
    assert {:ok, _} = result = ExOwm.current_weather(@warsaw)

    assert [{:start, start_m, start_md}, {:stop, stop_m, stop_md}] = events()
    assert %{system_time: _, monotonic_time: _} = start_m
    assert %{duration: duration, monotonic_time: _} = stop_m
    assert is_integer(duration) and duration > 0
    assert %{endpoint: :current_weather, location: @warsaw, cache: :miss} = start_md
    assert %{endpoint: :current_weather, cache: :miss, result: ^result} = stop_md
  end

  test "a cache hit emits a paired start and stop with cache: :hit" do
    ExOwm.current_weather(@warsaw)
    _ = events()

    ExOwm.current_weather(@warsaw)

    assert [
             {:start, _, %{cache: :hit}},
             {:stop, %{duration: _}, %{cache: :hit, result: {:ok, _}}}
           ] =
             events()

    assert length(owm_requests()) == 1
  end

  test "with the cache disabled start and stop both say cache: :disabled" do
    Application.put_env(:ex_owm, :cache_enabled, false)

    ExOwm.current_weather(@warsaw)

    assert [{:start, _, %{cache: :disabled}}, {:stop, _, %{cache: :disabled}}] = events()
  end

  test "an API error is a normal stop carrying the error result" do
    ExOwm.current_weather(Location.by_city("Missing"))

    assert [{:start, _, _}, {:stop, _, %{cache: :miss, result: {:error, :not_found, _}}}] =
             events()
  end

  test "an exception during the request emits :exception and re-raises" do
    assert_raise ArgumentError, fn ->
      ExOwm.current_weather(@warsaw, req_options: [not_a_req_option: true])
    end

    assert [
             {:start, _, %{cache: :miss}},
             {:exception, %{duration: _}, %{kind: :error, reason: %ArgumentError{}}}
           ] =
             events()
  end

  test "an invalid option raises before any event is emitted" do
    assert_raise FunctionClauseError, fn -> ExOwm.current_weather(@warsaw, units: :kelvin) end

    assert events() == []
    assert owm_requests() == []
  end

  test "telemetry metadata never contains the API key" do
    ExOwm.current_weather(@warsaw)
    ExOwm.current_weather(Location.by_city("Missing"))

    refute inspect(events(), limit: :infinity, printable_limit: :infinity) =~ test_api_key()
  end
end
