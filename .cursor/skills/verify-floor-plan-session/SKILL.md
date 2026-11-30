---
name: verify-floor-plan-session
description: Model-check what happens when several people edit the Pinventory floor plan at once: undo and redo, renaming floors, unplacing locations, deleting and re-creating the whole plan, the "deleted the floor plan" banner with Restore, locations deleted elsewhere, and making, adding, removing, reordering, and selecting floors, using TLA+ models whose guard settings are read from the code. Use when a change touches FloorPlanLive (undo, redo, push_undo_snapshot, history_entry, pop_failed_undo, rename_floor, unplace_location, add_floor, remove_floor, reorder_floors, select_floor, handle_params, apply_remote_change, drop_stale_history, deleted_in_use, track_deletions, still_deleted?, restore_deleted, the delete-plan confirm), LocationsLive add_floor_plan, or FloorPlans (create_floor_plan, add_floor, delete_floor, reorder_floors, restore_plan_geometry, restore_deleted, restore_placement, delete_floor_plan, plan_geometry_snapshot, the wall, impassable area, or placement writes, announce), the floors migration, or when running /verify-floor-plan-session.
---

# Verify floor plan session

Two TLA+ models check the floor plan with several people on it at once. `FloorPlanSession.tla` checks undo and redo, the plan delete, the deleted banner, and Restore. `FloorStructure.tla` checks the floor rows themselves: making the plan, adding, removing, reordering, and selecting floors. TLC, the TLA+ model checker, tries every order of the steps below within the bounds.

Every floor plan change is written as it happens and announced to the other pages with `{:floor_plan_changed, by}`. The notice carries no data. Each page refetches when it handles the notice, in `apply_remote_change/2`. A page handles one message at a time, so a user's event can run before a notice that is already on its way.

## Run it

From the repo root:

```bash
./.cursor/skills/verify-floor-plan-session/scripts/check-floor-plan-session
```

It needs Java 11 or newer, `perl`, and `curl`. It shares `tla2tools.jar` 1.7.4 in `~/.cache/pinventory/` with `verify-save-conflicts`, and downloads and checks it the same way. All four runs take about 2 minutes with `TLC_WORKERS=8`, almost all of it in `race`. Output and counterexamples go to `tmp/verify-floor-plan-session/`.

To check one rule of one run alone, ignoring the known findings list:

```bash
./.cursor/skills/verify-floor-plan-session/scripts/check-floor-plan-session --only prompt:UndoKeepsOthersChanges
```

There are four runs:

- `race`: `FloorPlanSession.tla`, and a user can act while a notice to their page is still on its way. This is how the code runs.
- `prompt`: `FloorPlanSession.tla`, and every notice is handled before the user's next event. This shows what the guards give when notices are on time, so a broken guard fails here even though `race` already fails. It leaves out `RestoreBringsBackAll` and `ConfirmOnlyWithPlan`, which break there too because the deleting page acts before the others catch up.
- `floors`, `floors-prompt`: `FloorStructure.tla`, with late and with on-time notices.

## What it checks

| Rule | Plain meaning | Harm when broken |
|---|---|---|
| `UndoKeepsOthersChanges` | Undo and redo never take back a change someone else made. | Someone's wall, area, or placement silently disappears, or a deleted plan comes back. |
| `RestoreBringsBackAll` | Restore after someone deletes the plan brings back everything the delete removed. | The restored plan is missing recent walls, and nobody can get them back. |
| `ConfirmOnlyWithPlan` | The delete-plan confirm shows only while the page shows a plan. | The page shows "Delete the whole floor plan?" under "Someone deleted the floor plan", and its Delete does nothing. |
| `BannerMatchesPlan` | Once a page has handled its notices, it shows the "deleted the floor plan" banner exactly when the plan is gone. | A Restore banner for a plan that is back, or no way to restore a deleted plan. |
| `UndoTakesBackOnlyItsStep` | Undo and redo change only what the step they take back changed. | Undoing a wall also undoes a floor rename made after it. |
| `HistoryMovesOnlyWithChanges` | The undo and redo stacks change only when the plan does. | A refused draw or an unplace of an unplaced location wipes Redo, or Undo needs an extra press that does nothing. |
| `RestoreNeverMerges` | Restore puts back the deleted plan only while there is no plan. | Restore pours the old plan's floors and walls into a plan someone made since. |
| `PageNeverCrashes` (session) | No floor plan step crashes the page. | The LiveView process dies and the user loses their undo history and open form. |
| `OneFloorPerPosition` | No two floors share a position, and making the plan twice gives one floor. | Two "Floor 1"s, or two plans' worth of first floors; the rail order is undefined. |
| `PlanKeepsAFloor` | Removing floors never leaves the plan with none. | The plan disappears without the plan-delete banner, and pages showing it crash or show nothing. |
| `PageNeverCrashes` (floors) | Selecting or reordering floors never crashes the page. | As above. |

