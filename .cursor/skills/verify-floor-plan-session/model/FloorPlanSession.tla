------------------------- MODULE FloorPlanSession -------------------------
(***************************************************************************)
(* Several people editing the floor plan at once in PinventoryWeb.         *)
(* FloorPlanLive, with undo and redo, renaming a floor, deleting the whole *)
(* plan, a new plan made from /locations, locations deleted from their own *)
(* page, and the "deleted the floor plan" banner with Restore.             *)
(*                                                                         *)
(* The plan is abstract: whether it exists, which plan it is (gen counts   *)
(* plans made by create_floor_plan/0), the selected floor's name, and      *)
(* which elements it has. An element stands for a wall, an impassable     *)
(* area, or a location placement, which undo snapshots and restores alike *)
(* (FloorPlans.plan_geometry_snapshot/1). Elements in Placements are       *)
(* placements, whose location can be deleted from the location's page.    *)
(*                                                                         *)
(* Each page is one LiveView process. It handles one message at a time:    *)
(* a user event or a {:floor_plan_changed, by} / {:locations_changed, by}  *)
(* notice. Each FloorPlans write is one step. A notice carries no data:    *)
(* the page refetches (apply_remote_change/2). A write's notice reaches    *)
(* the other pages later, so a page can act on a stale view while one is   *)
(* in flight.                                                              *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-floor-plan-     *)
(* session reads from the code.                                            *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS
    Pages,      \* open floor plan pages
    Elems,      \* element ids; each is drawn at most once
    Placements, \* the elements that are location placements
    Names,      \* floor names, for rename_floor
    UndoMax,    \* undo and redo depth (FloorPlans.undo_limit/0 is 50)
    MaxWrites,  \* bound on committed writes, for a finite state space
    MaxGen,     \* bound on plans made, for a finite state space
    \* A user can act while a notice to their page is in flight. FALSE
    \* assumes every notice is handled before the user's next event.
    Racing,
    \* apply_remote_change/2 clears undo and redo when the refetched
    \* geometry differs from what the page showed (drop_stale_history/3).
    HistoryDropsOnRemoteChange,
    \* track_deletions/2 keeps a banner only while still_deleted?/2.
    DeletionsFilterStillDeleted,
    \* still_deleted?/2 drops the plan banner once any plan exists, not
    \* only once its own floors are back.
    BannerDropsOnNewPlan,
    \* A remote change that leaves no plan closes this page's
    \* delete-plan confirm (:delete_plan? back to false).
    RemoteDeleteClosesConfirm,
    \* rename_floor pushes an undo snapshot like every other plan write.
    RenameRecordsHistory,
    \* pop_failed_undo/1 puts the redo stack back after a failed write.
    FailedWriteKeepsRedo,
    \* unplace_location pushes an undo snapshot only when it removed a
    \* placement.
    UnplaceOnlyWhenPlaced,
    \* unplace_location reloads the floor without get_floor!/1, so a floor
    \* deleted by someone else does not raise.
    UnplaceToleratesNoFloor,
    \* restore_plan_geometry/2 skips placements whose location is gone
    \* instead of Repo.insert! raising on the foreign key.
    UndoSkipsDeletedLocations,
    \* FloorPlans.restore_deleted/2 skips placements whose location is gone.
    RestoreSkipsDeletedLocations,
    \* handle_params/3 tolerates @floors == [] (after the plan was deleted).
    ParamsToleratesNoFloors

ASSUME Placements \subseteq Elems

VARIABLES
    exists,   \* any Floor row exists
    gen,      \* which plan exists, or last existed
    plan,     \* elements stored now, {} when the plan is gone
    name,     \* the selected floor's stored name
    dead,     \* placements whose location was deleted
    used,     \* element ids drawn so far
    removed,  \* ghost: what the last plan delete removed
    pg,       \* per page socket assigns
    writes,   \* ghost: committed writes, to bound the state space
    bad       \* ghost: which rules a step broke

vars == <<exists, gen, plan, name, dead, used, removed, pg, writes, bad>>

N1 == CHOOSE n \in Names : TRUE

\* A snapshot: what plan_geometry_snapshot/1 records, plus which plan.
Snap(els, nm, g) == [els |-> els, name |-> nm, gen |-> g]
Store == Snap(plan, name, gen)

\* state:   "open", "closed" (never opened, or navigated away), "crashed"
\* viewEx:  @floors != [], the plan as this page last loaded it
\* view, vname, vgen: the elements, name, and plan in @floors
\* undo, redo: @undo_stack, @redo_stack. Each entry is [b, a]: b is the
\*          snapshot it restores, a the snapshot just after the step it
\*          records, so b and a differ in what that step changed.
\* expect:  ghost: the plan as this page's own steps last left it.
\* pending: a notice to this page is in flight
\* confirm: @delete_plan?, the delete-plan confirm shows
\* banner:  "none", "plan" (deleted the floor plan), or "floor" (deleted
\*          the floor you were on); snap is what Restore puts back
ClosedPage == [state |-> "closed", viewEx |-> FALSE, view |-> {}, vname |-> N1,
               vgen |-> 0, undo |-> <<>>, redo |-> <<>>, expect |-> Snap({}, N1, 0),
               pending |-> FALSE, confirm |-> FALSE, banner |-> "none",
               snap |-> Snap({}, N1, 0)]

NoBad == [undoRevertsOther |-> FALSE, undoRevertsOwn |-> FALSE, historyNoop |-> FALSE,
          restoreIncomplete |-> FALSE, restoreMerges |-> FALSE]

Init ==
    /\ exists = TRUE /\ gen = 1 /\ plan = {} /\ name = N1 /\ dead = {}
    /\ used = {} /\ removed = {}
    /\ pg = [p \in Pages |-> ClosedPage]
    /\ writes = 0
    /\ bad = NoBad

ViewSnap(me) == Snap(me.view, me.vname, me.vgen)

Push(stack, s) == IF Len(stack) < UndoMax THEN <<s>> \o stack
                  ELSE <<s>> \o SubSeq(stack, 1, UndoMax - 1)   \* trim_stack/1

\* broadcast_from: every page but the writer hears of the write. Locations'
\* broadcasts reach every page (p = "nobody").
Notify(pages, p) ==
    [q \in Pages |-> IF q # p /\ pages[q].state = "open"
                     THEN [pages[q] EXCEPT !.pending = TRUE] ELSE pages[q]]

\* The user can act on page p now.
CanAct(p) == pg[p].state = "open" /\ (Racing \/ ~pg[p].pending)

\* Parts of a plan: its elements, and "name" for the floor name.
Parts == Elems \cup {"name"}
Has(s, x) == IF x = "name" THEN s.name ELSE x \in s.els
Diff(s, t) == {x \in Parts : Has(s, x) # Has(t, x)}

Crash(p) == [pg EXCEPT ![p] = [ClosedPage EXCEPT !.state = "crashed"]]

-----------------------------------------------------------------------------
(* Page events                                                             *)

\* mount/3: needs a plan, else the page navigates to /locations.
Open(p) ==
    /\ pg[p].state = "closed" /\ exists
    /\ pg' = [pg EXCEPT ![p] = [ClosedPage EXCEPT !.state = "open", !.viewEx = TRUE,
                                  !.view = plan, !.vname = name, !.vgen = gen, !.expect = Store]]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

\* Navigating away.
Close(p) ==
    /\ pg[p].state = "open"
    /\ pg' = [pg EXCEPT ![p] = ClosedPage]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

\* A plan write that fails: push_undo_snapshot/1 already cleared redo, then
\* pop_failed_undo/1 pops the snapshot. Nothing in the store changed.
FailedWrite(p) ==
    LET me == pg[p] IN
    /\ pg' = [pg EXCEPT ![p].redo = IF FailedWriteKeepsRedo THEN me.redo ELSE <<>>]
    /\ bad' = [bad EXCEPT !.historyNoop = @ \/ (~FailedWriteKeepsRedo /\ me.redo # <<>>)]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes>>

\* A successful plan write by page p: the snapshot of the page's @floors
\* goes on the undo stack, the write, then refresh_selected_floor/2
\* reloads every floor. after is the page's @floors with only this step
\* applied, which is also what the page's own steps now expect.
Wrote(p, after) ==
    LET me == pg[p] IN
    pg' = Notify([pg EXCEPT ![p] = [me EXCEPT
              !.view = plan', !.vname = name', !.vgen = gen', !.expect = after,
              !.undo = Push(me.undo, [b |-> ViewSnap(me), a |-> after]),
              !.redo = <<>>]], p)

