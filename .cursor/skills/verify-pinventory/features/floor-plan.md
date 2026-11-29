# Floor plan

Optional multi-floor editor for drawing walls, cutting gaps, and marking location **areas** and unlabeled **impassable** polygons. Absence of a floor plan means the feature is off.

## Sub-features

- `floor-plan-add` creates the plan from `#floor-plan-add` on `/locations`.
- `floor-plan-browse` shows a three-pane locations page when a plan exists: list `#locations-list-pane`, browse canvas `#locations-floor-canvas` (`data-mode=browse`), floor rail `#locations-floor-rail`. Edit is `#floor-plan-edit`. There is no `#floor-plan-preview`.
- `floor-plan-list-hover` highlights the matching polygon: hover a placed row and `#placement-group-<id>` gains `.is-list-hover`. Hovering a polygon gives its row `.is-canvas-hover`. Both stay through live updates of the list. Hover does **not** switch floors.
- `floor-plan-edit` opens `/locations/floor-plan` (`#floor-plan-page`) in a wide `Layouts.app` content column.
- `floor-plan-layout` is a three-pane workspace: `#floor-plan-sidebar` (~17rem) + `#floor-plan-canvas` (`flex-1`, `h-[calc(100vh-12rem)]`) + `#floor-rail` (`lg:w-80`). Undo/redo live in sidebar `#floor-plan-history`.
- `floor-plan-walls` draws segments from `#tool-wall`. **Click once** for the start (snap), **click again** for the end to commit; a draft line follows the cursor between clicks. Escape cancels the pending start. Endpoints snap to wall vertices/segments **and** location polygon vertices/edges; a snap dot shows while snapping. Hold **Ctrl/Meta** to place at raw coords (no snap). A second click within the snap radius of the pending start reuses that endpoint (no near-duplicate stub). A new wall that continues an existing one in a straight line from a shared endpoint merges into it, so the wall row count does not grow. Center-clicking the canvas twice does not draw.
- `floor-plan-gap` cuts a hole in a wall with `#tool-gap` (“Cut gap”). Click two points on one wall (`wall_gapped`). Remainders stay as wall rows. Escape cancels the pin. Ctrl/Meta still snaps along the wall. Draw wall / Erase / Gap / Impassable all clear place mode.
- `floor-plan-erase` deletes a wall segment with `#tool-erase` (click the segment hit target). Wall erase does not delete impassable polygons.
- `floor-plan-impassable` draws unlabeled hatched polygons with `#tool-impassable` (`Draw area`) and deletes them with `#tool-impassable-erase`. Impassable is a sidebar category between Walls and Locations (`#floor-plan-impassable-tools`). Draw works like a new location polygon (click vertices; close near first, double-click, Enter, or `#polygon-finish` Done; Escape cancels). Snap matches place (walls + placement verts/edges); impassable polygons also expose `data-snap-edge` / `data-snap-vertex`. Impassable erase does not delete walls. Undo restores them. The locations browse canvas paints the same hatch.
- `floor-plan-floors` adds, renames, and removes floors via `#floor-rail` / `#floor-add` / `#floor-tab-<id>`. Add makes `Floor <n>`, opens it, and lists it first in the rail (the first floor is `Floor 1`). Rename: `#floor-edit-<id>` shows the input `#floor-name-<id>` in `#floor-rename-form-<id>`, then `#floor-save-<id>` or `#floor-edit-cancel-<id>`. Remove is two steps: `#floor-remove-<id>` then `#floor-remove-confirm-button-<id>` or `#floor-remove-cancel-<id>`, and undo restores the floor. There is no `#floor-tabs` or `#floor-rename-row`. Keep at least one floor; remove is disabled for the last floor. Drag `#floor-drag-<id>` reorders.
- `floor-plan-place` selects an unplaced location row in `#placeable-locations` as the drawing tool (`mode=place` for that id; no `#tool-place`). Unplaced rows show an **Open** badge. Click vertices; finish by closing near the first point, **double-click**, or `#polygon-finish` Done, which stays `hidden` until the third point. Escape cancels the draft. Uses the same bidirectional snap helpers as walls. Hold **Ctrl/Meta** to skip snap. Clicks within the snap radius of an already-placed draft corner reuse that vertex (no stacked near-duplicates); closing near the first point still finishes the polygon.
- `floor-plan-placed` on this floor replaces the place button with a disabled **Here** div (`#place-location-<id>[aria-disabled]`) plus `#unplace-location-<id>`. Extend (`data-place-mode=extend`) is not reachable from the UI. Placement is one floor per location; drawing again on another floor does not move it (`already_placed`). Other-floor rows switch to that floor instead of placing.
- `floor-plan-unplace` removes a placement from the location row (`#unplace-location-<id>`).
- `floor-plan-undo-redo` uses `#history-undo` / `#history-redo` in the sidebar and Ctrl/Meta+Z, Ctrl/Meta+Shift+Z, Ctrl/Meta+Y.
- `floor-plan-list-badges` shows floor name (`#location-<id>-floor`) or `Not on plan` (`#location-<id>-not-on-plan`) on location rows when a plan exists.
- `floor-plan-delete` removes the whole plan via `#floor-plan-delete` then `#floor-plan-delete-confirm-button`; locations remain.
- `floor-plan-live` shows other people's changes without a reload. Any write to the plan or its locations, from another tab or from MCP (`rename_location`), redraws walls, areas, the floor rail, and the location list. An in-progress wall or area draft survives the update. Deleting something another viewer is using shows them `#deletion-<id>` with `<who> deleted <name>.` and `#deletion-restore-<id>` / `#deletion-dismiss-<id>`. That covers the floor they are on, renaming, or about to remove (id is the floor id; they move to the first floor meanwhile), a location they are drawing or just placed (id is the location id; `removed <name> from the floor plan.` when only the placement went), and the whole plan (id `plan`; the workspace hides and dismiss reads `Leave` and goes to `/locations`). Restore puts it back with its walls, areas, and placements, returns the viewer to that floor, rename form, or drawing, and every other viewer sees it come back. Placements that were placed again or deleted since stay off with an info flash. Drawing a location someone else placed stops with `Someone else placed the location you were drawing.` Undo and redo clear with `Someone else changed the floor plan, so undo history was cleared.` when another person's change touched geometry; a location rename keeps them.
- Your own floor-plan actions are silent (no info flash); navigation and UI updates are the feedback. Only other people's changes flash.