## Read the result

- `PASS <run>: ...` lists every rule that held in every reachable state of that run.
- `FAIL <run>:<rule>` means a new break. Open the `.out` file it names. Its `State N:` lines are the steps.
- `KNOWN FINDING still present` is expected for the findings below. The check exits 0 when only those fail.
- `FIXED? <run>:<rule> now passes` means the model no longer finds that break. Confirm the fix with a test, then remove it from `KNOWN_FINDINGS` in the script and from Findings below. The check exits 1 until you do.
- `TOOL ERROR` means TLC did not finish. Read the `.out` file.

Read every result with the `/statechart` skill. It turns a violation into its shortest path in plain words. On a pass it draws how the session moves between states.

## Real bug or modeling error

The script prints `code facts` first. Each is a model constant read from `lib/pinventory_web/live/floor_plan_live.ex`, `lib/pinventory/floor_plans.ex`, or `priv/repo/migrations/` by a regex in the script. A regex that stops matching turns its fact FALSE.

| Constant | TRUE when the code has |
|---|---|
| `HistoryDropsOnRemoteChange` | `apply_remote_change/2` piping into `drop_stale_history(before.floors, floors)`, which clears `:undo_stack` and `:redo_stack` when `FloorPlans.plan_geometry_snapshot/1` of the old and new floors differ |
| `DeletionsFilterStillDeleted` | `track_deletions/2` keeping only entries for which `still_deleted?/2` holds |
| `RemoteDeleteClosesConfirm` | a function other than `mount/3` and the `cancel_delete_plan` handler setting `:delete_plan?` to false. FALSE today. When it turns TRUE, read that code and confirm it runs on a remote change that leaves no plan |
| `BannerDropsOnNewPlan` | a `still_deleted?/2` clause of its own for the `"plan"` entry. FALSE today |
| `RenameRecordsHistory` | the `rename_floor` path calling `push_undo_snapshot(`. FALSE today |
| `FailedWriteKeepsRedo` | `pop_failed_undo/1` putting back `redo_stack`. FALSE today |
| `UnplaceOnlyWhenPlaced` | `unplace_location` checking `already_unplaced` before it pushes history. FALSE today |
| `UnplaceToleratesNoFloor` | `unplace_location` not calling `get_floor!(`. FALSE today |
| `UndoSkipsDeletedLocations` | `FloorPlans.restore_plan_geometry/2` looking up `Location` before inserting placements. FALSE today |
| `RestoreSkipsDeletedLocations` | `FloorPlans.restore_placement` checking the location exists. TRUE today |
| `ParamsToleratesNoFloors` | `handle_params/3` with a clause for `floors: []`. FALSE today |
| `CreateAtomic`, `AddAtomic`, `RemoveAtomic` | `Repo.transaction` or `Repo.transact` in `FloorPlans.create_floor_plan/0`, `add_floor/1`, `delete_floor/2`. FALSE today |
| `PositionsUnique` | a migration with `unique_index(:floors, [:position])`. FALSE today |
| `SelectToleratesMissing` | `apply_selected_floor` not calling `get_floor!(`. FALSE today |
| `ReorderReadsInTx` | `reorder_floors/1` reading the floors with `Repo.all` inside its `Multi.run`. FALSE today |

