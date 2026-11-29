---
name: verify-save-conflicts
description: Model-check what happens when people and the MCP agent tools save, reload, and delete the same Pinventory record at once on the item, location, and naming convention edit pages, and what the browser side of every edit page shows (the leave-page warning, focused fields after someone else saves, the version-history panel, and name suggestions), using TLA+ models whose guard settings are read from the code. Use when a change touches Items.update_item, the Item section comparison, change_stock, move_stock, delete_item, Locations.update, Locations.delete, NamingConvention.save, DraftStock, an edit page's save, reconcile, keep_my_edits, load_latest, live-notice, stale handling, dirty?, sync_dirty, assign_dirty, select_suggestion, name_focus, name_blur, hide_name_suggestions, compare_versions, set_diff_view, the history panel links, phx-patch-focused, assets/js/hooks/unsaved_changes.js, the MCP rename, notes, stock, or convention tools and their error replies, item_locations constraints, or the repo's transaction mode, or when running /verify-save-conflicts.
---

# Verify save conflicts

Three TLA+ models check that racing saves never lose a change, never refuse a save for no reason, never throw away someone's unsaved edits, and never crash a page, and that the browser never hides unsaved work or someone else's change. TLC, the TLA+ model checker, tries every order of the steps below within the bounds. Tests only cover the orders someone wrote down.

- `model/StockEdits.tla` checks an item's stock counts: the edit page, `change_stock`, `move_stock` and their error replies, and item and location deletes. This is the `stock` run.
- `model/SectionSaves.tla` checks the save, reconcile, and warning logic that every edit page shares. It runs four times:
  - `item`: `EditItemLive` with its name and stock sections, MCP `rename_item`, and `change_stock` and `move_stock` as one-step stock writes.
  - `notes`: the same page with its notes and stock sections, and MCP `edit_notes`. Notes is edited, checked, and reconciled by the same code as the name, but its MCP tool checks the agent's read and `rename_item` does not. All three sections in one run is too big to check.
  - `location`: `LocationLive` with its name, and MCP `rename_location`.
  - `convention`: `NamingConventionLive` with its text, and MCP `edit_naming_convention`.

- `model/EditPageClient.tla` checks what the browser and the server each believe on one page. Its runs are named `REGION-PAGE`, with PAGE one of `item`, `location`, `locations` (the new-location form), and `convention`:
  - `guard-*`: the `UnsavedChanges` hook and the `dirty?` assign that feeds it, against what the user typed.
  - `focus-item`, `focus-location`, `focus-convention`: the text in a focused field after someone else saves.
  - `panel-item`, `panel-convention`: the version-history panel's events.
  - `suggest-item`: the name suggestions and their hide timer.

The floor plan is not covered. It has no save step to conflict: each change there is written as it happens and shown live, which is a different design.

## Run it

From the repo root:

```bash
./.cursor/skills/verify-save-conflicts/scripts/check-save-conflicts
```

It needs Java 11 or newer, `perl`, and `curl`. The first run downloads `tla2tools.jar` 1.7.4 to `~/.cache/pinventory/` and checks its sha256. Use a full release here. The v1.8.0 tag is a pre-release that upstream's nightly build re-uploads, so its hash changes. Set `TLA2TOOLS_JAR` to use another copy. All runs take about 65 seconds on 8 cores. `TLC_WORKERS=2` limits the cores it uses.

To check one property of one run alone, ignoring the known findings list:

```bash
./.cursor/skills/verify-save-conflicts/scripts/check-save-conflicts --only location:WarningsMatchSaved
```

Output and counterexamples go to `tmp/verify-save-conflicts/`, one `.out` file per run.

## What it checks

`SectionSaves.tla`, in the `item`, `notes`, `location`, and `convention` runs:

| Property | Plain meaning | Harm when broken |
|---|---|---|
| `NoLostUpdate` | No save overwrites a saved value its writer never saw. | Someone's rename, notes, or convention edit silently disappears. |
| `NoFalseConflict` | A save is refused only when a section it edits changed, or the record is gone. | A quantity save is refused after someone else's rename, or a change that was undone still blocks the save. |
| `UnsavedEditsSurvive` | Someone else's save never replaces edits the user has not saved. | The user's typing vanishes without a warning. |
| `WarningsMatchSaved` | After a notice or a stale save, a section warns exactly when it has unsaved edits and someone else's save changed it. | A warning about a change that no longer exists, with Save disabled, or a conflict with no warning. |
| `PagesNeverCrash` | No race crashes a page, including a stale save on a deleted record and two people deleting the same record. | The page dies and the user loses their place. |

