defmodule ExOwm.ErrorTest do
  # Global application env and cache: not async.
  use ExUnit.Case, async: false

  import ExOwm.TestHelpers
  import ExUnit.CaptureLog

  alias ExOwm.{Error, Fixtures, Location}

  setup :setup_owm_stub

  doctest ExOwm.Error

  @not_json "<html>Bad gateway</html>"

  defp http_error(status, body \\ "", headers \\ %{}) do
    response = %Req.Response{status: status, headers: headers, body: body}
    {:error, :unknown_api_response, %{status: status, response: response}}
  end

  defp normalize_error(result) do
    assert {:error, %Error{} = error} = Error.normalize(result)
    assert is_binary(error.message) and error.message != ""
    assert Exception.message(error) == error.message
    assert Error.normalize({:error, error}) == {:error, error}
    error
  end

  defp retry_after(values, status \\ 429) do
    normalize_error(http_error(status, "", %{"retry-after" => values})).retry_after
  end

  defp http_date(offset_seconds) do
    DateTime.utc_now()
    |> DateTime.add(offset_seconds)
    |> Calendar.strftime("%a, %d %b %Y %H:%M:%S GMT")
  end

  describe "normalize/1" do
    test "returns successful results unchanged" do
      for data <- [%{"name" => "Warsaw"}, [%{"name" => "London"}], []] do
        assert Error.normalize({:ok, data}) == {:ok, data}
      end
    end

    test "returns a normalized error unchanged, whatever its fields" do
      result = {:error, %Error{reason: :rate_limited, retry_after: 5}}

      assert Error.normalize(result) === result
    end

    test "maps tagged HTTP errors" do
      for {tag, reason, status} <- [
            {:bad_request, :bad_request, 400},
            {:api_key_invalid, :unauthorized, 401},
            {:not_found, :not_found, 404}
          ] do
        body = %{"cod" => status, "message" => "upstream text"}

        assert %Error{
                 reason: ^reason,
                 status: ^status,
                 body: ^body,
                 message: "upstream text",
                 retry_after: nil,
                 cause: nil
               } = normalize_error({:error, tag, body})
      end
    end

    test "maps every other HTTP status" do
      for {status, reason} <- [
            {204, :http_error},
            {301, :http_error},
            {403, :http_error},
            {408, :http_error},
            {429, :rate_limited},
            {499, :http_error},
            {500, :server_error},
            {503, :server_error},
            {599, :server_error},
            {600, :http_error}
          ] do
        message = "OpenWeatherMap returned HTTP #{status}"

        assert %Error{reason: ^reason, status: ^status, body: nil, message: ^message} =
                 normalize_error(http_error(status))
      end
    end

    test "accepts an unknown status without the response struct" do
      assert %Error{reason: :rate_limited, status: 429, body: nil, retry_after: nil} =
               normalize_error({:error, :unknown_api_response, %{status: 429}})
    end

    test "maps exceptions without a usable response to :transport_error" do
      for {exception, cause, message} <- [
            {%Req.TransportError{reason: :timeout}, :timeout, "request failed: timeout"},
            {%Req.TransportError{reason: :econnrefused}, :econnrefused,
             "request failed: econnrefused"},
            {%Req.TransportError{reason: {:tls_alert, {:unknown_ca, ~c"text"}}}, :tls_alert,
             "request failed: tls_alert"},
            {%Req.TransportError{reason: {}}, nil, "request failed: Req.TransportError"},
            {%Req.HTTPError{protocol: :http2, reason: :unprocessed}, :unprocessed,
             "request failed: unprocessed"},
            {%Req.TooManyRedirectsError{max_redirects: 10}, nil,
             "request failed: Req.TooManyRedirectsError"},
            {%RuntimeError{message: "boom"}, nil, "request failed: RuntimeError"}
          ] do
        assert %Error{
                 reason: :transport_error,
                 cause: ^cause,
                 message: ^message,
                 status: nil,
                 body: nil
               } = normalize_error({:error, exception})
      end
    end

    test "maps undecodable bodies to :invalid_response" do
      {:error, decode_error} = Jason.decode(@not_json)
      body = %{"error" => @not_json}

      assert %Error{reason: :invalid_response, status: 200, body: ^body} =
               normalize_error({:error, {:json_decode_error, decode_error}})

      assert %Error{reason: :invalid_response, status: nil, body: ^body} =
               normalize_error({:error, decode_error})

      for {value, expected_body} <- [{nil, nil}, {5, %{"error" => 5}}, {"a", %{"error" => "a"}}] do
        assert %Error{reason: :invalid_response, status: 200, body: ^expected_body} =
                 normalize_error({:error, {:json_decode_error, {:unexpected_body, value}}})
      end

      for exception <- [
            %Req.DecompressError{format: :gzip, data: <<0>>},
            %Req.ArchiveError{format: :zip, data: <<0>>},
            %Req.ChecksumMismatchError{expected: "a", actual: "b"}
          ] do
        assert %Error{reason: :invalid_response, status: nil, body: nil} =
                 normalize_error({:error, exception})
      end
    end

    test "maps batch task exits" do
      assert %Error{cause: :timeout, reason: :task_exit, message: "batch task timed out"} =
               normalize_error({:error, {:task_exit, :timeout}})

      for reason <- [{%ArgumentError{}, []}, {{:nocatch, :x}, []}, :killed, "text"] do
        assert %Error{cause: nil, reason: :task_exit, message: "batch task crashed"} =
                 normalize_error({:error, {:task_exit, reason}})
      end
    end

    test "does not crash on unknown errors" do
      for term <- [nil, :other, "text", 1, {}, {:a, :b, :c}, [1 | 2], %{}, %{reason: 1}, self()] do
        assert %Error{reason: :transport_error, message: "request failed"} =
                 normalize_error({:error, term})

        assert %Error{reason: :transport_error} = normalize_error({:error, :other, term})
        assert %Error{} = normalize_error({:error, :unknown_api_response, term})
        assert %Error{status: 404} = normalize_error({:error, :not_found, term})
        assert %Error{status: 502} = normalize_error(http_error(502, term))
        assert %Error{} = normalize_error({:error, {:json_decode_error, term}})
      end
    end

    test "rejects a batch list instead of guessing" do
      assert_raise FunctionClauseError, fn ->
        Function.capture(Error, :normalize, 1).([{:ok, %{}}, {:error, :not_found, %{}}])
      end
    end
  end

  describe "message and body" do
    test "use the same rules for every HTTP status" do
      for {body, expected_body, expected_message} <- [
            {%{"message" => "text"}, %{"message" => "text"}, "text"},
            {~s({"message":"text"}), %{"message" => "text"}, "text"},
            {%{"message" => " "}, %{"message" => " "}, nil},
            {%{"message" => ["text"]}, %{"message" => ["text"]}, nil},
            {%{"cod" => 1}, %{"cod" => 1}, nil},
            {@not_json, %{"error" => @not_json}, nil},
            {%{"error" => @not_json}, %{"error" => @not_json}, nil},
            {["text"], %{"error" => ["text"]}, nil},
            {"[1]", %{"error" => [1]}, nil},
            {<<255>>, %{"error" => <<255>>}, nil},
            {%{"error" => ""}, nil, nil},
            {"", nil, nil},
            {nil, nil, nil}
          ],
          {result, status} <- [
            {{:error, :not_found, body}, 404},
            {http_error(500, body), 500}
          ] do
        error = normalize_error(result)

        assert error.body == expected_body
        assert error.message == (expected_message || "OpenWeatherMap returned HTTP #{status}")
      end
    end

    test "message never contains the API key" do
      key = test_api_key()
      target = "/data/2.5/weather?q=a b&appid=#{key}"
      crash = {{:badmatch, key}, [{ExOwm.Api, :request, [%{params: [appid: key]}], []}]}

      for result <- [
            {:error, :bad_request, %{"message" => "Cannot GET #{target}"}},
            http_error(500, %{"message" => "Cannot GET #{target}"}),
            http_error(500, "Cannot GET #{target}"),
            {:error, %Req.HTTPError{protocol: :http1, reason: {:invalid_request_target, target}}},
            {:error, %Req.TransportError{reason: {:other, target}}},
            {:error, %RuntimeError{message: target}},
            {:error, {:json_decode_error, %Jason.DecodeError{data: target, position: 0}}},
            {:error, {:task_exit, crash}},
            {:error, {:task_exit, {%RuntimeError{message: target}, []}}},
            {:error, {:other, target}}
          ] do
        refute normalize_error(result).message =~ key
      end
    end

    test "upstream messages are kept as they are when no API key is configured" do
      Application.delete_env(:ex_owm, :api_key)

      assert normalize_error({:error, :not_found, %{"message" => "text"}}).message == "text"
    end
  end

  describe "retry_after" do
    test "is the delay in seconds" do
      for {values, expected} <- [
            {["120"], 120},
            {[" 7 "], 7},
            {["0"], 0},
            {["5", "9"], 5},
            {["-5"], nil},
            {["1.5"], nil},
            {["5, 9"], nil},
            {["soon"], nil},
            {[""], nil},
            {[], nil}
          ] do
        assert retry_after(values) == expected, "unexpected delay for #{inspect(values)}"
      end
    end

    test "is computed from an HTTP date" do
      assert retry_after([http_date(3600)]) in 3590..3600
      assert retry_after([http_date(-3600)]) == 0
      assert retry_after(["Wed, 21 Oct 2015 07:28:00 GMT"]) == 0

      for invalid <- [
            "Wed, 41 Oct 2099 07:28:00 GMT",
            "Wed, 21 Foo 2099 07:28:00 GMT",
            "Wed, 21 Oct 2099 99:28:00 GMT",
            "Wed, 21 Oct 2099 07:28:00 CET",
            "Mon, 21 Oct 2015 07:28:00 GMT",
            "2099-10-21T07:28:00Z"
          ] do
        assert retry_after([invalid]) == nil
      end
    end

    test "is read for 429 and 503 only, and nil without the header" do
      assert retry_after(["5"], 503) == 5
      assert retry_after(["5"], 500) == nil
      assert normalize_error(http_error(429)).retry_after == nil
    end
  end

  test "the normalized error can be raised" do
    {:error, error} = Error.normalize({:error, :not_found, Fixtures.error_not_found()})

    assert_raise Error, "city not found", fn -> raise error end
    assert_raise Error, "OpenWeatherMap request failed", fn -> raise Error end
  end

  describe "results returned by ExOwm" do
    test "HTTP failures", %{bypass: bypass} do
      stub_owm(bypass, fn conn ->
        case conn.query_params["q"] do
          "ok" -> {200, %{"name" => "Warsaw"}}
          "400" -> {400, Fixtures.error_bad_request()}
          "401" -> {401, Fixtures.error_invalid_api_key()}
          "404" -> {404, Fixtures.error_not_found()}
          "404 text" -> {404, @not_json}
          "403" -> {403, %{"cod" => 403}}
          "429" -> {429, [{"retry-after", "60"}], %{"cod" => 429, "message" => "limit"}}
          "502" -> {502, @not_json}
          "200 text" -> {200, @not_json}
          "redirect" -> {302, [{"location", "/loop?q=redirect"}], ""}
        end
      end)

      assert {:ok, %{"name" => "Warsaw"}} =
               "ok" |> Location.by_city() |> ExOwm.current_weather() |> Error.normalize()

      not_json = %{"error" => @not_json}

      for {city, expected} <- [
            {"400", %{reason: :bad_request, status: 400, message: "wrong latitude"}},
            {"401",
             %{reason: :unauthorized, status: 401, body: Fixtures.error_invalid_api_key()}},
            {"404", %{reason: :not_found, status: 404, message: "city not found"}},
            {"404 text", %{reason: :not_found, status: 404, body: not_json}},
            {"403", %{reason: :http_error, status: 403, body: %{"cod" => 403}}},
            {"429", %{reason: :rate_limited, status: 429, message: "limit", retry_after: 60}},
            {"502", %{reason: :server_error, status: 502, body: not_json}},
            {"200 text", %{reason: :invalid_response, status: 200, body: not_json}},
            {"redirect", %{reason: :transport_error, status: nil, body: nil}}
          ] do
        error =
          city
          |> Location.by_city()
          |> ExOwm.current_weather(req_options: [redirect_log_level: false])
          |> normalize_error()

        assert Map.take(error, Map.keys(expected)) == expected
        refute inspect(error, limit: :infinity, printable_limit: :infinity) =~ test_api_key()
      end
    end

    test "bodies that Req itself cannot decode", %{bypass: bypass} do
      for {header, value, expected_body} <- [
            {"content-type", "application/json", %{"error" => @not_json}},
            {"content-encoding", "gzip", nil}
          ] do
        Bypass.stub(bypass, :any, :any, fn conn ->
          conn |> Plug.Conn.put_resp_header(header, value) |> Plug.Conn.resp(200, @not_json)
        end)

        assert %Error{reason: :invalid_response, status: nil, body: ^expected_body} =
                 "Warsaw"
                 |> Location.by_city()
                 |> ExOwm.current_weather(req_options: [compressed: true])
                 |> normalize_error()
      end
    end

    test "connection failures", %{bypass: bypass} do
      Bypass.down(bypass)

      assert %Error{reason: :transport_error, cause: :econnrefused} =
               "Warsaw" |> Location.by_city() |> ExOwm.current_weather() |> normalize_error()
    end

    test "batch timeouts, crashes and successes", %{bypass: bypass} do
      stub_owm(bypass, fn conn ->
        if conn.query_params["q"] == "Slow", do: Process.sleep(500)
        {200, %{"name" => conn.query_params["q"]}}
      end)

      capture_log(fn ->
        assert [
                 {:ok, %{"name" => "A"}},
                 {:error, %Error{reason: :task_exit, cause: :timeout}},
                 {:error, %Error{reason: :task_exit, cause: nil}}
               ] =
                 [Location.by_city("A"), Location.by_city("Slow"), %{invalid: true}]
                 |> ExOwm.current_weather_batch(timeout: 200)
                 |> Enum.map(&Error.normalize/1)
      end)

      Bypass.pass(bypass)
    end
  end
end
