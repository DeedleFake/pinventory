defmodule PinventoryWeb.ItemsLiveTest do
  use PinventoryWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Pinventory.Items
  alias Pinventory.Locations

  setup :register_and_log_in_user

  test "redirects unauthenticated users to log in" do
    conn = build_conn()
    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/")
    assert path == ~p"/user/log-in"
  end

  test "renders empty state when there are no items", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "h1", "Items")
    assert has_element?(view, "#items-empty", "No items yet")
    assert has_element?(view, "#items-empty a[href='/item']")
  end

  test "shows new item action and header nav", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#items-actions #new-item[href='/item']", "New Item")
    refute has_element?(view, "#item-delete")
    refute has_element?(view, "#edit-locations")
    assert has_element?(view, ~s|#nav-items[href="/"][aria-current="page"]|, "Items")
    assert has_element?(view, ~s|#nav-locations[href="/locations"]|, "Locations")
    refute has_element?(view, ~s|#nav-locations[aria-current="page"]|)
  end

  test "lists items with stock labels and links to edit", %{conn: conn, scope: scope, user: user} do
    {:ok, garage} = Locations.create(scope, %{name: "Garage"})
    {:ok, shelf} = Locations.create(scope, %{name: "Shelf"})

    {:ok, screws} =
      Items.create_item(scope, %{name: "Screws"}, %{garage.id => 5, shelf.id => 3})

    {:ok, empty} = Items.create_item(scope, %{name: "Empty Box"})

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#items-#{screws.id}")
    assert has_element?(view, "a[href='/item/#{screws.id}']", "Screws")
    assert has_element?(view, "#items-#{screws.id}-stock", "8 total in 2 locations")
    assert has_element?(view, "#items-#{screws.id}-last-stock", "Last quantity change:")
    assert has_element?(view, "#items-#{screws.id}-last-stock", user.email)

    assert has_element?(view, "a[href='/item/#{empty.id}']", "Empty Box")
    assert has_element?(view, "#items-#{empty.id}-stock", "0 total")
    refute has_element?(view, "#items-#{empty.id}-stock", " in ")
    refute has_element?(view, "#items-#{empty.id}-last-stock")
  end

  test "uses singular location wording for one stock location", %{conn: conn, scope: scope} do
    {:ok, garage} = Locations.create(scope, %{name: "Garage"})
    {:ok, item} = Items.create_item(scope, %{name: "Hammer"}, %{garage.id => 2})

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#items-#{item.id}-stock", "2 total in 1 location")
  end

  test "filters items by name", %{conn: conn, scope: scope} do
    {:ok, _} = Items.create_item(scope, %{name: "Box Nails"})
    {:ok, _} = Items.create_item(scope, %{name: "Hammer"})

    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#items-filter-form", %{q: "nail"})
    |> render_change()

    assert_patch(view, "/?q=nail")
    assert has_element?(view, "#items a", "Box Nails")
    refute has_element?(view, "#items a", "Hammer")
  end

  test "filters items by typed letters in order, in any word order", %{conn: conn, scope: scope} do
    {:ok, _} = Items.create_item(scope, %{name: "Paint brush"})
    {:ok, _} = Items.create_item(scope, %{name: "Paper towels"})
    {:ok, _} = Items.create_item(scope, %{name: "Handsaw"})

    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#items-filter-form", %{q: "pntbrsh"})
    |> render_change()

    assert has_element?(view, "#items a", "Paint brush")
    refute has_element?(view, "#items a", "Paper towels")
    refute has_element?(view, "#items a", "Handsaw")

    view
    |> form("#items-filter-form", %{q: "towel paper"})
    |> render_change()

    assert has_element?(view, "#items a", "Paper towels")
    refute has_element?(view, "#items a", "Paint brush")

    view
    |> form("#items-filter-form", %{q: "saw"})
    |> render_change()

    assert has_element?(view, "#items a", "Handsaw")
    refute has_element?(view, "#items a", "Paint brush")
  end

  test "lists exact word matches above loose matches", %{conn: conn, scope: scope} do
    {:ok, _} = Items.create_item(scope, %{name: "Bags of Almonds"})
    {:ok, _} = Items.create_item(scope, %{name: "Salmon"})

    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view
      |> form("#items-filter-form", %{q: "salmon"})
      |> render_change()

    {salmon, _} = :binary.match(html, "Salmon")
    {almonds, _} = :binary.match(html, "Bags of Almonds")
    assert salmon < almonds
  end

  test "filters items by location", %{conn: conn, scope: scope} do
    {:ok, garage} = Locations.create(scope, %{name: "Garage"})
    {:ok, shelf} = Locations.create(scope, %{name: "Shelf"})

    {:ok, _} = Items.create_item(scope, %{name: "Drill"}, %{garage.id => 1})
    {:ok, _} = Items.create_item(scope, %{name: "Tape"}, %{shelf.id => 2})

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#items-filter-form option", "Garage")

    view
    |> form("#items-filter-form", %{location: garage.id})
    |> render_change()

    assert_patch(view, "/?location=#{garage.id}")
    assert has_element?(view, "#items a", "Drill")
    refute has_element?(view, "#items a", "Tape")
  end

  test "locations and items changed elsewhere show up", %{conn: conn, scope: scope} do
    {:ok, view, _html} = live(conn, ~p"/")

    {:ok, garage} = Locations.create(scope, %{name: "Garage"})
    {:ok, _} = Items.create_item(scope, %{name: "Drill"}, %{garage.id => 3})

    assert has_element?(view, "#items-filter-form option", "Garage")
    assert has_element?(view, "#items a", "Drill")
    assert has_element?(view, "#items a", "3 total in 1 location")
  end

  test "a location filter deleted elsewhere is cleared", %{conn: conn, scope: scope} do
    {:ok, attic} = Locations.create(scope, %{name: "Attic"})
    {:ok, _} = Items.create_item(scope, %{name: "Lamp"})
    {:ok, view, _html} = live(conn, ~p"/?q=la&location=#{attic.id}")
    refute has_element?(view, "#items a", "Lamp")

    {:ok, _} = Locations.delete(scope, attic)

    assert_patch(view, "/?q=la")
    refute has_element?(view, "#items-filter-form option", "Attic")
    assert has_element?(view, "#items a", "Lamp")
  end

  test "shows no-match empty state when filters exclude everything", %{conn: conn, scope: scope} do
    {:ok, _} = Items.create_item(scope, %{name: "Hammer"})

    {:ok, view, _html} = live(conn, ~p"/?q=zzzz")

    assert has_element?(view, "#items-empty", "No items match")
    refute has_element?(view, "#items a", "Hammer")
  end

  test "navigates to the item editor when a row is clicked", %{conn: conn, scope: scope} do
    {:ok, item} = Items.create_item(scope, %{name: "Level"})

    {:ok, view, _html} = live(conn, ~p"/")

    {:ok, _view, html} =
      view
      |> element("#items-#{item.id}")
      |> render_click()
      |> follow_redirect(conn, ~p"/item/#{item.id}")

    assert html =~ "Edit item"
  end
end
