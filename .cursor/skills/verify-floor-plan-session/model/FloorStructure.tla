--------------------------- MODULE FloorStructure ---------------------------
(***************************************************************************)
(* The floors of the Pinventory floor plan, as several people make the    *)
(* plan, add, remove, reorder, and switch floors at once.                  *)
(*                                                                         *)
(* A floor is a Floor row: an id and a position. Each Repo call is one     *)
(* step, and SQLite runs each statement in its own transaction unless the *)
(* code wraps several in Repo.transaction, so a handler that reads and    *)
(* then writes in two calls can interleave with another process between   *)
(* them. Pages are FloorPlanLive processes; Makers are LocationsLive      *)
(* processes pressing "Create floor plan" (add_floor_plan).                *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-floor-plan-     *)
(* session reads from the code.                                            *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Pages,      \* open floor plan pages
    Makers,     \* /locations pages that can make the plan
    Ids,        \* floor ids; each is used at most once
    Racing,     \* a user can act while a notice to their page is in flight
    \* create_floor_plan/0 checks for floors and inserts in one transaction.
    CreateAtomic,
    \* add_floor/1 reads max(position) and inserts in one transaction.
    AddAtomic,
    \* delete_floor/2 counts floors and deletes in one transaction.
    RemoveAtomic,
    \* A unique index on floors.position refuses a second floor at one
    \* position.
    PositionsUnique,
    \* apply_selected_floor/2 copes with a floor deleted by someone else
    \* instead of get_floor!/1 raising.
    SelectToleratesMissing,
    \* reorder_floors/1 reads the floors inside its transaction.
    ReorderReadsInTx

None == -1

VARIABLES
    pos,     \* pos[f]: floor f's position, or None when there is no row
    used,    \* ids inserted so far
    pg,      \* per page: state, view (ids in @floors), pending, op
    mk,      \* per maker: "idle" or "checked" (saw no floors)
    bad      \* ghost: a floor removal left no floors

vars == <<pos, used, pg, mk, bad>>

Present == {f \in Ids : pos[f] # None}
MaxPos == IF Present = {} THEN -1 ELSE CHOOSE m \in {pos[f] : f \in Present} :
              \A g \in Present : pos[g] <= m
Fresh == Ids \ used

\* op: [k |-> "idle"], [k |-> "add", at |-> n] after reading max(position),
\* [k |-> "remove", f |-> id] after counting, [k |-> "reorder", read |-> ids]
ClosedPage == [state |-> "closed", view |-> {}, pending |-> FALSE, op |-> [k |-> "idle"]]

Init ==
    /\ pos = [f \in Ids |-> None] /\ used = {}
    /\ pg = [p \in Pages |-> ClosedPage]
    /\ mk = [m \in Makers |-> "idle"]
    /\ bad = FALSE

\* announce/2: every other open page hears of the write.
Notify(pages, p) ==
    [q \in Pages |-> IF q # p /\ pages[q].state = "open"
                     THEN [pages[q] EXCEPT !.pending = TRUE] ELSE pages[q]]

Idle(p) == pg[p].state = "open" /\ pg[p].op.k = "idle" /\ (Racing \/ ~pg[p].pending)
Crash(p) == [pg EXCEPT ![p] = [ClosedPage EXCEPT !.state = "crashed"]]
SetOp(p, o) == [pg EXCEPT ![p].op = o]

\* Insert floor f at position n, unless the unique index refuses it.
Insert(f, n) ==
    IF PositionsUnique /\ \E g \in Present : pos[g] = n
    THEN UNCHANGED <<pos, used>>
    ELSE /\ pos' = [pos EXCEPT ![f] = n] /\ used' = used \cup {f}

-----------------------------------------------------------------------------
(* LocationsLive add_floor_plan -> FloorPlans.create_floor_plan/0           *)

\* floor_plan_exists?/0 finds no floor.
MakerCheck(m) ==
    /\ mk[m] = "idle" /\ Present = {} /\ Fresh # {}
    /\ IF CreateAtomic
       THEN \E f \in Fresh : /\ Insert(f, 0) /\ pg' = Notify(pg, "nobody") /\ UNCHANGED mk
       ELSE /\ mk' = [mk EXCEPT ![m] = "checked"] /\ UNCHANGED <<pos, used, pg>>
    /\ UNCHANGED bad

\* Repo.insert of "Floor 1" at position 0.
MakerInsert(m) ==
    /\ mk[m] = "checked" /\ Fresh # {}
    /\ \E f \in Fresh : Insert(f, 0)
    /\ mk' = [mk EXCEPT ![m] = "idle"]
    /\ pg' = Notify(pg, "nobody")
    /\ UNCHANGED bad

-----------------------------------------------------------------------------
(* FloorPlanLive                                                           *)

\* mount/3: needs a floor, else it navigates to /locations.
Open(p) ==
    /\ pg[p].state = "closed" /\ Present # {}
    /\ pg' = [pg EXCEPT ![p] = [ClosedPage EXCEPT !.state = "open", !.view = Present]]
    /\ UNCHANGED <<pos, used, mk, bad>>

Close(p) ==
    /\ pg[p].state = "open" /\ pg[p].op.k = "idle"
    /\ pg' = [pg EXCEPT ![p] = ClosedPage]
    /\ UNCHANGED <<pos, used, mk, bad>>

\* handle_event("add_floor") -> add_floor/1: max(position) + 1, then insert.
AddRead(p) ==
    /\ Idle(p) /\ Fresh # {}
    /\ IF AddAtomic
       THEN \E f \in Fresh : /\ Insert(f, MaxPos + 1)
                             /\ pg' = Notify([pg EXCEPT ![p].view = Present'], p)
       ELSE /\ pg' = SetOp(p, [k |-> "add", at |-> MaxPos + 1]) /\ UNCHANGED <<pos, used>>
    /\ UNCHANGED <<mk, bad>>