When a rule fails:

1. A fact flipped, and the change meant to remove or move that guard. If the guard is gone, the failure is real. If it moved or was renamed, update its regex and rerun.
2. A fact flipped by accident, for example after a reformat. Fix the regex.
3. No fact changed, but a rule fails. The change altered behavior that the model describes as fixed. Find the action in the table below, compare it with the code, and update the model to match the code. Never loosen a rule to make it pass.

Replay a counterexample against the real code before calling it a bug. A LiveView test can hold a page's notice by suspending that page's process (`:sys.suspend(view.pid)`) while another page writes, or by writing a row with `Repo.insert!` and sending `{:floor_plan_changed, nil}` to the page afterwards.

## Where the models come from

### FloorPlanSession.tla

The plan is abstract: whether it exists, and which elements it has. An element stands for a wall, an impassable area, or a location placement. Undo snapshots and restores all three the same way, in `FloorPlans.plan_geometry_snapshot/1` and `restore_plan_geometry/2`.

| Model action | Code |
|---|---|
| `Open`, `Close` | `mount/3`, which needs a plan and otherwise navigates to `/locations`; navigating away |
| `Draw`, `Erase` | `handle_event` for `wall_drawn`, `impassable_placed`, `polygon_placed` (`place_polygon/3`), `wall_erased`, `impassable_erased`: `push_undo_snapshot/1` of the page's `@floors`, the `FloorPlans` write, then `refresh_selected_floor/2`, which reloads every floor. On a failed write, `pop_failed_undo/1` |
| `Undo`, `Redo` | `handle_event("undo")`, `handle_event("redo")`: `history_entry/2` of `@floors` onto the other stack, then `FloorPlans.restore_plan_geometry/2`, which writes the snapshot over the whole plan and creates it if it is gone |
| `OpenConfirm`, `CancelConfirm` | `open_delete_plan`, `cancel_delete_plan`. The Delete plan button shows only while `@floors != []` |
| `ConfirmDelete` | `confirm_delete_plan`: `FloorPlans.delete_floor_plan/1`, then navigating to `/locations`. With no plan it returns `{:error, :not_found}` and the page stays |
| `Notice` | `handle_info({:floor_plan_changed, by})`: `apply_remote_change/2` with `deleted_in_use/3`, `track_deletions/2`, `drop_stale_history/3` |
| `Restore` | `restore_deleted`: `FloorPlans.restore_deleted/2`, which puts back missing floors from the banner's snapshot and leaves existing floors alone |
| `Dismiss` | `dismiss_deleted`, which navigates away ("Leave") when there is no plan |
| `FailedWrite` | a draw the changeset refuses: `pop_failed_undo/1`, which drops the pushed entry and does not put back the redo stack |
| `Unplace` | `unplace_location`: `get_floor!/1` of the selected floor, `push_undo_snapshot/1` whether or not the location was placed, then `FloorPlans.unplace_location/2` |
| `Rename` | `rename_floor`: `FloorPlans.rename_floor/2`, with no undo entry. The model's `name` stands for the floor names, which undo snapshots and restores |
| `Navigate` | `handle_params/3` for the floor rail and the browser's Back and Forward, which reads `first.id` of `@floors` |
| `CreatePlan` | `FloorPlans.create_floor_plan/0` from `/locations` while pages show the deleted banner |
| `DeleteLocation` | `Locations.delete_location/2` from another page, which cascades to its placements. Undo and redo of that placement then hit `Repo.insert!/1` with a missing location |

Each snapshot holds the elements, the floor names, and a plan generation `gen`, so Restore into a plan made since is visible.

Each `FloorPlans` write is one step and notifies every other open page (`announce/2` uses `broadcast_from`). Ghost variables exist only for checking: `writes` bounds the state space, `removed` is what the last plan delete removed, each page's `expect` is the plan as that page's own history last left it, and `bad` records which rule a step broke. Undo and redo break `UndoKeepsOthersChanges` when the plan is gone or when they change an element that is not as `expect` has it.

### FloorStructure.tla

A floor is an id and a position. Each `Repo` call is one step; SQLite runs each statement in its own transaction unless the code wraps several.