`PagesNeverCrash` also covers a double click on "Keep my edits" or "Load their version".

`StockEdits.tla`, in the `stock` run:

| Property | Plain meaning | Harm when broken |
|---|---|---|
| `NoLostUpdate` | No save overwrites a change its writer never saw. | Someone's stock or name change silently disappears. |
| `StockNeverNegative` | No stored count is below 0. | Impossible counts in lists and totals. |
| `AgentNeverStoresOverMax` | `change_stock` and `move_stock` never store a count above 1,000,000. | The agent writes counts the UI refuses to accept. |
| `EditPageNeverStoresOverMax` | An edit-page save never stores a count above 1,000,000. | Same, from the browser. |
| `MoveKeepsTotal` | `move_stock` never changes the item's total. | A move creates or destroys stock. |
| `LocationDeleteKeepsStock` | Deleting a location never throws stock away. | Stock vanishes with the location. |
| `StaleSaveNeverCrashes` | A save that loses a race never crashes the edit page. | The page dies and the user loses their unsaved edits. |
| `UnsavedStockSurvives` | Someone else's save, seen live or after a stale save, never replaces stock the user is still editing. | The user's unsaved counts vanish without a warning. |
| `AgentCallsNeverCrash` | A refused `change_stock` or `move_stock` always answers with its error. | The agent gets an internal error instead of "below zero: Shelf has 0", and cannot tell what happened. |

`EditPageClient.tla`:

| Property | Runs | Plain meaning | Harm when broken |
|---|---|---|---|
| `GuardMatchesUnsaved` | `guard-*` | While the user is on the page, the leave warning is armed exactly when they have unsaved input. | Unsaved work is lost on a link click or tab close with no warning. |
| `LeavingWithUnsavedWarns` | `guard-*` | Leaving with unsaved input (a link, closing the tab, Back, picking a name suggestion) always asks first. | Same. |
| `BrowserShowsServerText` | `focus-*` | Once the user is out of a field, it shows the server's value. | The field shows old text after someone else's save, with no warning. |
| `SaveNeverHidesOthersChange` | `focus-*` | No save replaces someone else's saved value with text typed on top of an older one. | Someone's rename or convention edit is silently overwritten, though the save's stale check passed. |
| `PageNeverCrashes` | `panel-*` | No order of history-panel events crashes the page. | The page dies and unsaved edits are lost. |
| `SuggestionsShowWhileFocused` | `suggest-item` | Once every event is handled, a focused name field shows its suggestions. | Suggestions vanish while the user is typing a name. |

## Read the result

- `PASS <run>: ...` lists every property that held in every reachable state of that run.
- `FAIL <run>:<property>` means a new break. Open the `.out` file it names. Its `State N:` lines are the steps, and the variables under each step show what changed.
- `KNOWN FINDING still present` is expected for the findings below. The check exits 0 when only those fail.
- `FIXED? <run>:<property> now passes` means the model no longer finds that break. Confirm the fix in the code with a test, since a code fact can flip without the bug being gone. Then remove it from `KNOWN_FINDINGS` in the script and from Findings below. The check exits 1 until you do.
- `TOOL ERROR` means TLC did not finish. Read the `.out` file. It is usually a model syntax or type error.

Read every result with the `/statechart` skill. It turns a violation into its shortest path in plain words and shows which violations a change fixes. On a pass it draws how the system moves between states.

## Real bug or modeling error

The script prints `code facts` first, per run. Each is a model constant read from the code by one regex in `scripts/check-save-conflicts`. A regex that stops matching turns its fact FALSE, or turns a mode to `"none"`.

`SectionSaves.tla`:

