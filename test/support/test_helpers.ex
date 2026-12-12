defmodule ExOwm.TestHelpers do
  @moduledoc """
  Shared test utilities and helpers.
  """

  @test_api_key "test_api_key_123"

  @doc "The API key configured by `setup_owm_stub/1`."
  def test_api_key, do: @test_api_key

  @doc """
  Opens a Bypass server and routes every ExOwm request to it through the `:req_options`
  application env (`base_url`), with instant retries.

  Restores the previous environment on exit. Tests using it must be `async: false`
  because the application env is global.
  """
  def setup_owm_stub(_context) do
    bypass = Bypass.open()

    previous =
      Map.new([:api_key, :req_options, :cache_enabled], &{&1, Application.fetch_env(:ex_owm, &1)})

    Application.put_env(:ex_owm, :api_key, @test_api_key)

    Application.put_env(:ex_owm, :req_options,
      base_url: bypass_url(bypass, ""),
      retry_delay: fn _attempt -> 0 end,
      retry_log_level: false
    )

    ExUnit.Callbacks.on_exit(fn ->
      Enum.each(previous, fn
        {key, {:ok, value}} -> Application.put_env(:ex_owm, key, value)
        {key, :error} -> Application.delete_env(:ex_owm, key)
      end)
    end)

    {:ok, bypass: bypass}
  end

  @doc """
  Restarts `:ex_owm` with the cache on, and with the original settings on exit.
  """
  def setup_cache(_context) do
    previous = Application.get_all_env(:ex_owm)
    restart_ex_owm(Keyword.put(previous, :cache_enabled, true))
    ExUnit.Callbacks.on_exit(fn -> restart_ex_owm(previous) end)
  end

  @doc """
  Restarts `:ex_owm` with exactly the given application env. Returns what it logged.
  """
  def restart_ex_owm(env) do
    ExUnit.CaptureLog.capture_log(fn ->
      :ok = Application.stop(:ex_owm)

      for {key, _value} <- Application.get_all_env(:ex_owm),
          do: Application.delete_env(:ex_owm, key)

      Application.put_all_env(ex_owm: env)
      :ok = Application.start(:ex_owm)
    end)
  end

  @doc """
  Makes the Bypass server answer every request with `fun.(conn)`, after sending
  `{:owm_request, method, path, query_params}` to the test process.

  `fun` returns `{status, body}` or `{status, headers, body}`; a map or list body is sent
  as JSON, a binary as is.
  """
  def stub_owm(bypass, fun) do
    test_pid = self()

    Bypass.stub(bypass, :any, :any, fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {:owm_request, conn.method, conn.request_path, conn.query_params})

      case fun.(conn) do
        {status, body} ->
          send_owm_response(conn, status, body)

        {status, headers, body} ->
          conn
          |> Plug.Conn.merge_resp_headers(headers)
          |> send_owm_response(status, body)
      end
    end)
  end

  defp send_owm_response(conn, status, body) when is_binary(body) do
    conn
    |> Plug.Conn.put_resp_content_type("text/plain")
    |> Plug.Conn.resp(status, body)
  end

  defp send_owm_response(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, Jason.encode!(body))
  end

  @doc "Returns the `{:owm_request, ...}` messages received so far, oldest first."
  def owm_requests(acc \\ []) do
    receive do
      {:owm_request, method, path, params} -> owm_requests([{method, path, params} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  @doc """
  Builds a full URL for a Bypass server.
  """
  def bypass_url(bypass, path \\ "/") do
    "http://localhost:#{bypass.port}#{path}"
  end
end
