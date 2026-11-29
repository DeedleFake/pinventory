---
name: verify-client-hooks
description: Model-check Pinventory's browser-side state machines (FloorPlanCanvas Space panning and drawing drafts, FloorRailSort drag reordering, PlacementListHover and PlacementCanvasHover highlights, the convention page's .ScrollSync hook, Settings' ClipboardCopy hook, the theme script across tabs, and the service worker's caches), using a TLA+ model whose guard settings are read from the code. Use when a change touches assets/js/hooks/floor_plan_canvas.js, floor_rail_sort.js, placement_list_hover.js, the colocated .ScrollSync hook, assets/js/hooks/clipboard_copy.js, the theme script in root.html.heex, priv/static/sw.js, the floor rail markup, or the wall_gapped handler, or when running /verify-client-hooks.
---

# Verify client hooks

A TLA+ model checks the small state machines that live in the browser: what a LiveView hook remembers between events, and what happens to it when the server patches the page, the window loses focus, the hook is destroyed, or another tab changes something. TLC, the TLA+ model checker, tries every order of the steps below within the bounds.

## Run it

From the repo root:

```bash
./.cursor/skills/verify-client-hooks/scripts/check-client-hooks
```

It needs Java 11 or newer, `perl`, and `curl`. It shares `tla2tools.jar` 1.7.4 in `~/.cache/pinventory/` with `verify-save-conflicts`, and downloads and checks it the same way. All runs take about 10 seconds. Output and counterexamples go to `tmp/verify-client-hooks/`.

To check one rule of one run alone, ignoring the known findings list:

```bash
./.cursor/skills/verify-client-hooks/scripts/check-client-hooks --only rail:RailMatchesServer
```

There is one run per machine, picked by the model's `Region` constant:

- `pan`: `FloorPlanCanvas`'s `spaceHeld`, which turns a click into a pan.
- `draft`: `FloorPlanCanvas`'s extend draft (`draftPolygon`) when someone else edits the same location's polygon.
- `gap`: `FloorPlanCanvas`'s wall-gap draft (`draftGap`) when someone else erases the wall.
- `rail`: `FloorRailSort`'s drag order against the server's floor order.
- `hover`: the `.is-list-hover` highlight that `PlacementListHover` and `PlacementCanvasHover` add by hand.
- `scroll`: the `.ScrollSync` hook's scroll and input listeners on `/naming-convention`.
- `copy`: the `ClipboardCopy` hook's "Copied" state and reset timer in Settings.
- `theme`: the theme script in `root.html.heex`, with two tabs open.
- `sw`: `priv/static/sw.js` across a deploy that bumps `VERSION`.

## What it checks

| Rule | Run | Plain meaning | Harm when broken |
|---|---|---|---|
| `PanOnlyWhileSpaceDown` | `pan` | A click pans the canvas only while Space is down. | Clicks pan instead of drawing until Space is pressed again. |
| `NoSilentDraftLoss` | `draft`, `gap` | In-progress drawing is never thrown away or ignored without telling the user. | Clicked points or a gap cut vanish with no message. |
| `RailMatchesServer` | `rail` | With no drag and nothing in flight, the rail shows the server's floor order. | The rail shows an order the floors do not have until a reload. |
| `HighlightMatchesHover` | `hover` | While a list row is hovered, its placement on the canvas is highlighted. | The highlight goes out under the pointer and does not come back. |
| `NoListenerOutlivesHook` | `scroll` | No listener stays on elements that outlive the hook. | Listeners pile up on each remount. |
| `NothingRunsAfterDestroy` | `copy` | No timer or DOM write runs after `destroyed()`. | A timer and a write to a detached node. |
| `TabsAgreeWhenIdle` | `theme` | Once storage events are delivered, every tab shows the stored theme. | Tabs disagree on light or dark. |
| `NavigationAlwaysFresh` | `sw` | An online navigation is never answered from a cache. | Stale HTML carrying an old CSRF token. |
| `OldCachesGone` | `sw` | After the newest worker activates, only its cache is left. | Old caches fill storage. |

## Read the result

- `PASS <run>: ...` lists every rule that held in every reachable state of that run.
- `FAIL <run>:<rule>` means a new break. Open the `.out` file it names. Its `State N:` lines are the steps.
- `KNOWN FINDING still present` is expected for the findings below. The check exits 0 when only those fail.
- `FIXED? <run>:<rule> now passes` means the model no longer finds that break. Confirm the fix with a test, then remove it from `KNOWN_FINDINGS` in the script and from Findings below. The check exits 1 until you do.
- `TOOL ERROR` means TLC did not finish. Read the `.out` file.