| Model action | Code |
|---|---|
| `MakerCheck`, `MakerInsert` | `LocationsLive` `add_floor_plan` calling `FloorPlans.create_floor_plan/0`: `floor_plan_exists?/0`, then `Repo.insert/1` at position 0 |
| `Open`, `Close`, `Notice` | `FloorPlanLive` `mount/3`, leaving, `apply_remote_change/2` (refetch `@floors`) |
| `AddRead`, `AddInsert` | `add_floor` calling `FloorPlans.add_floor/1`: `max(position)`, then insert at max + 1 |
| `RemoveCount`, `RemoveDelete` | `remove_floor` calling `FloorPlans.delete_floor/2`: `Repo.aggregate(:count)`, refuse at 1, then `Repo.delete/2` |
| `Select` | `select_floor` and `apply_selected_floor`: `get_floor!/1` of an id from the page's `@floors` |
| `ReorderRead`, `ReorderWrite` | `FloorPlans.reorder_floors/1`: `Repo.all(Floor)` outside the `Multi`, then `Repo.update!/1` per floor inside it |

## Bounds and assumptions

- `FloorPlanSession`: three pages, two elements (one of them a placement), two floor names, at most two plan generations, each element drawn at most once. Pages are interchangeable, and so are elements. Three pages let one delete the plan while a second restores it and a third watches.
- Undo and redo hold one entry each, not `FloorPlans.undo_limit/0` (50). One is enough for every break found. Deeper stacks only lengthen the paths.
- At most 4 committed writes. Opens, notices, confirms, and failed writes are not limited.
- Notices to one page are handled in order, and several notices act as one: the page refetches the current plan either way.
- A wall or area write on a deleted plan fails without crashing the page. Unplace, Navigate, and Undo or Redo of a dead placement crash as the code does.
- `FloorStructure`: two floor plan pages, two `/locations` pages, four floor ids, each used once. Positions are what matters; names are left out.

## Not covered

- The floor rail's rename form and remove confirm (`editing_floor_id`, `removing_floor_id`), and the placing modes (`mode`, `placing_location_id`, `place_mode`). They are page-local forms with no shared state.
- The per-floor and per-location deletion banners other than the plan banner.
- `add_wall/2` merging collinear walls and `cut_wall_gap/4`: geometry, not ordering.
- The canvas and rail hooks in `assets/js/hooks/`. `verify-client-hooks` covers them.
- Anything beyond the bounds above.

## Findings

Each finding is in `KNOWN_FINDINGS` in the script, as `run:rule`.