| Constant | item | location | convention |
|---|---|---|---|
| `CheckMode` | `"value"` when `check_sections/3` compares `Item.changed_sections(base, current)` | `"value"` when `update/2` runs `check_name/2` first and it matches `%Location{name: ^name}` | `"revision"` when `save/3` rolls back on `newest.number != base` |
| `CheckOnlyEdited` | `edited_sections/2` lists stock only when it changed and a field only when the changeset changes it, and `check_sections/3` filters with `&(&1 in sections)` | TRUE, one section | TRUE, one section |
| `WritesOnlyEdited` | `Multi.update(:item, changeset)` with `changeset = change_item(item, attrs)`, and the stock fact `SyncOnlyChangedStock` | TRUE, one section | TRUE, one section |
| `ReconcileMode` | `"value"` when `reconcile/2` pipes into `Item.changed_sections(latest)` | `"value"` when `reconcile/2` tests `latest.name == location.name` | `"revision"` when `reconcile/2` tests `newest.number == socket.assigns.base.number` |
| `ReconcileKeepsDirty` | the stock fact `ReconcileKeepsEditedStock`, and `section_dirty?/2` for `:name` and `:notes` reading `name_dirty?` and `notes_dirty?` | `reconcile/2` reloading only when `not socket.assigns.name_dirty?`, and otherwise assigning `:latest` | `reconcile/2` assigning `:stale` when `socket.assigns.dirty?` |
| `ReconcileClearsWarning` | `reconcile/2` assigning `:conflicts` fresh each time | the `latest.name == location.name` branch assigning `:latest` to nil | FALSE: the unchanged branch returns the socket as it is |
| `StaleNilSafe` | the `{:error, :stale}` branch calling `reconcile(Items.get_item(...))`, with a `reconcile(socket, nil)` clause | the same with `Locations.get` | TRUE, never deleted |
| `DeleteToleratesMissing` | `Multi.delete(:item, item, stale_error_field: :id)` in `delete_item/2` | `Multi.delete(:location, location, stale_error_field: :id)` in `delete/2` | TRUE, never deleted |
| `CheckedAgentSections` | `item`: `{name}` when `rename_item` takes a `read_name`, else `{}`. `notes`: `{notes}` when `edit_notes` passes `%{item \| notes: read_notes}` to `Items.update_item/4`, so the check compares the agent's `read_notes`, not the copy the tool fetches | `{name}` when `rename_location` takes a `read_name`, else `{}` | `{text}` when `edit_naming_convention` passes the agent's `version` to `NamingConvention.save/3` |
| `DuplicateClickSafe` | TRUE unless `keep_my_edits` or `load_latest` assigns `:latest` to nil | FALSE when `load_latest` is `show_location(socket, socket.assigns.latest)`, which clears `:latest`, and `keep_my_edits` does the same | FALSE when `load_latest` is `show_version(socket, socket.assigns.stale)`; `keep_my_edits` assigns `:stale` to nil |

`CheckMode` and the `stock` fact `StockLock` also need `default_transaction_mode: :immediate` in `config/config.exs`, so the check and the write are one step.

`StockEdits.tla`:

| Constant | TRUE when the code has |
|---|---|
| `StockLock` | `stock: :item_locations` in `Item`'s section table, `:stock -> stock_changed?` in `edited_sections/2`, `save_item/4` starting its Multi with `check_sections/3`, which rejects the save when `Item.changed_sections/2` lists an edited section, and `default_transaction_mode: :immediate` so the read and the write are one step. A save that changes stock compares the stored stock with the stock it started from |
| `SyncOnlyChangedStock` | `if stock_changed?, do: sync_stock(...)` in `save_item/4`, so a name or notes save never writes back the stock it started from |
| `AgentReadsInTx` | `write_stock/4` calling `fetch_item_for_stock/1` inside `Repo.transact`, and `default_transaction_mode: :immediate` in `config/config.exs` |
| `ChangeStockChecksBelowZero` | `new < 0 -> {:error, {:below_zero, current}}` in `changed_count/3` |
| `ChangeStockChecksMax` | `new > DraftStock.max_quantity() -> {:error, :too_many}` in `changed_count/3` |
| `MoveStockChecksMax` | `to + quantity > DraftStock.max_quantity() -> {:error, :too_many}` in `moved_counts/4` |
| `MoveStockChecksEnough` | `quantity > from -> {:error, {:not_enough, from}}` in `moved_counts/4` |
| `QuantityMustBePositive` | `validate_number(:quantity, greater_than: 0, ...)` in `ItemLocation.changeset/2`, or the `quantity_must_be_positive` CHECK in the item_locations migration |
| `SaveChecksMax` | `less_than_or_equal_to: DraftStock.max_quantity()` in the same `validate_number(:quantity, ...)`, so `update_item/4` refuses any count above the max |
| `AdjustCapsAtMax` | `max_quantity` inside `DraftStock.put/3` |
| `LocationDeleteChecksStock` | the `:empty?` step calling `location_has_items?` in `Locations.delete/2` |
| `StaleReloadRaises` | `Items.get_item!(` anywhere in the `{:error, :stale} ->` branch of `EditItemLive`'s save handler. FALSE means the branch uses `Items.get_item/1`, and `reconcile/2` sends a deleted item's page to the items list |
| `ErrorNameNilSafe` | FALSE when `McpRouter.location_name/1` is `Locations.get(location_id).name` |
| `ReconcileKeepsEditedStock` | `Enum.split_with(&section_dirty?(socket.assigns, &1))` in `EditItemLive.reconcile/2` with only the clean sections passed to `load_section/3`, and `section_dirty?(assigns, :stock)` checking `stock_total_mode != :clean`. Edited stock keeps its draft and shows the warning |

