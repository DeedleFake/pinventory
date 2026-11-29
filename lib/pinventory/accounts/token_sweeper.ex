defmodule Pinventory.Accounts.TokenSweeper do
  @moduledoc """
  Deletes expired `users_tokens` rows when the app starts and every hour
  after. The verify queries already ignore expired rows; this keeps them
  from piling up.
  """
  use GenServer

  alias Pinventory.Accounts

  @interval :timer.hours(1)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil), do: {:ok, nil, {:continue, :sweep}}

  @impl true
  def handle_continue(:sweep, state), do: sweep(state)

  @impl true
  def handle_info(:sweep, state), do: sweep(state)

  defp sweep(state) do
    Accounts.delete_expired_user_tokens()
    Process.send_after(self(), :sweep, @interval)
    {:noreply, state}
  end
end
