defmodule Pinventory.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [PinventoryWeb.Telemetry, Pinventory.Repo] ++
        token_sweeper() ++
        [
          {DNSCluster, query: Application.get_env(:pinventory, :dns_cluster_query) || :ignore},
          {Phoenix.PubSub, name: Pinventory.PubSub},
          PinventoryWeb.Presence,
          Pinventory.Accounts.Passkey.Ceremonies,
          # Start a worker by calling: Pinventory.Worker.start_link(arg)
          # {Pinventory.Worker, arg},
          # Start to serve requests, typically the last entry
          PinventoryWeb.Endpoint
        ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Pinventory.Supervisor]

    with {:ok, pid} <- Supervisor.start_link(children, opts) do
      # After the Endpoint starts: the RP origin defaults to its URL.
      Pinventory.Accounts.Passkey.RP.validate!()
      {:ok, pid}
    end
  end

  # Tests start it themselves, inside the SQL sandbox.
  defp token_sweeper do
    if Application.get_env(:pinventory, :sweep_tokens, true),
      do: [Pinventory.Accounts.TokenSweeper],
      else: []
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    PinventoryWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