`EditPageClient.tla`, read per page from the LiveView and `assets/js/hooks/unsaved_changes.js`. A run writes the constants it does not use as TRUE.

| Constant | TRUE when the code has |
|---|---|
| `HasInvalidInput`, `InvalidInputMarksDirty` | item only: quantity inputs, and `sync_dirty/1` reading `invalid_quantities`. FALSE today |
| `QueryLinks` | a `patch={` link in the page's LiveView: TRUE on item (`?note=`) and convention (`?version=`) |
| `SamePagePrompts` | `isLeavingPage` comparing `url.search` |
| `RearmAfterStay` | the hook clearing `allowNext` in `updated()` or on `page-loading-stop`. FALSE today |
| `BackWarns` | a `popstate` handler in the hook. FALSE today |
| `HasSuggestions`, `SuggestionWarns` | item only: `select_suggestion` not calling `assign_dirty(false)`. FALSE today |
| `PatchesFocusedField` | `phx-patch-focused` in the page's LiveView. FALSE on every page |
| `HistoryNilSafe` | a `nil` case in the `compare_versions` handler. FALSE on item and convention |
| `HideChecksRef` | `handle_info({:hide_name_suggestions, ref}, ...)`. FALSE today |

Some properties have two guards, so removing only one of them passes:

- `AgentNeverStoresOverMax` fails only when `SaveChecksMax` and `ChangeStockChecksMax` (or `MoveStockChecksMax`) are both FALSE.
- `EditPageNeverStoresOverMax` fails only when `SaveChecksMax` and `AdjustCapsAtMax` are both FALSE.
- `StockNeverNegative` fails only when `QuantityMustBePositive` and `ChangeStockChecksBelowZero` (or `MoveStockChecksEnough`) are both FALSE.

When a check fails, compare the facts with a run on `master`:

1. A fact flipped, and the change meant to remove or move that guard. If the guard is gone, the failure is real. Report the counterexample. If the guard moved or was renamed, update its regex and rerun.
2. A fact flipped by accident, for example after a reformat. Fix the regex so it matches the same guard.
3. No fact changed, but the property fails. The change altered behavior a model describes as fixed. Find the action in the tables below, compare it with the new code, and update the model to match the code. Never loosen a property to make it pass.

## Where SectionSaves comes from

A section's value is abstract, one of three interchangeable values. Three are the fewest that let a save overwrite someone else's change with a different value, and let a change be undone before another person saves. With two, a draft that differs from its base always equals any other change, so an overwrite can't be expressed.

