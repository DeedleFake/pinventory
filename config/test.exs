import Config

# Configure your database (SQLite file; no async DB tests — one writer at a time)
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :pinventory, Pinventory.Repo,
  database:
    System.get_env("DATABASE_PATH") ||
      Path.expand(
        "../priv/repo/pinventory_test#{System.get_env("MIX_TEST_PARTITION")}.db",
        __DIR__
      ),
  pool: Ecto.Adapters.SQL.Sandbox,
  # DB tests run with async: false (single writer); keep the pool small.
  pool_size: 5

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :pinventory, PinventoryWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "fzjdaPx3NfaFk44aeNW6t+sUVUuo+4sT7V1R6yPYvqQnH6Y2+/8Lpr6EZ2t+/nw8",
  server: false

# Tests start Accounts.TokenSweeper themselves, inside the SQL sandbox.
config :pinventory, :sweep_tokens, false

# In test we don't send emails
config :pinventory, Pinventory.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
