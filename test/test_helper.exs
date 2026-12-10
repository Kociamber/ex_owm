# Tests tagged :api_based_test call the real OpenWeatherMap API and need OWM_API_KEY.
# Run them with: mix test --include api_based_test
ExUnit.start(exclude: [:api_based_test])
