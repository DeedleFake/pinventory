---
name: verify-live-views
description: Model-check Pinventory pages that load a list once while other people add and remove its rows (LocationsLive floor tabs, LocationLive items and its delete guard, EditItemLive @locations stock rows, ItemsLive location filter, and the Settings Users tab's pending invites), using a TLA+ model whose guard settings are read from the code. Use when a change touches those pages' mount, handle_params, load_tab, PubSub or LiveEdits subscriptions, select_floor, apply_selected_floor, open_delete_modal, has_items?, refresh_location_items, the item save's stock errors, Items.validate_locations_exist, the location filter options, Accounts.revoke_invite, or the invite stream, or when running /verify-live-views.
---

# Verify live views

A TLA+ model checks what happens when a page loads a list of rows once and other people then add or remove those rows. It checks that no change elsewhere crashes the page, that a page that has handled its notices shows the rows that exist, and that the page never refuses an action only because its list is stale and then keeps that list. TLC, the TLA+ model checker, tries every order of the steps below within the bounds.

## Run it

From the repo root:

```bash
./.cursor/skills/verify-live-views/scripts/check-live-views
```

It needs Java 11 or newer, `perl`, and `curl`. It shares `tla2tools.jar` 1.7.4 in `~/.cache/pinventory/` with `verify-save-conflicts`, and downloads and checks it the same way. All runs take about 10 seconds. Output and counterexamples go to `tmp/verify-live-views/`.

To check one rule of one run alone, ignoring the known findings list:

```bash
./.cursor/skills/verify-live-views/scripts/check-live-views --only item:NoStaleRefusal
```

There is one run per page and list:

- `locations`: `LocationsLive`, its floor tabs. The user picks a floor.
- `location`: `LocationLive`, the items stocked at the location. The user tries to delete the location.
- `item`: `EditItemLive`, `@locations`, one stock row each. The user enters stock at a location and saves.
- `items`: `ItemsLive`, the location filter options. The user filters by a location.
- `invites`: `UserLive.Settings` Users tab, the pending invites stream. The user revokes an invite.

## What it checks

| Rule | Plain meaning | Harm when broken |
|---|---|---|
| `ViewNeverCrashes` | No change elsewhere crashes the page. | The LiveView dies and a typed new-location name is lost. |
| `CaughtUpViewMatchesStore` | Once its notices are handled, an open page shows the rows that exist. | Deleted floors, locations, or invites still show, and new ones never appear until a reload. |
| `NoStaleRefusal` | The page never refuses an action only because its list is stale and then keeps that list. | Every retry fails the same way until the user reloads. |

## Read the result

- `PASS <run>: ...` lists every rule that held in every reachable state of that run.
- `FAIL <run>:<rule>` means a new break. Open the `.out` file it names. Its `State N:` lines are the steps.
- `KNOWN FINDING still present` is expected for the findings below. The check exits 0 when only those fail.
- `FIXED? <run>:<rule> now passes` means the model no longer finds that break. Confirm the fix with a test, then remove it from `KNOWN_FINDINGS` in the script and from Findings below. The check exits 1 until you do.
- `TOOL ERROR` means TLC did not finish. Read the `.out` file.

Read every result with the `/statechart` skill. It turns a violation into its shortest path in plain words.

## Real bug or modeling error

The script prints `code facts` first, one line per run. Each is a model constant read from the code by a regex in the script.

| Constant | TRUE when the code has |
|---|---|
| `Kind` | not read: `"block"` for `location` (the delete guard), `"pick"` for the others |
| `Subscribes` | a subscription covering the list's rows: `PubSub` or `LiveEdits.subscribe(` in `locations_live.ex`; `subscribe({:item` in `location_live.ex`; `subscribe({:location` or `{:locations` in `edit_item_live.ex`; `subscribe(` in `items_live.ex`; a `subscribe(` naming invites in `settings.ex`. FALSE on every page today |
| `ToleratesMissing` | `locations`: no `FloorPlans.get_floor!(` in `locations_live.ex` (FALSE today). `item`: `Items.validate_locations_exist/3`, which returns an error. `invites`: the `{:error, _} ->` branch of `revoke_invite/2`, which the `revoke` handler calls. TRUE for `location` and `items` |
| `RefreshOnRefusal` | `location`: `open_delete_modal/1` calling `refresh_location_items/1`. `item`: the save's `ItemLocation` error branch calling `Locations.list(`. `items`: `handle_params/3` reloading `location_options`. `invites`: that branch re-streaming `:invites`. FALSE on every page today |

When a rule fails:

1. A fact flipped, and the change meant to remove or move that guard. If the guard is gone, the failure is real. If it moved, update its regex and rerun.
2. A fact flipped by accident, for example after a reformat. Fix the regex.
3. No fact changed, but a rule fails. Compare the action in the table below with the code and update the model to match the code. Never loosen a rule to make it pass.

## Where the model comes from

| Model action | Code |
|---|---|
| `Open`, `Close` | the page's `mount/3` or `handle_params/3` (`load_tab(:users)` for invites), and leaving |
| `Change` | another page or the MCP agent deleting or creating a floor, a location, an item's stock at this location, or an invite; an invite also leaves the pending list when someone uses it or it expires |
| `Notice` | a subscribed page reloading its list. No page subscribes today, so this never runs |
| `Pick` | `select_floor` then `apply_selected_floor`, which calls `FloorPlans.get_floor!/1`; Save with stock at a location from `@locations`, refused by `validate_locations_exist/3` with "does not exist"; the location filter, `Items.list_items/1` with `:location_id`; `revoke`, `Accounts.revoke_invite/1`, which returns `{:error, :not_pending}` for a used or expired invite ("Could not revoke invite.") |
| `TryDelete` | `open_delete_modal/1`, which refuses while `:has_items?` is set. When the page's list is empty, `Locations.delete/2` checks the store again, and a refusal there calls `refresh_location_items/1` |

## Bounds and assumptions

- One page per run, two interchangeable rows, at most two changes by others.
- Rows are only present or absent. Renames and counts are left out: the edit pages' renames are `verify-save-conflicts`'s, and the floor plan page's are `verify-floor-plan-session`'s.
- An action on a row the page shows but the store no longer has is refused or crashes as the code does. Picking a row that exists always works.

## Not covered

- The floor plan canvas on `/locations` and its placements, which redraw from the same stale floor. `verify-client-hooks` covers the canvas hooks.
- The item page's delete modal totals, which are a snapshot from when it opened, and the Users tab's latest invite link. Both are display only.
- Anything beyond the bounds above.

## Findings

Each finding is in `KNOWN_FINDINGS` in the script, as `run:rule`.

- `locations:ViewNeverCrashes`. The user is on `/locations`. Someone deletes a floor on the floor plan page. `LocationsLive` subscribes to nothing, so the tab stays. The user clicks it: `select_floor` patches to it, and `apply_selected_floor` calls `FloorPlans.get_floor!/1`, which raises. A typed new-location name is lost.
- `*:CaughtUpViewMatchesStore`, on every run. None of these pages subscribes to changes of the list it shows, so after any change elsewhere it shows the old list until a reload: floor tabs and locations on `/locations`, the items at a location, `@locations` on the item page (a new location has no stock row), the filter options on `/`, and the pending invites.
- `location:NoStaleRefusal`. The location page loads with items. Someone moves the last item elsewhere. The user presses Delete: `open_delete_modal/1` refuses with "Remove items from this location first." from the stale `:has_items?`, and nothing reloads it, so Delete stays blocked until a reload. `LocationLive` subscribes only to its own location's topic.
- `item:NoStaleRefusal`. The item page loads. Someone deletes a location that had none of this item. The user enters stock there and saves: `validate_locations_exist/3` refuses, the flash says "location does not exist", and `@locations` still has the row, so every save with that row fails until a reload.
- `items:NoStaleRefusal`. The user filters `/` by a location someone has since deleted. The list is empty and the option stays.
- `invites:NoStaleRefusal`. The user opens the Users tab. Someone registers with an invite, or it expires. The user presses Revoke on it: `revoke_invite/1` returns `{:error, :not_pending}` and the page says "Could not revoke invite.", with the invite still listed.

## Coverage

Sync commit: `f2154b6fd6e95309198b2a5aa338521208772306`

Move the sync commit forward only after you confirm, at the new commit, that the model and the code facts still describe the code below. The script lists covered files changed since the sync commit.

- `lib/pinventory_web/live/locations_live.ex`: `mount/3`, `handle_params/3`, `handle_event/3` for `select_floor`, `apply_selected_floor`
- `lib/pinventory_web/live/location_live.ex`: `handle_params/3`, the `LiveEdits` subscription, `open_delete_modal/1`, `delete_blocked?/1`, `refresh_location_items/1`, `confirm_delete`
- `lib/pinventory_web/live/edit_item_live.ex`: `load_item/2` (`Locations.list()`), the `save` handler's error branches, the `LiveEdits` subscription
- `lib/pinventory_web/live/items_live.ex`: `mount/3`, `handle_params/3`
- `lib/pinventory_web/live/user_live/settings.ex`: `load_tab(:users)`, `handle_event/3` for `revoke`, `revoke_invite/2`
- `lib/pinventory/items.ex`: `validate_locations_exist/3`
- `lib/pinventory/accounts.ex`: `revoke_invite/1`, `list_pending_invites/0`