AddInsert(p) ==
    /\ pg[p].op.k = "add" /\ Fresh # {}
    /\ \E f \in Fresh : Insert(f, pg[p].op.at)
    /\ pg' = Notify([pg EXCEPT ![p].op = [k |-> "idle"], ![p].view = Present'], p)
    /\ UNCHANGED <<mk, bad>>

\* handle_event("remove_floor"): the page's own length(@floors) > 1 check,
\* then delete_floor/2: Repo.aggregate count, then Repo.delete.
RemoveCount(p, f) ==
    /\ Idle(p) /\ f \in pg[p].view /\ Cardinality(pg[p].view) > 1
    /\ IF Cardinality(Present) <= 1 THEN UNCHANGED <<pos, used, pg, bad>>   \* :last_floor
       ELSE IF RemoveAtomic THEN
          /\ IF pos[f] # None
             THEN /\ pos' = [pos EXCEPT ![f] = None]
                  /\ pg' = Notify([pg EXCEPT ![p].view = Present'], p)
             ELSE UNCHANGED <<pos, pg>>
          /\ UNCHANGED <<used, bad>>
       ELSE /\ pg' = SetOp(p, [k |-> "remove", f |-> f]) /\ UNCHANGED <<pos, used, bad>>
    /\ UNCHANGED mk

RemoveDelete(p) ==
    LET f == pg[p].op.f IN
    /\ pg[p].op.k = "remove"
    /\ IF pos[f] # None
       THEN /\ pos' = [pos EXCEPT ![f] = None]
            /\ bad' = (bad \/ Present' = {})
            /\ pg' = Notify([pg EXCEPT ![p].op = [k |-> "idle"], ![p].view = Present'], p)
       ELSE \* stale_error_field: {:error, changeset}, pop_failed_undo/1
            /\ pg' = [pg EXCEPT ![p].op = [k |-> "idle"]] /\ UNCHANGED <<pos, bad>>
    /\ UNCHANGED <<used, mk>>

\* handle_event("select_floor"): the id is in the page's @floors, so
\* push_patch, and handle_params/3 runs apply_selected_floor/2, which
\* calls FloorPlans.get_floor!/1.
Select(p, f) ==
    /\ Idle(p) /\ f \in pg[p].view
    /\ IF pos[f] = None /\ ~SelectToleratesMissing THEN pg' = Crash(p) ELSE UNCHANGED pg
    /\ UNCHANGED <<pos, used, mk, bad>>

\* handle_event("reorder_floors") with the page's @floors: reorder_floors/1
\* reads every floor with Repo.all, then a Multi updates each one with
\* Repo.update!, which raises for a floor deleted in between.
ReorderRead(p) ==
    /\ Idle(p) /\ Cardinality(pg[p].view) > 1
    /\ IF ReorderReadsInTx \/ pg[p].view # Present
       THEN UNCHANGED pg   \* one transaction, or {:error, :invalid_order}
       ELSE pg' = SetOp(p, [k |-> "reorder", read |-> Present])
    /\ UNCHANGED <<pos, used, mk, bad>>

ReorderWrite(p) ==
    /\ pg[p].op.k = "reorder"
    /\ IF ~(pg[p].op.read \subseteq Present) THEN pg' = Crash(p)
       ELSE pg' = Notify([pg EXCEPT ![p].op = [k |-> "idle"]], p)
    /\ UNCHANGED <<pos, used, mk, bad>>

\* handle_info({:floor_plan_changed, by}): list_floors/0. A page whose
\* floors are all gone shows the deleted banner (FloorPlanSession.tla).
Notice(p) ==
    /\ pg[p].state = "open" /\ pg[p].pending /\ pg[p].op.k = "idle"
    /\ pg' = [pg EXCEPT ![p].pending = FALSE, ![p].view = Present]
    /\ UNCHANGED <<pos, used, mk, bad>>

-----------------------------------------------------------------------------
Next ==
    \/ \E m \in Makers : MakerCheck(m) \/ MakerInsert(m)
    \/ \E p \in Pages :
        \/ Open(p) \/ Close(p) \/ AddRead(p) \/ AddInsert(p) \/ RemoveDelete(p)
        \/ ReorderRead(p) \/ ReorderWrite(p) \/ Notice(p)
        \/ \E f \in Ids : RemoveCount(p, f) \/ Select(p, f)

Spec == Init /\ [][Next]_vars

Symmetry == Permutations(Pages) \cup Permutations(Makers) \cup Permutations(Ids)

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-floor-plan-session.             *)

TypeOK == pos \in [Ids -> {None} \cup (0..Cardinality(Ids))]

\* No two floors share a position, so there is one "Floor 1" and the floor
\* rail's order is defined.
OneFloorPerPosition ==
    \A f, g \in Present : f # g => pos[f] # pos[g]

\* Removing floors never leaves the plan with no floor. Only "Delete floor
\* plan" may remove the last one.
PlanKeepsAFloor == ~bad

\* No sequence of events crashes a floor plan page.
PageNeverCrashes == \A p \in Pages : pg[p].state # "crashed"
=============================================================================
