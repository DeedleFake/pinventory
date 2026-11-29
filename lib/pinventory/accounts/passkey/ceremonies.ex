defmodule Pinventory.Accounts.Passkey.Ceremonies do
  @moduledoc """
  Passkey ceremonies waiting for the browser's response, keyed by the
  browser's `:passkey_binding` and the challenge.

  They live here rather than in the LiveView process, so a prompt left open
  across a reconnect still finishes in the new process, and a response or
  cancel acts only on the ceremony it names. `take/2` removes the ceremony,
  so each is used at most once. Ceremonies past their Wax timeout are
  dropped on the next `put/2`.
  """
  use GenServer

  alias Pinventory.Accounts.Passkey.Ceremony

  @table __MODULE__

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, nil}
  end

  @doc """
  Holds `ceremony` for the browser with `binding`. Returns its challenge as
  the browser sees it (base64url), which names it in `take/2`.
  """
  @spec put(String.t() | nil, Ceremony.t()) :: String.t()
  def put(binding, %Ceremony{challenge: challenge} = ceremony) do
    now = System.system_time(:second)
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
    key = Base.url_encode64(challenge.bytes, padding: false)
    :ets.insert(@table, {{binding, key}, ceremony, challenge.issued_at + challenge.timeout})
    key
  end

  @doc "Removes and returns the ceremony `put/2` named `key` for `binding`."
  @spec take(String.t() | nil, term()) :: Ceremony.t() | nil
  def take(binding, key) do
    case :ets.take(@table, {binding, key}) do
      [{_, ceremony, _expires_at}] -> ceremony
      [] -> nil
    end
  end
end