## How to get to it (user POV)

- Open `/locations`.
- With no plan, choose `Add Floor Plan`.
- With a plan, choose `Edit floor plan`.
- Editor path is `/locations/floor-plan`.

## Driving it with verify-pinventory

Preconditions:

- Doctor is green. `browser login` succeeded.
- Inventory may already have locations from the Locations recipe.

- **Add plan.** Run `verify-pinventory browser goto /locations`. Wait for `#locations-page`. Click `#floor-plan-add`. Wait for `#floor-plan-page`. `#floor-plan-sidebar`, `#floor-plan-canvas`, `#floor-rail`, and `#tool-gap` are present. `#floor-plan-preview` and `#floor-tabs` are absent.
- **Draw wall.** Click `#tool-wall`. Run two `browser click-at '#floor-plan-canvas [data-floor-plan-svg]' <x> <y>` at **distinct** CSS-pixel offsets (for example `150 220` then `480 220`). Keep y below the Reset view overlay. Wait with `browser wait-attached '[data-wall-id]'` (not `wait`; SVG hit targets are not “visible”). Sqlite has a `walls` row.
- **Cut gap.** Click `#tool-gap`. Run `browser click-box '[data-wall-id]' 0.3 0.5` then `0.7 0.5`. The cut wall becomes two remainder rows with a gap between them, so the sqlite wall count goes up by one. Undo and redo move it back and forth.
- **Draw impassable.** Click `#tool-impassable`. Three or more `click-at` points on the SVG, then `#polygon-finish`. Wait-attached `[data-impassable-id]`. A hatched unlabeled polygon appears.
- **Place area.** Create a location first if needed. Click `#place-location-<id>` (Open badge). That selects place mode: `browser attr '#floor-plan-canvas' data-mode` prints `place` and `data-place-mode` prints `new`. Three `click-at` points, then `#polygon-finish`. Wait-attached `#placement-group-<id>`. The row shows **Here** and `#unplace-location-<id>`.
- **Undo/redo.** Click `#history-undo` / `#history-redo`. Sqlite `select count(*) from location_placements;` follows.
- **Add floor.** Click `#floor-add`. A second rail item appears first and that floor opens. Sqlite `floors` has two names. A location placed on the other floor shows a floor badge and `#place-location-<id>` has `title` `Go to <floor name>`.
- **Rename and remove floor.** Click `#floor-edit-<id>`, fill `#floor-name-<id>` with `Upstairs`, click `#floor-save-<id>`. Sqlite shows the new name. Click `#floor-remove-<id>`, then `#floor-remove-confirm-button-<id>`. Sqlite `floors` count drops by one. `#history-undo` brings the floor back.
- **List badges + highlight.** Run `verify-pinventory browser goto /locations`. Wait for `#locations-workspace` and `#locations-floor-canvas`. Placed rows show `#location-<id>-floor`. Unplaced rows show `#location-<id>-not-on-plan` with `Not on plan`. Hover `#location-<id>`; `#placement-group-<id>` class includes `is-list-hover`. Rename that location with `mcp` `rename_location`; the row shows the new name and the class still includes `is-list-hover`. Hover `#placement-group-<id>`; `#location-<id>` class includes `is-canvas-hover`. Floor tabs are `#locations-floor-tab-<id>`. Clicking one changes the path to `/locations/<floor-id>`. Clicking a polygon (`click-box '#placement-group-<id>' 0.5 0.5`) opens `/location/<id>`.
- **Delete plan.** Open the editor (`#floor-plan-edit`). Click `#floor-plan-delete`, then `#floor-plan-delete-confirm-button`. Wait for `#locations-page` and `#floor-plan-add`. Locations still list. Sqlite `floors` count is 0.
- **Two viewers.** Open the editor in tab 1, then run `PINVENTORY_TAB=2 verify-pinventory browser goto /locations/floor-plan` and wait for `#floor-plan-page`. Draw a wall in tab 1. In tab 2, `browser wait-attached '[data-wall-id]'` passes with no reload. Draw a wall in tab 2. Tab 1's `browser enabled '#history-undo'` prints `disabled`, and `#flash-info` has the undo-cleared text. Start a wall in tab 1 with one `click-at`, draw a full wall in tab 2, then finish tab 1's wall with a second `click-at`. Sqlite `walls` has both. Switch tab 1 to a second floor, draw a wall there, and remove that floor in tab 2. Tab 1 waits for `#deletion-<floor-id>` and `#floor-svg-<first-floor-id>`. Click `#deletion-restore-<floor-id>`; tab 1 waits-attached `#floor-svg-<floor-id> [data-wall-id]` and sqlite `walls` has that floor's row again. Rename a location with MCP `rename_location`; tab 1's `#place-location-<id>` text changes. Delete the plan in tab 2. Tab 1 waits for `#deletion-plan`, `#floor-plan-workspace` is missing, and sqlite `floors` is 0. Click `#deletion-restore-plan`; the floor, wall, and placement counts match what they were. Delete it again in tab 2 and click `#deletion-dismiss-plan` (`Leave`) in tab 1; it waits for `#locations-page`.
- **Proof.** Screenshot `floor-plan/editor.png` and `floor-plan/list.png`. Run `verify-pinventory sqlite "select name from floors;"`.