\* wall_drawn, impassable_placed, polygon_placed (place_polygon/3). The
\* write fails on a deleted plan, or when the changeset refuses it.
Draw(p, e) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.viewEx /\ e \notin used /\ e \notin dead
    /\ IF exists THEN
          \/ /\ plan' = plan \cup {e} /\ used' = used \cup {e}
             /\ writes' = writes + 1
             /\ UNCHANGED <<exists, gen, name, dead, removed, bad>>
             /\ Wrote(p, [ViewSnap(pg[p]) EXCEPT !.els = @ \cup {e}])
          \/ FailedWrite(p)
       ELSE FailedWrite(p)

\* wall_erased, impassable_erased: {:error, :not_found} when the element
\* is gone, which goes through pop_failed_undo/1.
Erase(p, e) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.viewEx /\ e \in me.view /\ e \notin Placements
    /\ IF exists /\ e \in plan THEN
          /\ plan' = plan \ {e} /\ writes' = writes + 1
          /\ UNCHANGED <<exists, gen, name, dead, used, removed, bad>>
          /\ Wrote(p, [ViewSnap(pg[p]) EXCEPT !.els = @ \ {e}])
       ELSE FailedWrite(p)

\* unplace_location: push_undo_snapshot/1 first, then
\* FloorPlans.unplace_location/2, which returns {:ok, :already_unplaced}
\* when there is no placement, then get_floor!/1 of the selected floor.
Unplace(p, e) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.viewEx /\ e \in me.view /\ e \in Placements
    /\ IF ~exists /\ ~UnplaceToleratesNoFloor THEN
          /\ pg' = Crash(p)
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>
       ELSE IF exists /\ e \in plan THEN
          /\ plan' = plan \ {e} /\ writes' = writes + 1
          /\ UNCHANGED <<exists, gen, name, dead, used, removed, bad>>
          /\ Wrote(p, [ViewSnap(pg[p]) EXCEPT !.els = @ \ {e}])
       ELSE IF UnplaceOnlyWhenPlaced THEN
          /\ pg' = [pg EXCEPT ![p].view = plan, ![p].viewEx = exists]
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>
       ELSE
          \* nothing removed, but a snapshot was pushed and redo cleared
          /\ pg' = [pg EXCEPT ![p].undo = Push(me.undo, [b |-> ViewSnap(me), a |-> ViewSnap(me)]),
                              ![p].redo = <<>>, ![p].view = plan, ![p].viewEx = exists]
          /\ bad' = [bad EXCEPT !.historyNoop = TRUE]
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes>>