| Model action | item | location | convention |
|---|---|---|---|
| `Open`, `Close` | `load_item/2`, `show_item/2`, navigating away | `handle_params/3`, `show_location/2` | `mount/3`, `show_version/2` |
| `Type` | `handle_event("validate")`, `set_quantity`, `adjust`, `restore_version` | `handle_event("validate")` | `handle_event("validate")`, `format`, `restore_version` |
| `Save` | `handle_event("save")` calling `Items.update_item/4` | `handle_event("save")` calling `Locations.update/2` | `handle_event("save")` calling `NamingConvention.save/3` |
| `Save` with a stale outcome | `put_drafts/3`, then `reconcile/2` with `Items.get_item/1` | `reconcile/2` with `Locations.get/1` | `put_text/3`, then `reconcile/2` with the newest version |
| `Notice` | `handle_info` for a `Pinventory.LiveEdits` `:saved` or `:deleted` notice | the same | the same, `:saved` only |
| `KeepMyEdits`, `LoadLatest` | `handle_event("keep_my_edits")`, `handle_event("load_latest")` for one section, from `socket.assigns.latest` | the same, from `socket.assigns.latest` | the same, from `socket.assigns.stale` |
| `Delete` | `handle_event("confirm_delete")` calling `Items.delete_item/2` | `handle_event("confirm_delete")` calling `Locations.delete/2` | none |
| `AgentRead`, `AgentWrite` | MCP `rename_item`: `Items.get_item/1`, then a name-only `update_item/4`. `edit_notes` is the same with the agent's `read_notes` as the base notes | MCP `rename_location`: `Locations.get/1`, then `Locations.update/3` | MCP `get_naming_convention`, then `edit_naming_convention` with its version |
| `AtomicWrite` | `change_stock/4`, `move_stock/5` through `write_stock/4` | none | none |

The Save button is disabled while a warning shows, but the server does not check, so the model lets a client save anyway. A save that edits nothing returns the base without writing, so the model leaves it out. Two ghost variables exist only for checking. `writes` counts committed writes, to bound the state space. `bad` records which properties a step broke.

## Where StockEdits comes from

Each action is one SQLite transaction. The repo runs immediate transactions, so a transaction holds the write lock from its first read, and one transaction is one atomic step.

| Model action | Code |
|---|---|
| `Open`, `Close` | `EditItemLive` `load_item/2`, `show_item/2`, navigating away |
| `Type` | `handle_event("set_quantity")` with `DraftStock.parse_quantity/1` |
| `Adjust` | `handle_event("adjust")` with `DraftStock.adjust/3` |
| `EditFields` | typing a new name or notes |
| `Save`, `Outcome`, `Commit` | `handle_event("save")` calling `Items.update_item/4`: `check_sections/3`, Multi.update, `sync_stock/3`, `validate_locations_exist/3`, `ItemLocation.changeset/2` |
| `Reconcile` | `reconcile/2`: compares the page's base item with the latest one by section value. Edited stock keeps its draft and shows the warning. Unedited stock reloads in place, which also clears a stock warning whose draft was typed back to the baseline. Stock changed back to the baseline clears the warning too |
| `Save` with a stale outcome | `reconcile/2` after `{:error, :stale}`, or the items list when the item is gone |
| `Notice` | `handle_info` for a `Pinventory.LiveEdits` `:saved` or `:deleted` notice, then `reconcile/2`, or the items list when the item is gone |
| `KeepMyEdits`, `LoadLatest` | `handle_event("keep_my_edits")`, `handle_event("load_latest")` with `"section" => "stock"`. Both use the item the last `reconcile/2` fetched, and neither touches name or notes edits |
| `ChangeStock`, `ChangeCounts` | `Items.change_stock/4`, `changed_count/3`, `write_stock/4` |
| `MoveStock`, `MoveCounts` | `Items.move_stock/5`, `moved_counts/4`, `write_stock/4` |
| `AgentRead` | only when `AgentReadsInTx` is FALSE: the read runs in its own transaction |
| `DeleteItem` | `Items.delete_item/2` with the `on_delete: :delete_all` cascade |
| `DeleteLocation` | `Locations.delete/2` with the cascade |

The MCP `rename_item` tool is a name-only `update_item/4` that reads the item in its own transaction first. Under `SyncOnlyChangedStock` it writes no stock, and otherwise it behaves like a page that opens, edits the name, and saves.

Two ghost variables exist only for checking. `writes` counts committed writes to the stock, to bound the state space. `bad` records which properties a step broke. A save breaks `NoLostUpdate` when it writes stock while the stored stock differs from the stock its writer started from, so a change that was undone before the save is not a lost update.

## Where EditPageClient comes from

The browser sends events in order on one socket, and the page's process handles them in order. The browser shows a server change only when its reply arrives.