- `race:UndoKeepsOthersChanges`. Page A draws a wall. Page B draws a wall. A presses Undo before A handles B's notice. `restore_plan_geometry/2` writes A's snapshot, which does not have B's wall, so B's wall is deleted. The same happens later when A draws while B's notice is on its way: `refresh_selected_floor/2` loads B's wall into A's `@floors`, so `drop_stale_history/3` sees no change when the notice lands, and A's next Undo deletes B's wall. Since 87c7528 (#7), narrowed by e99fd2a (#40).
- `race:RestoreBringsBackAll`. Page B draws a wall and deletes the plan before page A handles the first notice. A refetches once, finds no plan, and builds the banner's snapshot from its old `@floors`, without the wall. A presses Restore, and the plan comes back without B's wall. Since e99fd2a (#40).
- `race:ConfirmOnlyWithPlan`. Page A opens the delete confirm. Someone else deletes the plan. A shows the confirm under the deleted banner, and its Delete returns `{:error, :not_found}` and does nothing. Nothing clears `:delete_plan?` on a remote change. Since e99fd2a (#40).
- `prompt:UndoTakesBackOnlyItsStep` (and `race:`). A draws a wall, then renames a floor. `rename_floor` pushes no undo entry. A presses Undo: `restore_plan_geometry/2` writes the snapshot taken before the wall, which has the old floor name, so the rename is undone too.
- `prompt:HistoryMovesOnlyWithChanges` (and `race:`). A draws a wall and presses Undo, so Redo holds the wall. A's next draw is refused by the changeset. `push_undo_snapshot/1` had cleared the redo stack, and `pop_failed_undo/1` puts back only the undo entry, so Redo is gone though the plan did not change. `unplace_location` on a location that is not placed does the same: it pushes an entry and clears Redo for a no-op.
- `prompt:RestoreNeverMerges` and `prompt:BannerMatchesPlan` (and `race:`). B deletes the plan; A handles the notice and shows the banner. Someone presses "Create floor plan" on `/locations`. A handles that notice, but `still_deleted?/2` checks the old floor ids, which are still gone, so the banner stays. A presses Restore: `restore_deleted/2` inserts the old floors next to the new "Floor 1".
- `prompt:PageNeverCrashes`. B deletes the plan; A handles the notice and shows the banner with `@floors == []`. A clicks a floor link or presses Back: `handle_params/3` reads `first.id` of `[]` and the page crashes. In `race` the same rule also fails when A draws a placement and presses Undo, someone deletes that location, and A presses Redo: `restore_plan_geometry/2` calls `Repo.insert!/1` for a placement whose location is gone and raises a foreign key error. `drop_stale_history/3` does not clear history, because a location delete is not a plan geometry change. Also, `unplace_location` on a plan someone deleted calls `get_floor!/1` and raises.
- `floors:OneFloorPerPosition` (and `floors-prompt:`). Two `/locations` pages press "Create floor plan" together. Both run `floor_plan_exists?/0` and see no floors, then both insert "Floor 1" at position 0. Two pages pressing Add floor together do the same at max + 1. No unique index stops either.
- `floors:PlanKeepsAFloor` (and `floors-prompt:`). The plan has two floors. A removes floor 1 and B removes floor 2 at once. Both counts see 2, both deletes run, and the plan has no floors, with no plan-delete banner.
- `floors:PageNeverCrashes`. A removes a floor. B selects it before B handles the notice: `apply_selected_floor` calls `get_floor!/1` and raises. In `floors-prompt` the rule fails too: A's reorder reads the floors with `Repo.all/1` outside its `Multi`, B deletes a floor, and A's `Repo.update!/1` on it raises `Ecto.StaleEntryError`.

## Coverage

Sync commit: `f2154b6fd6e95309198b2a5aa338521208772306`

Move the sync commit forward only after you confirm, at the new commit, that the models and the code facts still describe the code below. The script lists covered files changed since the sync commit.

- `lib/pinventory_web/live/floor_plan_live.ex`: `mount/3`, `handle_params/3`, `handle_event/3` for `wall_drawn`, `wall_erased`, `impassable_placed`, `impassable_erased`, `polygon_placed`, `unplace_location`, `rename_floor`, `add_floor`, `remove_floor`, `reorder_floors`, `select_floor`, `undo`, `redo`, `open_delete_plan`, `cancel_delete_plan`, `confirm_delete_plan`, `restore_deleted`, `dismiss_deleted`, `handle_info/2` for `:floor_plan_changed`, `place_polygon/3`, `apply_selected_floor`, `push_undo_snapshot/1`, `history_entry/2`, `pop_failed_undo/1`, `trim_stack/1`, `refresh_selected_floor/2`, `apply_remote_change/2`, `deleted_in_use/3`, `track_deletions/2`, `still_deleted?/2`, `drop_deletion/2`, `restore_deleted/2`, `drop_stale_history/3`
- `lib/pinventory_web/live/locations_live.ex`: `handle_event/3` for `add_floor_plan`
- `lib/pinventory/floor_plans.ex`: `create_floor_plan/0`, `add_floor/1`, `rename_floor/2`, `reorder_floors/1`, `delete_floor/2`, `add_wall/2`, `remove_wall/2`, `add_impassable_area/2`, `remove_impassable_area/2`, `place_location/3`, `unplace_location/2`, `delete_floor_plan/1`, `plan_geometry_snapshot/1`, `restore_plan_geometry/2`, `restore_deleted/2`, `restore_placement`, `announce/2`
- `priv/repo/migrations/`: the `floors` table and its indexes
