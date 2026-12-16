import Config

if config_env() == :prod do
  config :ehmon, :report_mf, {:ehmon, :info_report}
end

if config_env() == :test do
  # Don't fetch tz data in test mode; can cause a race if we're doing TZ
  # operations while it updates.
  config :tzdata, :autoupdate, :disabled
end

config :open_trip_planner_client,
  timezone: read_config(:dotcom)[:timezone]