\* rename_floor: FloorPlans.rename_floor/2, then list_floors/0. No undo
\* snapshot unless RenameRecordsHistory. On a deleted floor the update is
\* stale and nothing changes.
Rename(p, n) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.viewEx /\ n # me.vname
    /\ IF exists THEN
          /\ name' = n /\ writes' = writes + 1
          /\ UNCHANGED <<exists, gen, plan, dead, used, removed, bad>>
          /\ IF RenameRecordsHistory THEN Wrote(p, [ViewSnap(me) EXCEPT !.name = n])
             ELSE pg' = Notify([pg EXCEPT ![p] = [me EXCEPT !.view = plan, !.vname = n,
                                  !.vgen = gen, !.expect = [ViewSnap(me) EXCEPT !.name = n]]], p)
       ELSE UNCHANGED vars

\* restore_plan_geometry/2 writes snapshot h over the whole plan, creating
\* it if it is gone and deleting floors not in h. Breaks
\* UndoKeepsOthersChanges when the plan is gone or is another plan, or when
\* it changes a part that is not as this page's steps left it. Breaks
\* UndoTakesBackOnlyItsStep when it changes a part this page's own steps
\* set that the entry's step did not change.
Revert(p, entry) ==
    LET h == entry.b
        changed == Diff(Store, h)
        own == {x \in changed : Has(Store, x) = Has(pg[p].expect, x)}
    IN /\ plan' = h.els /\ name' = h.name /\ gen' = h.gen /\ exists' = TRUE
       /\ writes' = writes + 1
       /\ bad' = [bad EXCEPT
              !.undoRevertsOther = @ \/ ~exists \/ gen # h.gen \/ own # changed,
              !.undoRevertsOwn = @ \/ ~(own \subseteq Diff(entry.a, entry.b))]