Read every result with the `/statechart` skill. It turns a violation into its shortest path in plain words. The model's variables are `a`, `b`, `c`, and `d` in every run; each part of `model/ClientHooks.tla` says what they hold there.

## Real bug or modeling error

The script prints `code facts` first. Each is a model constant read from the code by a regex in the script.

| Constant | TRUE when the code has |
|---|---|
| `BlurClearsSpace` | a `blur` or `visibilitychange` listener in `floor_plan_canvas.js`. FALSE today |
| `DraftDropNotified` | a `pushEvent`, flash, notice, or alert in `syncFromEl`'s branch that clears drafts when `existingChanged`. FALSE today |
| `GapErrorShown` | a `put_flash` in the `wall_gapped` handler's `{:error, _}` branch. FALSE today |
| `PatchReordersRail` | rail rows keyed by `id={"floor-rail-item-#{floor.id}"}`, so a patch moves them to the server's order |
| `DragFollowsPatch` | an `updated()` in `floor_rail_sort.js`. FALSE today |
| `UpdateReapplies` | an `updated()` in `placement_list_hover.js` that calls `setListHover` or `setCanvasHover`. FALSE today |
| `ListenersInsideHook` | `convention-text` and `convention-preview` after `phx-hook=".ScrollSync"` and before the next hook, or a `removeEventListener("scroll"` in its `destroyed()` |
| `CopyChecksDestroyed` | a `this.destroyed` or `isConnected` check in `clipboard_copy.js`'s `copy()`. FALSE today |
| `StorageListener` | a `storage` listener for `phx:theme` that calls `setTheme` |
| `NavigateNetworkFirst` | `sw.js` answering `request.mode === "navigate"` with `fetch(request).catch(...)` |
| `ActivateDeletesOld` | `sw.js`'s `activate` deleting caches whose name is not `CACHE` |

When a rule fails:

1. A fact flipped, and the change meant to remove or move that guard. If the guard is gone, the failure is real. If it moved, update its regex and rerun.
2. A fact flipped by accident, for example after a reformat. Fix the regex.
3. No fact changed, but a rule fails. Compare the action in the table below with the code and update the model to match the code. Never loosen a rule to make it pass.

## Where the model comes from

| Run | Model step | Code |
|---|---|---|
| `pan` | keydown, keyup | `handleKeyDown` sets `spaceHeld` on Space; `handleKeyUp` clears it |
| `pan` | Alt-Tab while held | the window loses focus, so the keyup goes to another window |
| `draft` | start, finish | a click in place mode with `data-place-mode="extend"`; Enter, Finish, or Escape |
| `draft` | remote edit | another page saves the location's polygon; the patch changes `data-existing-points` and `syncFromEl` calls `clearPolygonDraft()` |
| `gap` | pin, finish | `pinGapAt`, then the second click pushes `wall_gapped`; `FloorPlans.cut_wall_gap/4` returns `{:error, _}` for a missing wall and the handler returns the socket unchanged |
| `gap` | someone erases it | another page's `wall_erased`; `syncFromEl` does not clear `draftGap` for wall changes |
| `rail` | pointerdown, slot moves, drop, Escape | `onPointerDown` saves `originalOrder`; `reorderSlotToward`; `finishDrag({commit: true})` pushes `reorder_floors` only when the order differs from `originalOrder`; `finishDrag({commit: false})` calls `restoreOrder(originalOrder)` |
| `rail` | someone else reorders | another page's `reorder_floors`; the notice patches the rail. `FloorPlans.reorder_floors/1` refuses only a different set of floors, and that change sends its own notice, so a refusal is not a separate step |
| `hover` | pointerover, pointerout, re-render | `setListHover`/`setCanvasHover`; pointerover on the same id returns early; a patch rewrites the group's `class` attribute and drops the hand-added class, and `updated()` only clears `hoveredId` when the group is gone |
| `scroll` | mount, destroy | `mounted()` adds `scroll` and `input` listeners to the panes; `destroyed()` disconnects the observers |
| `copy` | click, clipboard resolves, timer, destroy | `copy()` awaits `navigator.clipboard.writeText` and then calls `show()`, which arms `resetTimer`; `destroyed()` clears it |
| `theme` | set, deliver | `setTheme` writes `localStorage` and `data-theme`; other tabs get a `storage` event |
| `sw` | deploy, install and activate, navigation | a new `VERSION`; `install` precaches and `activate` deletes other `pinventory-` caches; `fetch` for navigations |