| Model action | Code |
|---|---|
| `Edit` | `handle_event("validate")`, `set_quantity`, `adjust`, `save`: the page's `sync_dirty/1` and `assign_dirty/2`, which push `"unsaved-changes"` only when `dirty?` flips, and the hook's `updated()` calling `syncFromEl()`, which skips while `allowNext` is set |
| `Leave` | the hook's capture-phase click handler (`window.confirm`), its `beforeunload` handler, and the browser's Back, which has no handler |
| `QueryLink` | a `patch` link to the same page with a new query; on OK the hook sets `allowNext` and the page stays mounted |
| `Suggestion` | `select_suggestion`: `assign_dirty(false)`, then `push_navigate` |
| `Focus`, `Blur`, `Type` | the browser; typing sends `phx-change` with the field's whole text |
| `OtherSave`, `Notice` | someone else's save and the `Pinventory.LiveEdits` notice; `reconcile/2` reloads a clean field. LiveView's DOM patch skips a focused input unless it has `phx-patch-focused` |
| `Save` | a save whose stale check passes |
| `CliOpen`, `CliClose`, `CliCompare`, `Handle` | a history link (`?note=`, `?version=`), Escape, click-away, or Close (`JS.patch` back), the compare selects and diff view, and `handle_params/3`, `compare_versions`, `set_diff_view` on the server |
| `CliFocusName`, `CliBlurName`, `Fire`, `HandleName` | `phx-focus="name_focus"`, `phx-blur="name_blur"`, the `Process.send_after/3` timer, `handle_info(:hide_name_suggestions)`, and `cancel_hide_suggestions/1`, whose `Process.cancel_timer/1` cannot take back a message that already fired |

## Bounds and assumptions

`SectionSaves.tla`:

- Two edit pages and one MCP agent per run. Pages are interchangeable, and so are values.
- The `item` run models the name and stock sections, and `notes` the notes and stock sections. Notes uses the name's code on the page: the generic field clause in `edited_sections/2`, `notes_dirty?` in `section_dirty?/2`, and the `:notes` branch of `load_section/3`.
- The MCP agent's read is its earlier `list_items`, `list_locations`, or `get_naming_convention`, which it acts on later.
- A double click on a warning's button sends both clicks before the first reply arrives. LiveView adds `phx-click-loading` but does not disable the button.
- At most 2 committed writes in `item` and `notes` and 3 in `location` and `convention`, deletes included. Page opens, drafts, warnings, and refused saves are not limited. Two writes are enough for a change and its undo before a third person saves, and for a change followed by an overwrite. `item` at 3 writes takes 80 seconds and finds nothing more.
- A page counts a section as edited when its draft differs from its base. The item page's name is trimmed before the save compares it, so typing only trailing spaces looks edited on the page and unedited to the save. The model leaves that out.
- Notices can arrive at any time and in any order. The model lets a page reconcile at any moment, and does not track the PubSub message itself.
- Deletes compare nothing. Deleting is a confirmed action, so the model treats it as intended, not as a lost update. The other editor is sent to the list with a message.

`StockEdits.tla`:

- Two edit pages, one agent, one item, and two locations. Pages are interchangeable, and so are locations.
- `Max = 1` stands for 1,000,000. Counts range over 0 to 2, so one past the limit is reachable.
- At most 2 committed writes to the item. Page opens, drafts, stale banners, and failed saves are not limited.
- The agent may call `change_stock` with any add from -2 to 2 and any set from 0 to 2, and `move_stock` with any quantity from 1 to 2.
- Writes to other items are left out. Each save locks only its own item's row and stock.
- A save on a deleted item is stale, because `check_sections/3` finds no row. Without that check it is modeled as an error with no change.
- A refused count's error reply reads the location's name after the refused write's transaction ends, so a location delete can land in between.
- If `AgentReadsInTx` turns FALSE, the agent's write still goes through `check_sections/3`, which rejects a snapshot that no longer matches. If the transaction mode is no longer immediate, `StockLock` turns FALSE too, since the comparison and the write could be split. SQLite in WAL mode would reject some of those writes as busy instead, so the model is stricter than the database there.

`EditPageClient.tla`:

