defmodule ExOwm.HttpTest do
  # Global application env and cache: not async.
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers

  alias ExOwm.{Client, Endpoint, Error, Fixtures, Location, RequestURL}

  setup :setup_owm_stub

  # Full control over response headers, and no :retry_delay, which wins over retry-after since Req 0.7.
  defp put_plug(plug), do: Application.put_env(:ex_owm, :req_options, plug: plug)

  defp send_retry_after(conn, status, values) do
    conn
    |> Plug.Conn.prepend_resp_headers(Enum.map(values, &{"retry-after", &1}))
    |> Plug.Conn.send_resp(status, "{}")
  end

  defp stub_retry_after(bypass, value) do
    stub_owm(bypass, fn _conn -> {503, [{"retry-after", value}], %{"cod" => 503}} end)

    # A configured :retry_delay takes precedence over the header since Req 0.7
    config = Application.fetch_env!(:ex_owm, :req_options)
    Application.put_env(:ex_owm, :req_options, Keyword.delete(config, :retry_delay))
  end

  # A call still waiting for a retry after `timeout` returns {:error, {:task_exit, :timeout}}.
  defp fetch_within(timeout) do
    [result] = ExOwm.current_weather_batch([Location.by_city("Warsaw")], timeout: timeout)
    result
  end

  @coords Location.by_coords(52.374031, 4.88969)
  @coords_with_dt Location.with_timestamp(@coords, 1_700_000_000)

  # {description, call, expected path, expected query params (without appid)}
  @endpoint_cases [
    {"current_weather", &ExOwm.current_weather/2,
     [Location.by_city("Warsaw", country: "pl"), [units: :metric, lang: :pl]],
     "/data/2.5/weather", %{"q" => "Warsaw,pl", "units" => "metric", "lang" => "pl"}},
    {"forecast_5day", &ExOwm.forecast_5day/2, [Location.by_id(756_135), [cnt: 8]],
     "/data/2.5/forecast", %{"id" => "756135", "cnt" => "8"}},
    {"forecast_hourly", &ExOwm.forecast_hourly/2, [@coords, [cnt: 24]],
     "/data/2.5/forecast/hourly", %{"lat" => "52.374031", "lon" => "4.88969", "cnt" => "24"}},
    {"forecast_16day", &ExOwm.forecast_16day/2,
     [Location.by_zip("94040", country: "us"), [cnt: 16]], "/data/2.5/forecast/daily",
     %{"zip" => "94040,us", "cnt" => "16"}},
    {"forecast_30day", &ExOwm.forecast_30day/2, [@coords, [cnt: 30, units: :imperial]],
     "/data/2.5/forecast/climate",
     %{"lat" => "52.374031", "lon" => "4.88969", "cnt" => "30", "units" => "imperial"}},
    {"one_call_v3", &ExOwm.one_call_v3/2,
     [@coords, [exclude: [:minutely, :alerts], units: :metric, lang: :de]], "/data/3.0/onecall",
     %{
       "lat" => "52.374031",
       "lon" => "4.88969",
       "exclude" => "minutely,alerts",
       "units" => "metric",
       "lang" => "de"
     }},
    {"historical_v3", &ExOwm.historical_v3/2, [@coords_with_dt, [units: :metric]],
     "/data/3.0/onecall/timemachine",
     %{"lat" => "52.374031", "lon" => "4.88969", "dt" => "1700000000", "units" => "metric"}},
    {"day_summary (Date)", &ExOwm.day_summary/2, [@coords, [date: ~D[2024-01-31], tz: "+03:00"]],
     "/data/3.0/onecall/day_summary",
     %{"lat" => "52.374031", "lon" => "4.88969", "date" => "2024-01-31", "tz" => "+03:00"}},
    {"day_summary (string)", &ExOwm.day_summary/2, [@coords, [date: "2024-01-31"]],
     "/data/3.0/onecall/day_summary",
     %{"lat" => "52.374031", "lon" => "4.88969", "date" => "2024-01-31"}},
    {"weather_overview", &ExOwm.weather_overview/2,
     [@coords, [date: ~D[2024-05-13], units: :metric]], "/data/3.0/onecall/overview",
     %{"lat" => "52.374031", "lon" => "4.88969", "date" => "2024-05-13", "units" => "metric"}},
    {"weather_history", &ExOwm.weather_history/2,
     [@coords, [start: 1_700_000_000, cnt: 24, type: :like]], "/data/2.5/history/city",
     %{
       "lat" => "52.374031",
       "lon" => "4.88969",
       "type" => "hour",
       "start" => "1700000000",
       "cnt" => "24"
     }},
    {"air_pollution_history", &ExOwm.air_pollution_history/2, [@coords, [start: 1, end: 2]],
     "/data/2.5/air_pollution/history",
     %{"lat" => "52.374031", "lon" => "4.88969", "start" => "1", "end" => "2"}},
    {"geocode_zip", &ExOwm.geocode_zip/2, ["E14", [country: "GB"]], "/geo/1.0/zip",
     %{"zip" => "E14,GB"}},
    {"geocode", &ExOwm.geocode/2, ["London,GB", [limit: 2]], "/geo/1.0/direct",
     %{"q" => "London,GB", "limit" => "2"}},
    {"reverse_geocode", &ExOwm.reverse_geocode/3, [52.374031, 4.88969, [limit: 1]],
     "/geo/1.0/reverse", %{"lat" => "52.374031", "lon" => "4.88969", "limit" => "1"}},
    {"air_pollution", &ExOwm.air_pollution/2, [@coords, []], "/data/2.5/air_pollution",
     %{"lat" => "52.374031", "lon" => "4.88969"}},
    {"air_pollution_forecast", &ExOwm.air_pollution_forecast/2, [@coords, []],
     "/data/2.5/air_pollution/forecast", %{"lat" => "52.374031", "lon" => "4.88969"}},
    {"one_call (deprecated)", &Client.fetch/3,
     [:one_call, @coords, [exclude: "minutely", units: :metric]], "/data/2.5/onecall",
     %{
       "lat" => "52.374031",
       "lon" => "4.88969",
       "exclude" => "minutely",
       "units" => "metric"
     }},
    {"historical (deprecated)", &Client.fetch/3, [:historical, @coords_with_dt, [units: :metric]],
     "/data/2.5/onecall/timemachine",
     %{"lat" => "52.374031", "lon" => "4.88969", "dt" => "1700000000", "units" => "metric"}}
  ]

  describe "requests sent for each endpoint" do
    for {name, fun, args, path, params} <- @endpoint_cases do
      @fun fun
      @args args
      @path path
      @params params

      test "#{name} sends GET #{path} with the expected query", %{bypass: bypass} do
        stub_owm(bypass, fn _conn -> {200, %{"ok" => true}} end)

        assert {:ok, %{"ok" => true}} = apply(@fun, @args)

        assert [{"GET", @path, query}] = owm_requests()
        assert Map.delete(query, "appid") == @params
        assert query["appid"] == test_api_key()
      end
    end

    test "units: :standard is accepted and sent", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, Fixtures.current_weather_response()} end)

      assert {:ok, %{"name" => "Warsaw"}} =
               ExOwm.current_weather(Location.by_city("Warsaw"), units: :standard)

      assert [{"GET", "/data/2.5/weather", %{"units" => "standard"}}] = owm_requests()
    end

    test "local options are not sent upstream", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, %{}} end)

      ExOwm.current_weather(Location.by_city("Warsaw"),
        ttl: 1_000,
        timeout: 5,
        max_concurrency: 1,
        req_options: [receive_timeout: 1_000]
      )

      assert [{"GET", _, query}] = owm_requests()
      assert Map.keys(query) |> Enum.sort() == ["appid", "q"]
    end
  end

  describe ":req_options" do
    @reserved [params: [q: "London"], url: "/data/2.5/forecast", method: :post]

    test "a call option cannot replace the method, URL or query", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, %{}} end)

      for {key, value} <- @reserved do
        assert_raise ArgumentError, ~r/must not set \[#{inspect(key)}\]/, fn ->
          ExOwm.current_weather(Location.by_city("Warsaw"), req_options: [{key, value}])
        end
      end

      assert owm_requests() == []
    end

    test "the application env cannot replace the method, URL or query", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, %{}} end)
      config = Application.fetch_env!(:ex_owm, :req_options)

      for {key, value} <- @reserved do
        Application.put_env(:ex_owm, :req_options, [{key, value} | config])

        assert_raise ArgumentError, ~r/must not set \[#{inspect(key)}\]/, fn ->
          ExOwm.current_weather(Location.by_city("Warsaw"))
        end
      end

      assert owm_requests() == []
    end
  end

  describe "endpoint table" do
    @geocoding [:geocode, :geocode_zip, :reverse_geocode]

    test "every endpoint builds a request and has its public functions" do
      Code.ensure_loaded!(ExOwm)

      for endpoint <- ExOwm.Client.endpoints() do
        assert %{path: "/" <> _} =
                 endpoint |> Endpoint.fetch!() |> RequestURL.build_request(@coords_with_dt, [])

        arity = if endpoint == :reverse_geocode, do: 3, else: 2
        assert function_exported?(ExOwm, endpoint, arity), "missing ExOwm.#{endpoint}/#{arity}"

        unless endpoint in @geocoding do
          assert function_exported?(ExOwm, :"#{endpoint}_batch", 2),
                 "missing ExOwm.#{endpoint}_batch/2"
        end
      end
    end
  end

  describe "hosts" do
    setup do
      test_pid = self()

      Application.put_env(:ex_owm, :req_options,
        plug: fn conn ->
          send(test_pid, {:host, conn.host, conn.request_path})
          Req.Test.json(conn, %{})
        end
      )

      :ok
    end

    test "each family uses its documented host" do
      ExOwm.current_weather(@coords)
      ExOwm.one_call_v3(@coords)
      ExOwm.forecast_hourly(@coords)
      ExOwm.forecast_30day(@coords)
      ExOwm.weather_history(@coords, start: 1)
      ExOwm.geocode_zip("E14", country: "GB")

      assert_received {:host, "api.openweathermap.org", "/data/2.5/weather"}
      assert_received {:host, "api.openweathermap.org", "/data/3.0/onecall"}
      assert_received {:host, "pro.openweathermap.org", "/data/2.5/forecast/hourly"}
      assert_received {:host, "pro.openweathermap.org", "/data/2.5/forecast/climate"}
      assert_received {:host, "history.openweathermap.org", "/data/2.5/history/city"}
      assert_received {:host, "api.openweathermap.org", "/geo/1.0/zip"}
    end
  end

  describe "stubbing ExOwm from a host application (README example)" do
    test "a Req.Test stub serves single and batch calls" do
      Application.put_env(:ex_owm, :req_options, plug: {Req.Test, __MODULE__.Stub}, retry: false)

      Req.Test.stub(__MODULE__.Stub, fn conn ->
        Req.Test.json(conn, %{"name" => conn.query_params["q"]})
      end)

      assert {:ok, %{"name" => "Warsaw"}} = ExOwm.current_weather(Location.by_city("Warsaw"))

      # Batch tasks run in other processes; Req.Test finds the stub through $callers.
      assert [{:ok, %{"name" => "A"}}, {:ok, %{"name" => "B"}}] =
               ExOwm.current_weather_batch([Location.by_city("A"), Location.by_city("B")])
    end
  end

  describe "response bodies" do
    test "geocode/2 returns the JSON array", %{bypass: bypass} do
      stub_owm(bypass, fn _conn ->
        {200, [%{"name" => "London", "lat" => 51.5, "lon" => -0.12}]}
      end)

      assert {:ok, [%{"name" => "London"}]} = ExOwm.geocode("London", limit: 1)
    end

    test "reverse_geocode/3 returns the JSON array", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, [%{"name" => "Amsterdam"}]} end)

      assert {:ok, [%{"name" => "Amsterdam"}]} = ExOwm.reverse_geocode(52.37, 4.89, limit: 1)

      assert [{"GET", "/geo/1.0/reverse", %{"lat" => "52.37", "lon" => "4.89", "limit" => "1"}}] =
               owm_requests()
    end

    test "geocode_zip/2 returns the single JSON object", %{bypass: bypass} do
      body = %{
        "zip" => "90210",
        "name" => "Beverly Hills",
        "lat" => 34.0901,
        "lon" => -118.4065,
        "country" => "US"
      }

      stub_owm(bypass, fn _conn -> {200, body} end)

      assert {:ok, ^body} = ExOwm.geocode_zip("90210", country: "US")
    end

    test "geocode_zip/2 requires a country" do
      assert_raise KeyError, fn -> ExOwm.geocode_zip("90210", []) end
    end

    test "a 200 response that is not JSON is an error", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {200, "<html>"} end)

      assert {:error, {:json_decode_error, %Jason.DecodeError{}}} =
               ExOwm.current_weather(Location.by_city("Warsaw"))
    end

    test "a 200 response with JSON other than an object or array is an error" do
      for {content_type, json, value} <- [
            {"application/json", "null", nil},
            {"application/json", "5", 5},
            {"application/json", "true", true},
            {"application/json", ~s("5"), 5},
            {"text/plain", "null", nil},
            {"text/plain", "5", 5},
            {"text/plain", ~s("text"), "text"}
          ] do
        put_plug(fn conn ->
          conn |> Plug.Conn.put_resp_content_type(content_type) |> Plug.Conn.send_resp(200, json)
        end)

        result = ExOwm.current_weather(Location.by_city("Warsaw"))
        assert result == {:error, {:json_decode_error, {:unexpected_body, value}}}
      end
    end
  end

  describe "HTTP errors" do
    test "400, 401 and 404 map to tagged errors with the decoded body", %{bypass: bypass} do
      stub_owm(bypass, fn conn ->
        case conn.query_params["q"] do
          "bad" -> {400, Fixtures.error_bad_request()}
          "key" -> {401, Fixtures.error_invalid_api_key()}
          "missing" -> {404, Fixtures.error_not_found()}
        end
      end)

      assert {:error, :bad_request, %{"message" => "wrong latitude"}} =
               ExOwm.current_weather(Location.by_city("bad"))

      assert {:error, :api_key_invalid, %{"cod" => 401}} =
               ExOwm.current_weather(Location.by_city("key"))

      assert {:error, :not_found, %{"message" => "city not found"}} =
               ExOwm.current_weather(Location.by_city("missing"))

      assert length(owm_requests()) == 3
    end

    test "403 is returned with its status and is not retried", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {403, %{"cod" => 403}} end)

      assert {:error, :unknown_api_response, %{status: 403, response: %Req.Response{}}} =
               ExOwm.current_weather(Location.by_city("Warsaw"))

      assert length(owm_requests()) == 1
    end

    test "429 is returned immediately and not retried", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {429, %{"cod" => 429, "message" => "limit"}} end)

      assert {:error, :unknown_api_response, %{status: 429, response: %Req.Response{headers: _}}} =
               ExOwm.current_weather(Location.by_city("Warsaw"))

      assert length(owm_requests()) == 1
    end

    test "5xx is retried, then returned with its status", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {503, %{"cod" => 503}} end)

      assert {:error, :unknown_api_response, %{status: 503}} =
               ExOwm.current_weather(Location.by_city("Warsaw"))

      # Req default: 1 request + 3 retries
      assert length(owm_requests()) == 4
    end

    test "a 503 with retry-after is retried after the delay it asks for", %{bypass: bypass} do
      stub_retry_after(bypass, "0")

      {elapsed_us, result} =
        :timer.tc(fn -> ExOwm.current_weather(Location.by_city("Warsaw")) end)

      assert {:error, :unknown_api_response, %{status: 503}} = result
      assert length(owm_requests()) == 4
      # Req's default backoff would take more than 6 seconds
      assert elapsed_us < 1_000_000
    end

    test "a 503 with a retry-after above 60 seconds is returned at once", %{bypass: bypass} do
      for seconds <- [61, 3600] do
        stub_retry_after(bypass, "#{seconds}")

        assert {:error, %Error{status: 503, retry_after: ^seconds}} =
                 Error.normalize(fetch_within(2_000))

        assert length(owm_requests()) == 1
      end
    end

    test "a 503 with a retry-after date far in the future is returned at once", %{bypass: bypass} do
      stub_retry_after(bypass, "Thu, 31 Dec 2099 23:59:59 GMT")

      assert {:error, %Error{status: 503, retry_after: retry_after}} =
               Error.normalize(fetch_within(2_000))

      assert_in_delta retry_after, DateTime.diff(~U[2099-12-31 23:59:59Z], DateTime.utc_now()), 5
      assert length(owm_requests()) == 1
    end

    test "a 503 with a retry-after of 60 seconds waits for the retry", %{bypass: bypass} do
      stub_retry_after(bypass, "60")

      assert fetch_within(300) == {:error, {:task_exit, :timeout}}
      assert length(owm_requests()) == 1
    end

    test "a 503 with a malformed retry-after is retried", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {503, [{"retry-after", "soon"}], %{"cod" => 503}} end)

      assert {:error, :unknown_api_response, %{status: 503}} = fetch_within(2_000)
      assert length(owm_requests()) == 4
    end

    test "an application's own :retry ignores the 60 second limit", %{bypass: bypass} do
      stub_retry_after(bypass, "3600")

      assert {:error, :unknown_api_response, %{status: 503}} =
               ExOwm.current_weather(Location.by_city("Warsaw"),
                 req_options: [retry: fn _request, _response -> {:delay, 0} end]
               )

      assert length(owm_requests()) == 4
    end

    test "a malformed retry-after is ignored instead of raising" do
      for values <- [["soon"], ["1.5"], [""], ["Mon, 21 Oct 2015 07:28:00 GMT"], ["soon", "0"]],
          # ExOwm does not retry 429, but an application can replace its :retry
          {status, retry} <- [{503, []}, {503, [retry: :transient]}, {429, [retry: :transient]}] do
        put_plug(&send_retry_after(&1, status, values))

        # Req reads the header even when no retries are left
        assert {:error, :unknown_api_response, %{status: ^status}} =
                 ExOwm.current_weather(Location.by_city("Warsaw"),
                   req_options: [max_retries: 0] ++ retry
                 )
      end
    end

    test "a repeated retry-after uses the first value, on every attempt" do
      test_pid = self()

      put_plug(fn conn ->
        send(test_pid, :attempt)
        send_retry_after(conn, 503, ["0", "60"])
      end)

      assert {:error, :unknown_api_response, %{status: 503}} =
               ExOwm.current_weather(Location.by_city("Warsaw"),
                 req_options: [retry_log_level: false]
               )

      for _ <- 1..4, do: assert_received(:attempt)
      refute_received :attempt
    end

    test "Req retries can be disabled through :req_options", %{bypass: bypass} do
      stub_owm(bypass, fn _conn -> {503, %{"cod" => 503}} end)

      assert {:error, :unknown_api_response, %{status: 503}} =
               ExOwm.current_weather(Location.by_city("Warsaw"), req_options: [retry: false])

      assert length(owm_requests()) == 1
    end

    test "a receive timeout is a transport error", %{bypass: bypass} do
      stub_owm(bypass, fn _conn ->
        Process.sleep(300)
        {200, %{}}
      end)

      assert {:error, %Req.TransportError{reason: :timeout}} =
               ExOwm.current_weather(Location.by_city("Warsaw"),
                 req_options: [receive_timeout: 50, retry: false]
               )

      Bypass.pass(bypass)
    end

    test "connection refused is a transport error", %{bypass: bypass} do
      Bypass.down(bypass)

      assert {:error, %Req.TransportError{reason: :econnrefused}} =
               ExOwm.current_weather(Location.by_city("Warsaw"))
    end

    test "the API key never appears in results", %{bypass: bypass} do
      stub_owm(bypass, fn conn ->
        case conn.query_params["q"] do
          "a" -> {429, %{"cod" => 429}}
          "b" -> {401, %{"cod" => 401}}
          "c" -> {200, %{"name" => "c"}}
        end
      end)

      results = Enum.map(~w(a b c), &ExOwm.current_weather(Location.by_city(&1)))

      refute inspect(results, limit: :infinity, printable_limit: :infinity) =~ test_api_key()
    end
  end
end
