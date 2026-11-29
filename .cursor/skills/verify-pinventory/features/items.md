# Items

Items is the home list. A user creates a named item, sets quantities per location, keeps notes, filters the list, and reopens the same item from the row.

## Sub-features

- `items-empty` shows `No items yet. Add an item` on a fresh database.
- `items-new` opens `/item` from `#new-item`.
- `items-save` persists a name of at least two characters.
- `items-stock` changes quantity at a location and updates `#item-total-value`.
- `items-stock-invalid` rejects a typed quantity that is not a whole number from 0 to 1000000 (`-1`, `2.5`). The input gets `aria-invalid="true"`, `#quantity-error-<location-id>` reads `Enter a whole number from 0 to 1000000.`, the total keeps the last valid count, and `#item-save` is disabled until the value is fixed or plus/minus is used. A bad quantity alone still counts as an unsaved edit, so leaving the page asks first.
- `items-notes` saves free text in `#item_notes`. Dirty notes show `#item-notes-hint` with `Unsaved note change`.
- `items-notes-history` shows `#note-edited-menu` once an item has saved notes (`edited 1 time` right after create with notes, `edited 2 times` after the next note save). A version link (`#note-edited-<n>`) opens `#note-history`, which has `#note-history-restore`, `#note-view-inline` / `#note-view-split`, and `#note-history-close`.
- `items-naming-panel` shows the shared naming convention in a closed `#item-naming-convention` panel under the name, with an `Edit` link that opens the editor in a new tab. See [Naming convention](./naming-convention.md).
- `items-live` shows other people's saves on an open edit page as they happen, from the web or an agent. The page has three sections: name, notes, and quantities (all locations together). A section with no unsaved edits reloads in place, even in a field you have clicked into but not changed. A section with unsaved edits keeps them and shows its own warning: `#item-name-stale`, `#item-notes-stale`, or `#item-stock-stale`. Each has `-message` (`<email> saved a new name|new notes|new quantities while you were editing.`), `-their-edit` (`Their save: <Activity heading>`, `<email> via <token name>` for an agent), `-diff` (their name next to yours, a notes word diff, or `<location> · Theirs: n · Yours: m` rows), `-keep`, and `-load`. Save is disabled while a warning is open. Keep takes their version of only that section as the base, so the other sections stay theirs. A save only conflicts with a save to the same section: a quantity save goes through after someone else's rename. A save that crosses another save shows the same warning.
- `items-leave` asks `You have unsaved changes. Leave this page?` before a link, Back or Forward, or a reload takes you off an edit page with unsaved edits. Cancel keeps the page and the edits. Picking a name suggestion (`#item-suggestion-<id>`) asks the same question when stock or notes are typed, because it opens the other item; with only a typed name it opens it right away.
- `items-live-locations` keeps the quantity rows current while the page is open: a location created elsewhere gets its own row, and a deleted one loses its row. If you had typed a quantity at a deleted location, `#flash-error` reads `<location> was deleted, so the quantity you typed there was dropped.`
- `items-editors` shows `#item-editors` (`Also editing: <email>`) when another user has the item open. Your own second tab does not count.
- `items-live-deleted` sends an open edit page to `/` with flash `Someone deleted this item, so your changes were not saved.` when someone else deletes the item.
- `items-list` shows the saved row with a stock label (`#items-<id>-stock`) and the last stock change (`#items-<id>-last-stock`). The list and the `#location` options update without a reload when someone else saves or deletes an item or a location. If the filtered location is deleted, the filter drops it and keeps the name filter.
- `items-filter` narrows the list by name (`#q`) and by location (`#location`, option `All locations`). The two combine. The name filter works like fzf: each space-separated word must have all its letters in the name in order, with gaps allowed, in any word order (`vrfhmr` and `hammer verify` both find `Verify Hammer`). Case folding is ASCII only. A name filter lists the best match first: an exact word (`salmon` puts `Salmon` above `Bags of Almonds`), then a word start, then looser matches, with ties going to the shorter name.

## How to get to it (user POV)

- After login, the app opens `/` (Items).
- Choose `Items` in the header (`#nav-items`).
- Choose `New Item` (`#new-item`).
- Choose an item row (`#items-<id>`).

## Driving it with verify-pinventory

Preconditions:

- Doctor is green. `browser login` has landed on `#items-page`.
- A location from [Locations](./locations.md) exists. Its name is `Verify Garage`, or `Verify Shed` after the rename step. Use the name you created in the sqlite lookup below. If none exists, run the add step from [Locations](./locations.md) first (`goto /locations`, fill `#location-new_name`, click `#location-add-button`).
- No item is named `Verify Hammer`.

- **Empty or list chrome.** On `/`, run `verify-pinventory browser wait '#items-page'`. `#new-item` is visible. `#nav-items` is current. `#items-empty` text includes `No items yet`.
- **Open editor.** Choose New Item. Run `verify-pinventory browser click '#new-item'`. Wait for `#item-page`. `browser text '#item-page h1 >> nth=0'` prints `New item`. `browser enabled '#item-save'` prints `disabled`. `#item-delete` count is 0.
- **Name.** Type the name. Run `verify-pinventory browser fill '#item_name' 'Verify Hammer'`. Run `verify-pinventory browser wait-enabled '#item-save'`.
- **Stock.** Read the location id. Run `verify-pinventory sqlite "select id from locations where name = '<your location>';"`. Click plus. Run `verify-pinventory browser click '#quantity-inc-<location-id>'` with that id. `#item-total-value` reads `1`. `#item-total` has `data-stock-dirty="true"`.
- **Bad quantity.** Run `verify-pinventory browser fill '#quantity-<location-id>' '-1'`, then `verify-pinventory browser wait '#quantity-error-<location-id>'`. It reads `Enter a whole number from 0 to 1000000.` `browser enabled '#item-save'` prints `disabled` and `#item-total-value` still reads `1`. Fill `1` again. `#quantity-error-<location-id>` count is 0 and Save is enabled.
- **Notes.** Run `verify-pinventory browser fill '#item_notes' 'Top shelf'`. `#item-notes-hint` contains `Unsaved note change`.
- **Save.** Choose Save. Run `verify-pinventory browser click '#item-save'`. Wait for `#flash-info` with `Item created` and `#item-activity`. The page heading is `Edit item`. `#note-edited-menu` already reads `edited 1 time` because the create saved notes.
- **Note history.** Run `verify-pinventory browser fill '#item_notes' 'Bottom shelf'`. Wait for `#item-save` to enable, then click it. Wait for `#flash-info` `Item saved`. `#note-edited-menu` now reads `edited 2 times`. Click it, click `#note-edited-1`, and wait for `#note-history`. It lists v0 (empty), v1 and v2. Click `#note-history-restore`. The panel closes and `#item-notes-hint` reads `Unsaved note change · restored from v1`. Do not save. Leave with `verify-pinventory browser goto /`.
- **List.** On `/`, wait for `#items-page`. A link contains `Verify Hammer`. Stock text includes `1 total in 1 location`.
- **Filter match.** Type in the filter. Run `verify-pinventory browser fill '#q' 'hammer'`. Wait until `#items a` still contains `Verify Hammer`. `#q` value is `hammer`. Then fill `vrfhmr` and `hammer verify`. Both still show the hammer row. `hmrx` shows `No items match.` because `x` is not in the name.
- **Filter by location.** The harness cannot pick a `<select>` option. Run `verify-pinventory browser goto '/?location=<location-id>&q=ham'`. The hammer row shows only for the location that holds stock, and `No items match.` for an empty one.
- **Filter miss.** Replace the query. Run `verify-pinventory browser fill '#q' 'no-such-item'`. `#items-empty` contains `No items match.`
- **Persistence.** Clear the filter (`goto /`) and reopen the row. The editor `#item_name` value is `Verify Hammer`. Run `verify-pinventory sqlite "select name from items where name = 'Verify Hammer';"`. One row.
- **Live saves.** Needs an API token and the `mcp` function from [Agent access](./agent-access.md). On the hammer's edit page, fill `#item_notes` with `Garage shelf`. Click `#item_name` without typing. With `mcp`, call `rename_item` on the hammer with `name` `Verify Claw Hammer` and `read_name` `Verify Hammer`. Without a reload, `browser value '#item_name'` prints `Verify Claw Hammer` and no warning shows. Call `change_stock` with `add` 2 at the garage. Without a reload, `browser value '#quantity-<garage-id>'` prints the new count. Click `#quantity-inc-<garage-id>`, then call `change_stock` again. Wait for `#item-stock-stale`. `#item-stock-stale-message` names `verify@example.com via Verify Agent`. Click `#item-stock-stale-keep`. Save. Sqlite has the name `Verify Claw Hammer`, the notes `Garage shelf`, and your count.
- **Leave prompts.** On a saved item, fill `#quantity-<location-id>` with `-1`. `browser attr '#item-page' data-dirty` prints `true`. `verify-pinventory browser click '#nav-items'` leaves you on `#item-page`, because a plain click dismisses the prompt. `verify-pinventory browser back` prints `dismissed "You have unsaved changes. Leave this page?"` and the page keeps `-1`. That needs a LiveView step behind you (open the item from `/` or `/item`, not with `goto`); Back to a page opened with `goto` is a full page load, so the browser's own leave dialog asks instead and `back` prints `dismissed ""`. `verify-pinventory browser back-confirm` accepts it and leaves.
- **Suggestion prompt.** On `/item`, click `#quantity-inc-<location-id>`, click `#item_name`, and fill `vrfy hmr`. Wait for `#item-suggestion-<hammer-id>`. `browser click-dismiss '#item-suggestion-<hammer-id>'` prints the prompt and stays on `New item` with the count kept. Type the name again, then `browser click-confirm '#item-suggestion-<hammer-id>'` opens the hammer. Never use plain `click` here (see Drive in the skill body).
- **Locations change while open.** On the hammer's page, add `Verify Attic` from tab 2 (`PINVENTORY_TAB=2`, see [Locations](./locations.md)). Without a reload, `#quantity-<attic-id>` exists. Click `#quantity-inc-<attic-id>`, then delete `Verify Attic` from tab 2. `#flash-error` reads `Verify Attic was deleted, so the quantity you typed there was dropped.` and the row is gone.
- **List stays current.** Open `/` in tab 2. Call `create_item` with `mcp`, or change stock. Tab 2's `#items` shows it without a reload. Add an empty location, open `/?location=<its-id>&q=saw` in tab 2, and delete that location in tab 1 (see [Delete](./delete.md)). Tab 2's `#location` value is blank (`All locations`) and `#q` is still `saw`.
- **Two people.** Add `sam@example.com` and log in as person 2 (see `PINVENTORY_PERSON` in the skill Drive section). Both open the hammer. `browser text '#item-editors'` prints `Also editing: sam@example.com`, and person 2 sees `verify@example.com`. Fill `#item_notes` as yourself. As person 2, fill `#item_notes` and `#item_name` and save. Your `#item_name` shows their name with no warning. `#item-notes-stale` appears and `#item-notes-stale-message` reads `sam@example.com saved new notes while you were editing.` Click `#item-notes-stale-keep` and save. Sqlite has their name and your notes. For the name warning, both edit `#item_name` and person 2 saves. `#item-name-stale-diff` reads `Their name: <theirs> · Yours: <yours>`.
- **Deleted while open.** Open an item as yourself, then delete it as person 2 (see [Delete](./delete.md)). Your page lands on `#items-page` and `#flash-error` reads `Someone deleted this item, so your changes were not saved.`
- **Proof.** Run `verify-pinventory browser screenshot items/list.png` and `verify-pinventory browser html items/list.html` on `/` with the hammer row visible. Also keep the sqlite output.