\* handle_event("undo"): history_entry/2 of @floors goes on the redo stack.
\* A placement whose location is gone makes Repo.insert! raise.
Undo(p) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.undo # <<>>
    /\ IF (Head(me.undo).b.els \cap dead) # {} /\ ~UndoSkipsDeletedLocations THEN
          /\ pg' = Crash(p)
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>
       ELSE
          LET e == Head(me.undo)
              h == [e.b EXCEPT !.els = @ \ dead]
          IN /\ Revert(p, [e EXCEPT !.b = h])
             /\ pg' = Notify([pg EXCEPT ![p] = [me EXCEPT !.viewEx = TRUE,
                          !.view = h.els, !.vname = h.name, !.vgen = h.gen, !.expect = h,
                          !.undo = Tail(me.undo),
                          !.redo = Push(me.redo, [b |-> ViewSnap(me), a |-> e.b])]], p)
             /\ UNCHANGED <<dead, used, removed>>

\* handle_event("redo")
Redo(p) ==
    LET me == pg[p] IN
    /\ CanAct(p) /\ me.redo # <<>>
    /\ IF (Head(me.redo).b.els \cap dead) # {} /\ ~UndoSkipsDeletedLocations THEN
          /\ pg' = Crash(p)
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>
       ELSE
          LET e == Head(me.redo)
              h == [e.b EXCEPT !.els = @ \ dead]
          IN /\ Revert(p, [e EXCEPT !.b = h])
             /\ pg' = Notify([pg EXCEPT ![p] = [me EXCEPT !.viewEx = TRUE,
                          !.view = h.els, !.vname = h.name, !.vgen = h.gen, !.expect = h,
                          !.redo = Tail(me.redo),
                          !.undo = Push(me.undo, [b |-> ViewSnap(me), a |-> e.b])]], p)
             /\ UNCHANGED <<dead, used, removed>>

\* open_delete_plan, cancel_delete_plan. The Delete plan button shows only
\* while @floors != [].
OpenConfirm(p) ==
    /\ CanAct(p) /\ pg[p].viewEx /\ ~pg[p].confirm
    /\ pg' = [pg EXCEPT ![p].confirm = TRUE]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

CancelConfirm(p) ==
    /\ CanAct(p) /\ pg[p].confirm
    /\ pg' = [pg EXCEPT ![p].confirm = FALSE]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