- One page and one user per run, plus someone else's saves in `focus-*` (at most 2). Three field values.
- `guard-*`: typed input is "none", "valid", or "invalid" (quantity text that is not a number). Saving or reverting is an edit back to "none". In `suggest-item`'s `Suggestion`, "typed" stands for stock and notes edits made before the user picked a suggested name.
- `panel-*`: at most 2 events on their way to the server. The panel opens only with versions to show, so `restore_version`'s index is always in range and is left out.
- `suggest-item`: at most 3 messages in the page's mailbox and 3 blurs.

## Not covered

- The floor plan. Its changes are written and shown live, with no save to conflict.
- `create_item/3`, `Locations.create/2`, `Locations.restore/2`, and audit events. The new-item page's leave warning is checked only through the item page's runs.
- Reference data that pages load once (`@locations` on the item page, the delete modal's totals). `verify-live-views` covers those.
- What a warning shows. The model checks whether a section warns, not the names, counts, or diff in it.
- "Also editing" presence, accounts, API tokens, and search.
- Anything beyond the bounds above.

## Findings

Each finding below is in `KNOWN_FINDINGS` in the script, as `run:property`.

- `convention:NoFalseConflict` and `convention:WarningsMatchSaved`. The naming convention checks version numbers, not text. Someone saves a change and then saves the old text back. A person who started before both saves is refused, and their page warns, although the saved text is the text they started from. This is the documented contract of `NamingConvention.save/3` and the MCP `edit_naming_convention` tool, which both take a version. Changing it changes that tool, so it stays a known finding.

- `item:NoLostUpdate` and `location:NoLostUpdate`. The agent lists items (or locations) and reads a name. Someone renames it on the page. The agent calls `rename_item` (or `rename_location`), which takes only the new name: the tool fetches the record and saves against that fetch, so the page's rename is overwritten without a conflict. `edit_notes` avoids this with `read_notes`.
- `location:PagesNeverCrash` and `convention:PagesNeverCrash`. Someone saves while the user has unsaved edits, so the page warns. The user double-clicks "Keep my edits". The first click calls `show_location/2` on `:latest` (convention: assigns `:stale` to nil), which clears it. The second click runs on `nil` and raises (`location_live.ex` `show_location/2`, `naming_convention_live.ex` `show_version/2`). The item page keeps `:latest`, so it holds.
- `stock:AgentCallsNeverCrash`. The agent calls `change_stock` with `add: -1` at a location holding 0. `Items.change_stock/4` returns `{:below_zero, 0}`. Before the reply is built, someone deletes that location (it has no stock, so `Locations.delete/2` allows it). `error_message/2` calls `location_name/1`, `Locations.get(id).name` on `nil`, and the tool call raises. `move_stock`'s `not_enough` reply does the same with the source location.
- `guard-item:GuardMatchesUnsaved` and `guard-item:LeavingWithUnsavedWarns`. The user types "3x" in a quantity. `put_typed_quantity/4` records it only in `@invalid_quantities`, which `sync_dirty/1` ignores, so `data-dirty` stays false and a link, tab close, or Back loses the text with no warning. With that fixed, the rule still fails another way: the user edits the notes and clicks a note-history link (`?note=N`, a patch). The hook asks "Leave this page?"; on OK it sets `allowNext` and clears its `dirty`, but the page stays mounted. `syncFromEl()` skips while `allowNext` is set, and `assign_dirty/2` pushes only when `dirty?` flips, so further edits, tab close, and leave links go unwarned until a save or revert.
- `guard-convention:GuardMatchesUnsaved`. The same `allowNext` path through the `?version=` history link.
- `guard-location:LeavingWithUnsavedWarns`, `guard-locations:LeavingWithUnsavedWarns`, `guard-convention:LeavingWithUnsavedWarns` (and `guard-item:`). The user edits and presses the browser's Back to another LiveView page. The hook has no `popstate` handler, and a live navigation fires no `beforeunload`, so the edits are lost with no warning. On the item page, picking a name suggestion does the same: `select_suggestion` calls `assign_dirty(false)` and then `push_navigate`, dropping typed stock and notes.
- `focus-item`, `focus-location`, `focus-convention`: `BrowserShowsServerText` and `SaveNeverHidesOthersChange`. The user clicks into the name (or notes, or the convention text) without typing. Someone else saves a new value. The notice reloads the clean field on the server, but LiveView does not patch a focused input without `phx-patch-focused`, so the browser keeps the old text. The user types one character: `phx-change` sends the old text plus the character, the server marks the field edited, and Save passes its stale check, because the server's base is the new value. The other person's change is overwritten, and the user never saw it.
- `panel-item:PageNeverCrashes` and `panel-convention:PageNeverCrashes`. The user opens the history panel, presses Escape (a `JS.patch` back), and changes a compare select before the patch's reply arrives. The server handles the patch, which clears `@note_history` (convention: `@history`), then `compare_versions` runs `%{history | ...}` on `nil` and raises. `set_diff_view` does the same.
- `suggest-item:SuggestionsShowWhileFocused`. The user leaves the name field and comes back within 200 ms. `name_blur` started a hide timer. The timer fires while `name_focus` is on its way, so `cancel_hide_suggestions/1` cannot take the message back, and `handle_info(:hide_name_suggestions)` does not check the ref, so it hides the suggestions while the field has focus.

## Coverage

Sync commit: `f2154b6fd6e95309198b2a5aa338521208772306`

Move the sync commit forward only after you confirm, at the new commit, that the models and the code facts still describe the code below. The script lists covered files changed since the sync commit.

- `lib/pinventory/items.ex`: `update_item/4`, `save_item/4`, `edited_sections/2`, `check_sections/3`, `change_stock/4`, `move_stock/5`, `changed_count/3`, `moved_counts/4`, `write_stock/4`, `fetch_item_for_stock/1`, `check_locations/1`, `delete_item/2`, `sync_stock/3`, `validate_locations_exist/3`, `normalize_desired_stock/1`, `unwrap_item_transaction/1`
- `lib/pinventory/items/item.ex`: the section table, `changed_sections/2`, `put_section/3`
- `lib/pinventory/items/draft_stock.ex`: `put/3`, `adjust/3`, `parse_quantity/1`, `max_quantity/0`
- `lib/pinventory/items/item_location.ex`: `changeset/2`
- `lib/pinventory/locations.ex`: `update/2`, `check_name/2`, `delete/2`, `unwrap_location_transaction/2`
- `lib/pinventory/naming_convention.ex`: `save/3`, `current/0`
- `lib/pinventory_web/live/edit_item_live.ex`: `handle_event/3` for `validate`, `save`, `adjust`, `set_quantity`, `keep_my_edits`, `load_latest`, `confirm_delete`, `name_focus`, `name_blur`, `select_suggestion`, `compare_versions`, `set_diff_view`, `handle_params/3`, `handle_info/2` for `Pinventory.LiveEdits` notices and `:hide_name_suggestions`, `reconcile/2`, `section_dirty?/2`, `load_section/3`, `show_item/2`, `assign_base/2`, `put_typed_quantity/4`, `sync_dirty/1`, `assign_dirty/2`, `cancel_hide_suggestions/1`, the name and notes inputs and the note-history links
- `lib/pinventory_web/live/location_live.ex`: `handle_event/3` for `validate`, `save`, `keep_my_edits`, `load_latest`, `confirm_delete`, `handle_info/2` for `Pinventory.LiveEdits` notices, `reconcile/2`, `show_location/2`, `sync_dirty/1`, `assign_dirty/2`, the name input
- `lib/pinventory_web/live/locations_live.ex`: the new-location form's `dirty?` and `assign_dirty/2`
- `assets/js/hooks/unsaved_changes.js`: the whole hook
- `lib/pinventory_web/live/naming_convention_live.ex`: `handle_event/3` for `validate`, `save`, `keep_my_edits`, `load_latest`, `compare_versions`, `set_diff_view`, `handle_params/3`, `handle_info/2` for `Pinventory.LiveEdits` notices, `reconcile/2`, `show_version/2`, `put_text/3`, `assign_dirty/2`, the textarea and the `?version=` link
- `lib/pinventory_web/mcp_router.ex`: the `change_stock`, `move_stock`, `rename_item`, `edit_notes`, `rename_location`, and `edit_naming_convention` tools, `error_message/2`, `location_name/1`
- `config/config.exs`: `default_transaction_mode`
- `priv/repo/migrations/20260223042150_create_locations_and_item_locations.exs`: the cascades and the quantity CHECK