## Gotchas

- Paths canonicalize once a plan exists: `/locations` becomes `/locations/<floor-id>` and `/locations/floor-plan` becomes `/locations/floor-plan/<floor-id>`. Do not assert the bare path.
- `click-at` offsets are relative to the SVG box (about 600×521 CSS px in the default window). A point outside it, such as y=600, fails with `intercepts pointer events`. Run `browser box '#floor-plan-canvas'` to check.
- The plan is optional (any floors ⇒ feature on). Deleting it does not delete locations.
- Placement is one floor per location. The UI does not move a polygon by redrawing on another floor.
- Coordinates are unbounded world floats. Walls are rows (`x1,y1,x2,y2`); placements and impassable areas store `points` JSON (≥3 `{x,y}`). Impassable areas are not locations and have no names.
- Paint order is impassable under locations under walls. Impassable fill is a muted hatch, not `.placement-area` primary.
- Keep at least one floor; last-floor remove is disabled.
- Editor canvas should be wide and tall (`flex-1` beside the sidebar, `h-[calc(100vh-12rem)]`). List browse canvas is the same height beside the list, not a compact top preview.
- There is no separate Place area palette button; unplaced location rows are the place tool. The picker badge is **Open**, not `Not on plan` (`Not on plan` is list-only).
- SVG exposes `data-snap-vertex` / `data-snap-edge` on placement and impassable geometry so the hook can snap walls and polygons both ways.
- Ctrl/Meta bypasses snap for wall and location placement (raw canvas coords); draft-corner dedupe still uses the shared snap radius at commit time.
- `browser click` on `#floor-plan-canvas` hits the center twice and draws nothing. Use `click-at` on the SVG, then `click-box` on existing `[data-wall-id]` / `[data-impassable-id]`.
- Extra chrome (not required for the recipes above): `#floor-plan-zoom-reset`, wheel zoom, Space/middle-drag pan, Shift 22.5° angle snap, floor-rail drag.