\* confirm_delete_plan: FloorPlans.delete_floor_plan/1, then the page
\* navigates to /locations. With no plan it returns {:error, :not_found}
\* and the page stays as it is.
ConfirmDelete(p) ==
    /\ CanAct(p) /\ pg[p].confirm
    /\ IF exists THEN
          /\ exists' = FALSE /\ plan' = {} /\ removed' = plan
          /\ writes' = writes + 1
          /\ pg' = Notify([pg EXCEPT ![p] = ClosedPage], p)
       ELSE UNCHANGED <<exists, plan, removed, writes, pg>>
    /\ UNCHANGED <<gen, name, dead, used, bad>>

\* restore_deleted: FloorPlans.restore_deleted/2 puts back the floors in
\* the banner's snapshot that are missing now, and leaves existing floors
\* alone. When another plan exists, the old floors join it.
Restore(p) ==
    LET me == pg[p]
        back == IF RestoreSkipsDeletedLocations THEN me.snap.els \ dead ELSE me.snap.els
    IN
    /\ CanAct(p) /\ me.banner # "none"
    /\ IF ~RestoreSkipsDeletedLocations /\ (me.snap.els \cap dead) # {} THEN
          /\ pg' = Crash(p)
          /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>
       ELSE
          /\ IF exists /\ gen = me.snap.gen THEN UNCHANGED <<exists, gen, plan, name, writes, bad>>
             ELSE IF exists THEN
                /\ plan' = plan \cup back /\ writes' = writes + 1
                /\ bad' = [bad EXCEPT !.restoreMerges = @ \/ me.banner = "plan"]
                /\ UNCHANGED <<exists, gen, name>>
             ELSE
                /\ exists' = TRUE /\ plan' = back /\ gen' = me.snap.gen /\ name' = me.snap.name
                /\ writes' = writes + 1
                /\ bad' = [bad EXCEPT !.restoreIncomplete = @ \/ ~((removed \ dead) \subseteq back)]
          /\ pg' = Notify([pg EXCEPT ![p] = [me EXCEPT !.viewEx = TRUE,
                    !.view = plan', !.vname = name', !.vgen = gen', !.banner = "none"]], p)
          /\ UNCHANGED <<dead, used, removed>>

\* dismiss_deleted: "Leave" navigates away when there is no plan.
Dismiss(p) ==
    /\ CanAct(p) /\ pg[p].banner # "none"
    /\ pg' = [pg EXCEPT ![p] = IF pg[p].viewEx THEN [pg[p] EXCEPT !.banner = "none"]
                               ELSE ClosedPage]
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

\* The browser's Back or Forward to another floor's URL: handle_params/3
\* with a floor_id. With @floors == [] it reads .id of nil and raises.
Navigate(p) ==
    /\ CanAct(p)
    /\ IF ~pg[p].viewEx /\ ~ParamsToleratesNoFloors THEN pg' = Crash(p) ELSE UNCHANGED pg
    /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

\* handle_info({:floor_plan_changed | :locations_changed, by}) ->
\* apply_remote_change/2. deleted_in_use/3 adds the plan banner, with the
\* page's old @floors as its snapshot, when the page had a plan and now
\* has none, and a floor banner when the page's floor is gone but another
\* plan exists.
Notice(p) ==
    LET me == pg[p]
        lostPlan == me.viewEx /\ ~exists
        lostFloor == me.viewEx /\ exists /\ gen # me.vgen
        still(b) == IF b = "plan" /\ BannerDropsOnNewPlan THEN ~exists
                    ELSE ~exists \/ gen # me.snap.gen
        geometryChanged == me.viewEx # exists \/ ViewSnap(me) # Store
    IN /\ me.state = "open" /\ me.pending
       /\ pg' = [pg EXCEPT ![p] = [me EXCEPT
              !.pending = FALSE, !.viewEx = exists, !.view = plan, !.vname = name, !.vgen = gen,
              !.banner = IF lostPlan THEN "plan"
                         ELSE IF lostFloor THEN "floor"
                         ELSE IF me.banner # "none" /\ (still(me.banner) \/ ~DeletionsFilterStillDeleted)
                              THEN me.banner ELSE "none",
              !.snap = IF lostPlan \/ lostFloor THEN ViewSnap(me) ELSE me.snap,
              !.undo = IF HistoryDropsOnRemoteChange /\ geometryChanged THEN <<>> ELSE me.undo,
              !.redo = IF HistoryDropsOnRemoteChange /\ geometryChanged THEN <<>> ELSE me.redo,
              !.confirm = me.confirm /\ ~(RemoteDeleteClosesConfirm /\ ~exists)]]
       /\ UNCHANGED <<exists, gen, plan, name, dead, used, removed, writes, bad>>

