import Config
config :logger, level: :info
config :ex_owm, api_key: System.get_env("OWM_API_KEY")

# This file is only loaded when working on ExOwm itself, never when ExOwm is a
# dependency. Keep library defaults in code (ExOwm.Application, ExOwm.Client) so the
# test suite runs with the same settings as host applications.

# Optional overrides, as a host application would set them:
# config :ex_owm, :req_options, receive_timeout: 5_000
# config :ex_owm, :cache_enabled, true
# config :ex_owm, :default_ttl, :timer.minutes(10)
# config :ex_owm, :current_weather_ttl, :timer.minutes(10)
# config :ex_owm, ExOwm.Cache, max_size: 10_000
