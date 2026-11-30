defmodule PinventoryWeb.NamingConventionLiveTest do
  use PinventoryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Pinventory.AccountsFixtures

  alias Pinventory.Accounts
  alias Pinventory.Accounts.Scope
  alias Pinventory.NamingConvention

  setup :register_and_log_in_user

  test "the items list links to the naming convention", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(
             view,
             ~s(#items-actions #naming-convention[href="/items/naming-convention"]),
             "Naming convention"
           )
  end

  test "shows the seeded convention as the initial version", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    assert has_element?(view, ~s|#nav-items[aria-current="page"]|)
    assert has_element?(view, "#convention-text", "Boxes of Tissues")
    assert has_element?(view, "#convention-preview-body strong", "Boxes of Tissues")
    assert has_element?(view, "#convention-last-edit", "Initial version")
    assert has_element?(view, "#convention-save[disabled]")
    refute has_element?(view, "#convention-history-open")
  end

  test "the preview keeps the page's heading as the only h1", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    assert has_element?(view, "h1", "Naming convention")
    assert has_element?(view, "#convention-preview-body h2", "Item names")
    refute has_element?(view, "#convention-preview-body h1")
  end

  test "previews edits sanitized and saves them as a new version", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view
    |> form("#convention-form",
      convention: %{text: "## Units\n\n<script>x()</script>\n\n*Boxes*"}
    )
    |> render_change()

    assert has_element?(view, ~s(#convention-preview-body h3[data-sourcepos="1:1-1:8"]), "Units")
    assert has_element?(view, "#convention-preview-body em", "Boxes")
    refute render(element(view, "#convention-preview-body")) =~ "<script"
    assert has_element?(view, "#convention-hint", "Unsaved changes")
    refute has_element?(view, "#convention-save[disabled]")

    view |> form("#convention-form") |> render_submit()

    assert %{number: 1, text: "## Units\n\n<script>x()</script>\n\n*Boxes*"} =
             NamingConvention.current()

    assert has_element?(view, "#convention-last-edit", "Last edited by #{user.email}")
    assert has_element?(view, "#convention-last-edit", "v1")
    assert has_element?(view, "#convention-save[disabled]")
  end

  test "Format rewrites the Markdown in the form", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view
    |> form("#convention-form", convention: %{text: "Units\n=====\n\n* __Boxes__"})
    |> render_change()

    view |> element("#convention-format") |> render_click()

    assert view |> element("#convention-text") |> render() =~ "># Units\n\n- **Boxes**</textarea>"
    assert has_element?(view, "#convention-format-status", "Formatted")

    view |> element("#convention-format") |> render_click()

    assert has_element?(view, "#convention-format-status", "Already tidy")
  end

  test "history labels agent edits, compares versions, and restores into the form", %{
    conn: conn,
    scope: scope,
    user: user
  } do
    {:ok, {_secret, token}} = Accounts.create_api_token(user, "Claude on phone")
    {:ok, _} = NamingConvention.save(scope, 0, "Plural names")

    {:ok, _} =
      NamingConvention.save(Scope.for_api_token(user, token), 1, "Plural names with units")

    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    assert has_element?(view, "#convention-last-edit", "#{user.email} via Claude on phone")
    view |> element("#convention-history-open") |> render_click()

    assert_patch(view, ~p"/items/naming-convention?version=2")
    assert has_element?(view, "#convention-history-version-0", "Initial version")
    assert has_element?(view, "#convention-history-version-2", "via Claude on phone")
    assert has_element?(view, "#convention-history-summary", "v1 → v2")
    assert has_element?(view, "#convention-diff .text-success", "units")
    assert has_element?(view, "#convention-history-restore[disabled]")

    view |> form("#convention-compare-form", %{from: "0", to: "1"}) |> render_change()
    assert has_element?(view, "#convention-history-summary", "v0 → v1")

    view |> element("#convention-history-restore") |> render_click()

    assert_patch(view, ~p"/items/naming-convention")
    assert has_element?(view, "#convention-text", "Plural names")
    assert has_element?(view, "#convention-hint", "restored from v1")

    view |> form("#convention-form") |> render_submit()

    assert %{number: 3, text: "Plural names"} = NamingConvention.current()
  end

  test "a compare or view change sent as the history closes leaves it closed", %{
    conn: conn,
    scope: scope
  } do
    {:ok, _} = NamingConvention.save(scope, 0, "Plural names")
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention?version=1")

    render_patch(view, ~p"/items/naming-convention")
    render_hook(view, "compare_versions", %{"from" => "0", "to" => "1"})
    render_hook(view, "set_diff_view", %{"view" => "split"})

    refute has_element?(view, "#convention-history-summary")
    assert has_element?(view, "#convention-text", "Plural names")
  end

  test "an unedited page loads a save made elsewhere", %{conn: conn} do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")

    assert has_element?(view, "#convention-text", "Sam's version")
    assert has_element?(view, "#convention-last-edit", "sam@example.com")
    refute has_element?(view, "#convention-stale")
  end

  test "a reloaded convention reaches the text box even while focused", %{conn: conn} do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")
    before = NamingConvention.current().text

    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")

    assert_push_event(view, "reload-field", %{
      id: "convention-text",
      from: ^before,
      to: "Sam's version"
    })
  end

  test "edited text warns live, and keeping it saves on top", %{conn: conn} do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view |> form("#convention-form", convention: %{text: "My version"}) |> render_change()
    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")

    assert has_element?(view, "#convention-stale-message", "sam@example.com saved version 1")
    assert has_element?(view, "#convention-stale-diff")
    assert has_element?(view, "#convention-text", "My version")
    assert has_element?(view, "#convention-save[disabled]")

    view |> element("#convention-stale-keep") |> render_click()
    refute has_element?(view, "#convention-stale")

    view |> form("#convention-form") |> render_submit()

    assert %{number: 2, text: "My version"} = NamingConvention.current()
  end

  test "the warning clears when the saved text goes back, and Save writes on top", %{
    conn: conn
  } do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    seeded = NamingConvention.current().text
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view |> form("#convention-form", convention: %{text: "My version"}) |> render_change()
    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")
    assert has_element?(view, "#convention-stale")

    {:ok, _} = NamingConvention.save(sam, 1, seeded)

    refute has_element?(view, "#convention-stale")
    refute has_element?(view, "#convention-save[disabled]")

    view |> form("#convention-form") |> render_submit()

    assert %{number: 3, text: "My version"} = NamingConvention.current()
  end

  test "load their version drops the user's edits", %{conn: conn} do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view |> form("#convention-form", convention: %{text: "My version"}) |> render_change()
    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")
    view |> element("#convention-stale-load") |> render_click()

    refute has_element?(view, "#convention-stale")
    assert has_element?(view, "#convention-text", "Sam's version")
    assert has_element?(view, "#convention-save[disabled]")
  end

  test "a second keep or load click after the warning closed changes nothing", %{conn: conn} do
    sam = user_scope_fixture(user_fixture(%{email: "sam@example.com"}))
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    view |> form("#convention-form", convention: %{text: "My version"}) |> render_change()
    {:ok, _} = NamingConvention.save(sam, 0, "Sam's version")
    view |> element("#convention-stale-keep") |> render_click()
    render_hook(view, "keep_my_edits", %{})
    render_hook(view, "load_latest", %{})

    assert has_element?(view, "#convention-text", "My version")
    refute has_element?(view, "#convention-save[disabled]")
  end

  test "shows who else has the convention open", %{conn: conn} do
    sam = user_fixture(%{email: "sam@example.com"})
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")
    {:ok, _theirs, _html} = live(log_in_user(build_conn(), sam), ~p"/items/naming-convention")

    assert_eventually(fn -> has_element?(view, "#convention-editors", "sam@example.com") end)
  end

  test "a save that crosses another save warns instead of overwriting", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/items/naming-convention")

    # A save whose notice hasn't reached the page yet.
    Pinventory.Repo.insert!(%NamingConvention.Version{number: 1, text: "Sam's version"})

    view |> form("#convention-form", convention: %{text: "My version"}) |> render_submit()

    assert has_element?(view, "#convention-stale")
    assert has_element?(view, "#convention-text", "My version")
    assert NamingConvention.current().text == "Sam's version"
  end

  describe "item pages" do
    test "show the convention read-only with a link that opens a new tab", %{conn: conn} do
      for path <- [~p"/item", ~p"/item/#{item_fixture()}"] do
        {:ok, view, _html} = live(conn, path)

        assert has_element?(view, "details#item-naming-convention summary", "Naming convention")
        assert has_element?(view, "#item-naming-convention-body strong", "Boxes of Tissues")

        assert has_element?(
                 view,
                 ~s(#item-naming-convention-edit[href="/items/naming-convention"][target="_blank"])
               )

        refute has_element?(view, "#item-naming-convention textarea")
      end
    end

    test "render the convention's headings below the page's h1", %{conn: conn} do
      for path <- [~p"/item", ~p"/item/#{item_fixture()}"] do
        {:ok, view, _html} = live(conn, path)

        assert has_element?(view, "#item-naming-convention-body h2", "Item names")
        refute has_element?(view, "#item-naming-convention-body h1")
      end
    end
  end

  defp item_fixture do
    {:ok, item} = Pinventory.Items.create_item(user_scope_fixture(), %{name: "Light bulbs"})
    item
  end

  # Presence diffs reach the page a moment after the other page joins.
  defp assert_eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> flunk("condition never became true")
      true -> Process.sleep(20) && assert_eventually(fun, tries - 1)
    end
  end
end
