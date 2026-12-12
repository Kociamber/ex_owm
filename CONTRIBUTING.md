# Contributing

Bug reports and pull requests are welcome.

## Tests

```bash
mix deps.get
mix test
```

The tests use a local HTTP stub and need neither an API key nor network access.

Tests tagged `:api_based_test` call the real API. Some of them need a paid plan. To run the
ones that work on the free plan:

```bash
OWM_API_KEY=your_key mix test --include api_based_test \
  test/e2e/get_current_weather_test.exs test/e2e/get_five_day_forecast_test.exs
```

## Before opening a pull request

```bash
mix format
mix compile --warnings-as-errors
mix credo --strict
mix dialyzer
mix test
```

## Adding an endpoint

1. Add an entry to `lib/ex_owm/endpoint.ex`.
2. Add a documented function to `lib/ex_owm.ex`.
3. Add cases to `test/ex_owm/http_test.exs` and `test/ex_owm/endpoint_test.exs`.
4. Add it to the table in `README.md` and to `CHANGELOG.md`.

Use the OpenWeatherMap documentation as the source for paths and parameters, and link to it
in the pull request.
