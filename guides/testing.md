# Testing your application

Your tests can run without network access or an API key. ExOwm sends requests with
[Req](https://hexdocs.pm/req), so [`Req.Test`](https://hexdocs.pm/req/Req.Test.html) can
answer them.

## Setup

`Req.Test` needs Plug. Phoenix applications already have it, others add it for tests:

```elixir
{:plug, "~> 1.0", only: :test}
```

```elixir
# config/test.exs
config :ex_owm,
  api_key: "test",
  req_options: [plug: {Req.Test, MyApp.OwmStub}, retry: false]
```

If you enabled the [built-in cache](caching.md), turn it off here with `cache_enabled: false`,
so that one test does not receive a response cached by another.
Without `retry: false`, tests of server errors wait several seconds for the retries.

## Stubbing responses

```elixir
test "shows the temperature" do
  Req.Test.stub(MyApp.OwmStub, fn conn ->
    Req.Test.json(conn, %{"name" => "Warsaw", "main" => %{"temp" => 21.5}})
  end)

  location = ExOwm.Location.by_coords(52.2297, 21.0122)
  assert {:ok, %{"main" => %{"temp" => 21.5}}} = ExOwm.current_weather(location)
end
```

Use `conn.request_path` to answer differently for each endpoint, for example
`"/data/2.5/weather"` or `"/geo/1.0/direct"`.

## Stubbing errors

```elixir
# {:error, :api_key_invalid, %{"message" => "Invalid API key"}}
Req.Test.stub(MyApp.OwmStub, fn conn ->
  conn
  |> Plug.Conn.put_status(401)
  |> Req.Test.json(%{"message" => "Invalid API key"})
end)

# {:error, %Req.TransportError{reason: :timeout}}
Req.Test.stub(MyApp.OwmStub, &Req.Test.transport_error(&1, :timeout))
```

A stub belongs to the test process and the tasks it starts. If another process, such as a
GenServer, calls ExOwm, allow it with `Req.Test.allow/3`.

## Using a local HTTP server

To use a server such as Bypass, change the base URL. Request paths stay the same:

```elixir
Application.put_env(:ex_owm, :req_options, base_url: "http://localhost:#{bypass.port}")
```