## Gotchas

- Save and Delete sit in the header row at the top of the page (`#item-actions`), not under the form.
- Save enables when the name, stock, or notes are dirty. Otherwise it stays disabled. Wait for enabled. Do not click a disabled `#item-save`. Use `browser enabled`, not `attr disabled` (boolean attributes print blank either way).
- `#items-empty` stays in the DOM (`hidden only:block`) when rows exist. Assert row text or empty copy, not that the node is gone.
- `#item_name` debounces 300ms. `wait-enabled '#item-save'` is the signal, not a sleep.
- Stock plus/minus ids include the location uuid, not the name. Query sqlite first.
- Item names are unique and trimmed. Min length is 2. Save still enables for a one-character name. The server then shows `should be at least 2 character(s)` under the name and stays on `New item`.
- Typing at least two characters in the name of a new item shows `#item-suggestions` (same letters-in-order matching as the filter, best match first, so `vrfy hmr` suggests `Verify Hammer`). It has `Similar items already exist`, one `#item-suggestion-<id>` row per match, each with an `Open` link. Click `#item_name` before typing.
- New item has no delete button. Delete is edit-only. See [Delete](./delete.md).
- Unsaved stock does not block delete later. The modal totals come from saved stock.
- Filter `#location` is the location select on the items list. It is not the location editor `#location_name`.
- `#new-item` exists only on `#items-page`. From Locations, run `goto /item` or click `#nav-items` first.