## Bounds and assumptions

- One hook instance per run. `pan`: one blur. `draft`, `gap`, `hover`: one remote change or re-render. `rail`: two floors, one remote reorder. `scroll`: two mounts. `theme`: two tabs, two changes. `sw`: one deploy, one navigation.
- `hover` assumes LiveView's patch rewrites the placement group's `class` attribute from the server's HTML, which drops classes added by hand. The hook's own comment says `JS.add_class` across morphs is unreliable. This was not reproduced in a browser.
- `rail` assumes a patch during a drag moves the keyed rows, including the dragged one, as morphdom does.

## Not covered

- The connection banners (`#client-error`, `#server-error`). Their state is LiveView's `phx-connected` and `phx-disconnected` bindings, with no app code in between.
- The service worker's asset cache contents and offline page. `sw` checks only navigations and cache cleanup.
- The canvas geometry (snapping, merging an extension), which `floor_plan_geometry.test.js` tests.
- The passkey hook, which is `verify-passkey-ceremony`'s, and `UnsavedChanges`, which is `verify-save-conflicts`'s.
- The canvas's undo and redo keys, which push to `FloorPlanLive` and are `verify-floor-plan-session`'s.
- Anything beyond the bounds above.

## Findings

Each finding is in `KNOWN_FINDINGS` in the script, as `run:rule`.

- `pan:PanOnlyWhileSpaceDown`. On the floor plan page the user holds Space and Alt-Tabs away. The keyup goes to the other window, so `spaceHeld` stays `true`. Back on the page, every click pans instead of drawing until the user presses and releases Space.
- `draft:NoSilentDraftLoss`. The user is extending a location's polygon and has clicked points. Someone else saves that location's polygon. The patch changes `data-existing-points`, and `syncFromEl` clears the draft with no message.
- `gap:NoSilentDraftLoss`. The user pins a gap on a wall. Someone else erases the wall. The draft stays on screen. The user finishes the cut: `wall_gapped` gets `{:error, _}` from `cut_wall_gap/4`, the handler returns the socket unchanged, and nothing says why the gap did not appear.
- `rail:RailMatchesServer`. The user starts dragging a floor in the rail. Someone else reorders the floors, and the patch moves the rows to the new order. The user presses Escape, or drops the floor back where it started: `restoreOrder(originalOrder)` puts back the order from pointerdown, or nothing is pushed. The rail now shows the old order while the server has the new one, and no diff comes to fix it until another change.
- `hover:HighlightMatchesHover`. The user hovers a row in the placement list, and its placement lights up. Any patch to the page (a save elsewhere) rewrites the group's `class` and drops `.is-list-hover`. `hoveredId` is still set, so moving within the row returns early and the highlight stays off until the pointer leaves and comes back.
- `copy:NothingRunsAfterDestroy`. The user clicks a copy button in Settings and switches tabs before the clipboard write resolves. `destroyed()` clears a timer that was not armed yet. Then `show("copied")` writes to the detached node and arms a new reset timer. This is harmless today.

## Coverage

Sync commit: `f2154b6fd6e95309198b2a5aa338521208772306`

Move the sync commit forward only after you confirm, at the new commit, that the model and the code facts still describe the code below. The script lists covered files changed since the sync commit.

- `assets/js/hooks/floor_plan_canvas.js`: `mounted`, `updated`, `syncFromEl`, `handleKeyDown`, `handleKeyUp`, `handleGapClick`, `pinGapAt`, `clearGapDraft`, `clearPolygonDraft`
- `assets/js/hooks/floor_rail_sort.js`: `mounted`, `finishDrag`, `restoreOrder`, `currentOrder`, `cleanupDrag`
- `assets/js/hooks/placement_list_hover.js`: `PlacementListHover`, `PlacementCanvasHover`
- `lib/pinventory_web/live/floor_plan_live.ex`: the floor rail markup, `handle_event/3` for `wall_gapped` and `reorder_floors`
- `lib/pinventory_web/live/naming_convention_live.ex`: the `.ScrollSync` hook and the `convention-panes` markup
- `assets/js/hooks/clipboard_copy.js`: `copy`, `show`, `destroyed`
- `lib/pinventory_web/components/layouts/root.html.heex`: the theme script
- `priv/static/sw.js`: `install`, `activate`, `fetch`
