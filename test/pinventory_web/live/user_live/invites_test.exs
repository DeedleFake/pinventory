defmodule PinventoryWeb.UserLive.InvitesTest do
  use PinventoryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Pinventory.AccountsFixtures

  alias Pinventory.Accounts

  setup :register_and_log_in_user

  test "redirects if user is not logged in", %{conn: _conn} do
    # A user must exist so the app redirects to log in (not bootstrap register).
    _user = user_fixture()
    conn = build_conn()
    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/user/settings/users")
    assert path == ~p"/user/log-in"
  end

  test "users tab lists empty invites and generates an invite with email", %{
    conn: conn,
    user: user
  } do
    {:ok, view, html} = live(conn, ~p"/user/settings/users")

    assert html =~ "Invites"
    assert html =~ "Users"
    assert has_element?(view, "#settings-tab-users")
    assert has_element?(view, "#invites-empty", "No pending invites")
    assert has_element?(view, "#generate-invite-form")
    assert has_element?(view, "#generate-invite")
    assert has_element?(view, "#users-#{user.id}")
    assert has_element?(view, "#users-#{user.id}", user.email)

    invite_email = unique_user_email()

    view
    |> form("#generate-invite-form", invite: %{email: invite_email})
    |> render_submit()

    html = render(view)
    assert html =~ "Invite created"
    assert has_element?(view, "#latest-invite")
    assert has_element?(view, "#latest-invite-url")
    assert has_element?(view, "#copy-latest-invite")
    assert html =~ invite_email

    [invite] = Accounts.list_pending_invites()
    assert invite.email == invite_email
    assert has_element?(view, "#invites-#{invite.id}")
    assert has_element?(view, "#invites-#{invite.id}", invite_email)
    assert has_element?(view, "#revoke-invite-#{invite.id}")
    # Plain token is not re-exposed on list rows
    refute has_element?(view, "#copy-invite-#{invite.id}")
    refute has_element?(view, "#invite-url-#{invite.id}")
  end

  test "generate invite form validates email", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/user/settings/users")

    html =
      view
      |> form("#generate-invite-form", invite: %{email: "bad"})
      |> render_change()

    assert html =~ "must have the @ sign"
    assert Accounts.list_pending_invites() == []
  end

  test "generate invite submit rejects invalid email without minting", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/user/settings/users")

    html =
      view
      |> form("#generate-invite-form", invite: %{email: "bad"})
      |> render_submit()

    assert html =~ "must have the @ sign"
    refute has_element?(view, "#latest-invite")
    assert Accounts.list_pending_invites() == []
  end

  test "users tab lists all users", %{conn: conn, user: user} do
    other = user_fixture()

    {:ok, view, _html} = live(conn, ~p"/user/settings/users")

    assert has_element?(view, "#users-#{user.id}", user.email)
    assert has_element?(view, "#users-#{other.id}", other.email)
    assert has_element?(view, "#users-#{user.id}", "You")
  end

  test "revokes an invite and clears latest panel when matching", %{conn: conn, user: user} do
    {invite, _token} = invite_fixture(user)

    {:ok, view, _html} = live(conn, ~p"/user/settings/users")
    assert has_element?(view, "#invites-#{invite.id}")

    view |> element("#revoke-invite-#{invite.id}") |> render_click()

    refute has_element?(view, "#invites-#{invite.id}")
    assert Accounts.list_pending_invites() == []
  end

  test "clears latest invite panel when that invite is revoked", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/user/settings/users")

    invite_email = unique_user_email()

    view
    |> form("#generate-invite-form", invite: %{email: invite_email})
    |> render_submit()

    assert has_element?(view, "#latest-invite")

    [invite] = Accounts.list_pending_invites()
    view |> element("#revoke-invite-#{invite.id}") |> render_click()

    refute has_element?(view, "#latest-invite")
  end

  test "can patch between account and users tabs", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/user/settings")

    assert has_element?(view, "#settings-account")
    refute has_element?(view, "#settings-users")

    view |> element("#settings-tab-users") |> render_click()

    assert_patch(view, ~p"/user/settings/users")
    assert has_element?(view, "#settings-users")
    refute has_element?(view, "#settings-account")

    view |> element("#settings-tab-account") |> render_click()

    assert_patch(view, ~p"/user/settings")
    assert has_element?(view, "#settings-account")
  end

  describe "invites changed elsewhere" do
    test "a new invite shows up, and used or revoked ones leave", %{conn: conn} do
      {used, token} = invite_fixture()
      {revoked, _token} = invite_fixture()
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")

      {new, _token} = invite_fixture()

      {:ok, user} =
        Accounts.register_user_with_invite(
          token,
          valid_user_password_attributes(%{email: used.email})
        )

      {:ok, _} = Accounts.revoke_invite(revoked.id)

      assert has_element?(view, "#invites-#{new.id}")
      refute has_element?(view, "#invites-#{used.id}")
      refute has_element?(view, "#invites-#{revoked.id}")
      assert has_element?(view, "#users-#{user.id}")
    end

    test "an invite leaves the list when it expires", %{conn: conn} do
      {invite, _token} = invite_fixture()
      soon = DateTime.add(DateTime.utc_now(:second), 1)
      Pinventory.Repo.update!(Ecto.Changeset.change(invite, expires_at: soon))
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")
      assert has_element?(view, "#invites-#{invite.id}")

      Process.sleep(DateTime.diff(soon, DateTime.utc_now(), :millisecond) + 100)

      refute has_element?(view, "#invites-#{invite.id}")
    end

    test "revoking an invite used without notice reloads the list", %{conn: conn} do
      {invite, _token} = invite_fixture()
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")

      Pinventory.Repo.update!(
        Ecto.Changeset.change(invite, revoked_at: DateTime.utc_now(:second))
      )

      view |> element("#revoke-invite-#{invite.id}") |> render_click()

      assert render(view) =~ "Could not revoke invite."
      refute has_element?(view, "#invites-#{invite.id}")
    end

    test "the new invite link leaves when another tab revokes that invite", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")

      view
      |> form("#generate-invite-form", invite: %{email: unique_user_email()})
      |> render_submit()

      [invite] = Accounts.list_pending_invites()

      {:ok, other_tab, _html} = live(conn, ~p"/user/settings/users")
      other_tab |> element("#revoke-invite-#{invite.id}") |> render_click()

      refute has_element?(view, "#invites-#{invite.id}")
      refute has_element?(view, "#latest-invite")
    end

    test "the new invite link leaves when someone registers with it", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")
      email = unique_user_email()
      view |> form("#generate-invite-form", invite: %{email: email}) |> render_submit()

      [_, token] =
        Regex.run(~r{/user/invite/([^"]+)"}, render(element(view, "#latest-invite-url")))

      {:ok, _user} =
        Accounts.register_user_with_invite(token, valid_user_password_attributes(%{email: email}))

      refute has_element?(view, "#latest-invite")
    end

    test "the new invite link leaves when that invite expires", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")

      view
      |> form("#generate-invite-form", invite: %{email: unique_user_email()})
      |> render_submit()

      [invite] = Accounts.list_pending_invites()
      soon = DateTime.add(DateTime.utc_now(:second), 1)
      Pinventory.Repo.update!(Ecto.Changeset.change(invite, expires_at: soon))
      invite_fixture()
      assert has_element?(view, "#latest-invite")

      Process.sleep(DateTime.diff(soon, DateTime.utc_now(), :millisecond) + 100)

      refute has_element?(view, "#invites-#{invite.id}")
      refute has_element?(view, "#latest-invite")
    end
  end

  describe "after sudo mode ends on an open page" do
    setup %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/user/settings/users")
      %{view: view}
    end

    defp end_sudo(conn) do
      override_token_authenticated_at(
        get_session(conn, :user_token),
        DateTime.add(DateTime.utc_now(:second), -21, :minute)
      )
    end

    test "generating an invite sends you to log in", %{conn: conn, view: view} do
      end_sudo(conn)

      assert {:error, {:redirect, %{to: "/user/log-in"}}} =
               view
               |> form("#generate-invite-form", invite: %{email: unique_user_email()})
               |> render_submit()

      assert Accounts.list_pending_invites() == []
    end

    test "revoking an invite sends you to log in", %{conn: conn, view: view} do
      {:ok, invite, _token} = Accounts.create_invite(unique_user_email())
      end_sudo(conn)

      assert {:error, {:redirect, %{to: "/user/log-in"}}} =
               render_click(view, "revoke", %{"id" => invite.id})

      assert [%{id: id}] = Accounts.list_pending_invites()
      assert id == invite.id
    end
  end
end
