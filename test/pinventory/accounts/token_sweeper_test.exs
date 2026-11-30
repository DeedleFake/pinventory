defmodule Pinventory.Accounts.TokenSweeperTest do
  use Pinventory.DataCase, async: false

  import Ecto.Query
  import Pinventory.AccountsFixtures

  alias Pinventory.Accounts
  alias Pinventory.Accounts.{TokenSweeper, UserToken}
  alias Pinventory.Repo

  defp age(token, amount, unit) do
    at = DateTime.add(DateTime.utc_now(:second), -amount, unit)
    Repo.update_all(from(t in UserToken, where: t.token == ^token), set: [inserted_at: at])
  end

  defp contexts, do: Repo.all(from t in UserToken, select: t.context, order_by: t.context)

  test "deletes expired token rows and keeps live ones" do
    user = user_fixture()

    expired_session = Accounts.generate_user_session_token(user)
    age(expired_session, 15, :day)
    live_session = Accounts.generate_user_session_token(user)

    Accounts.mint_passkey_login_token(user, "binding")

    Repo.update_all(from(t in UserToken, where: t.context == "passkey_login"),
      set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -2, :minute)]
    )

    {_encoded, change} = UserToken.build_email_token(user, "change:#{user.email}")
    Repo.insert!(change)
    age(change.token, 8, :day)

    assert length(contexts()) == 4

    pid = start_supervised!(TokenSweeper)
    :sys.get_state(pid)

    assert contexts() == ["session"]
    assert Accounts.get_user_by_session_token(live_session)
  end
end