-----------------------------------------------------------------------------
(* Writes from other pages                                                 *)

\* LocationsLive add_floor_plan: FloorPlans.create_floor_plan/0 makes a new
\* plan with one empty "Floor 1".
CreatePlan ==
    /\ ~exists /\ gen < MaxGen
    /\ exists' = TRUE /\ gen' = gen + 1 /\ plan' = {} /\ name' = N1
    /\ writes' = writes + 1
    /\ pg' = Notify(pg, "nobody")
    /\ UNCHANGED <<dead, used, removed, bad>>

\* LocationLive confirm_delete: Locations.delete/2 cascades the placement
\* and broadcasts {:locations_changed, by}.
DeleteLocation(e) ==
    /\ e \in Placements /\ e \notin dead
    /\ dead' = dead \cup {e} /\ plan' = plan \ {e}
    /\ writes' = writes + 1
    /\ pg' = Notify(pg, "nobody")
    /\ UNCHANGED <<exists, gen, name, used, removed, bad>>

-----------------------------------------------------------------------------
Next ==
    \/ \E p \in Pages :
        \/ Open(p) \/ Close(p) \/ Undo(p) \/ Redo(p) \/ OpenConfirm(p)
        \/ CancelConfirm(p) \/ ConfirmDelete(p) \/ Restore(p) \/ Dismiss(p)
        \/ Navigate(p) \/ Notice(p)
        \/ \E e \in Elems : Draw(p, e) \/ Erase(p, e) \/ Unplace(p, e)
        \/ \E n \in Names : Rename(p, n)
    \/ CreatePlan
    \/ \E e \in Elems : DeleteLocation(e)

Spec == Init /\ [][Next]_vars

Symmetry == Permutations(Pages)

StateBound == writes <= MaxWrites

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-floor-plan-session.             *)

TypeOK ==
    /\ exists \in BOOLEAN /\ plan \subseteq Elems /\ used \subseteq Elems
    /\ name \in Names /\ dead \subseteq Placements
    /\ (~exists => plan = {})

\* Undo and redo never take back a change someone else made.
UndoKeepsOthersChanges == ~bad.undoRevertsOther

\* Undo and redo take back only what the step they record changed, never
\* another change this page made since, such as a floor rename.
UndoTakesBackOnlyItsStep == ~bad.undoRevertsOwn

\* A step that changes nothing in the plan leaves undo and redo as they
\* were.
HistoryMovesOnlyWithChanges == ~bad.historyNoop

\* Restore after someone deletes the plan brings back everything the
\* delete removed (except placements whose location is gone).
RestoreBringsBackAll == ~bad.restoreIncomplete

\* Restore from "deleted the floor plan" never mixes the old floors into a
\* different plan made since.
RestoreNeverMerges == ~bad.restoreMerges

\* The delete-plan confirm shows only while the page shows a plan.
ConfirmOnlyWithPlan == \A p \in Pages : pg[p].state = "open" /\ pg[p].confirm => pg[p].viewEx

\* Once a page has caught up, it shows the "deleted the floor plan" banner
\* exactly when the plan is gone.
BannerMatchesPlan ==
    \A p \in Pages : pg[p].state = "open" /\ ~pg[p].pending =>
        ((pg[p].banner = "plan") <=> ~exists)

\* No sequence of events crashes a floor plan page.
PageNeverCrashes == \A p \in Pages : pg[p].state # "crashed"
=============================================================================
