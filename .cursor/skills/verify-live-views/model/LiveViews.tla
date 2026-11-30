----------------------------- MODULE LiveViews -----------------------------
(***************************************************************************)
(* A Pinventory page that loads a list of rows once, while other people   *)
(* add and remove those rows, and the user acts on the list it shows.     *)
(*                                                                         *)
(* One model, one run per page and list (see scripts/check-live-views):   *)
(*   locations: LocationsLive, its floors (the floor tabs)                 *)
(*   location:  LocationLive, the items stocked at the location            *)
(*   item:      EditItemLive, @locations (one stock row each)              *)
(*   items:     ItemsLive, the location filter options                     *)
(*   invites:   UserLive.Settings Users tab, the pending invites stream    *)
(*                                                                         *)
(* Kind says how the user's action uses the list:                          *)
(*   "pick":  the user picks a row the page shows, and the server looks   *)
(*            it up in the store                                           *)
(*   "block": the page allows the action only when its list is empty      *)
(*            (deleting a location with no items)                          *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-live-views     *)
(* reads from the code.                                                    *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Rows,              \* interchangeable row ids
    Kind,              \* "pick" or "block"
    MaxChanges,        \* other people's adds and removes, at most
    Subscribes,        \* the page subscribes to changes of these rows and
                       \* reloads the list on a notice
    ToleratesMissing,  \* a pick of a row that is gone returns an error
                       \* instead of raising
    RefreshOnRefusal   \* a refused action reloads the list

ASSUME Kind \in {"pick", "block"}

VARIABLES
    store,    \* rows that exist
    view,     \* rows the page shows
    state,    \* "closed", "open", or "crashed"
    pending,  \* a notice is on its way to the page
    changes,  \* other people's changes so far
    bad       \* ghost: an action was refused only because the list was stale

vars == <<store, view, state, pending, changes, bad>>

Init ==
    /\ store \in SUBSET Rows /\ view = {} /\ state = "closed"
    /\ pending = FALSE /\ changes = 0 /\ bad = FALSE

\* mount/3 or handle_params/3 loads the list.
Open == state = "closed" /\ state' = "open" /\ view' = store /\ pending' = FALSE
        /\ UNCHANGED <<store, changes, bad>>

\* Someone else creates or deletes a row: another page, or the MCP agent.
\* An invite also leaves the pending list when it is used or expires.
Change(r) ==
    /\ changes < MaxChanges
    /\ store' = IF r \in store THEN store \ {r} ELSE store \cup {r}
    /\ changes' = changes + 1
    /\ pending' = (Subscribes /\ state = "open")
    /\ UNCHANGED <<view, state, bad>>

Notice == state = "open" /\ pending /\ view' = store /\ pending' = FALSE
          /\ UNCHANGED <<store, state, changes, bad>>

\* "pick": select_floor, a stock row's quantity and Save, the location
\* filter, or Revoke on an invite.
Pick(r) ==
    /\ Kind = "pick" /\ state = "open" /\ r \in view
    /\ IF r \in store THEN UNCHANGED <<view, state, bad>>
       ELSE IF ~ToleratesMissing THEN state' = "crashed" /\ view' = {} /\ UNCHANGED bad
       ELSE /\ bad' = (bad \/ ~RefreshOnRefusal)
            /\ view' = IF RefreshOnRefusal THEN store ELSE view
            /\ UNCHANGED state
    /\ UNCHANGED <<store, pending, changes>>

\* "block": open_delete_modal on LocationLive. The page refuses while its
\* list is not empty; Locations.delete/2 checks the store again.
TryDelete ==
    /\ Kind = "block" /\ state = "open"
    /\ IF view # {}
          THEN /\ bad' = (bad \/ (store = {} /\ ~RefreshOnRefusal))
               /\ view' = IF RefreshOnRefusal THEN store ELSE view
          ELSE \* the delete itself refuses when the store has rows, and
               \* refresh_location_items/1 reloads the list
               /\ view' = store /\ UNCHANGED bad
    /\ UNCHANGED <<store, state, pending, changes>>

Close == state = "open" /\ state' = "closed" /\ view' = {} /\ pending' = FALSE
         /\ UNCHANGED <<store, changes, bad>>

Next == Open \/ Notice \/ Close \/ TryDelete \/ \E r \in Rows : Change(r) \/ Pick(r)

Spec == Init /\ [][Next]_vars

Symmetry == Permutations(Rows)

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-live-views.                     *)

TypeOK == store \subseteq Rows /\ view \subseteq Rows /\ state \in {"closed", "open", "crashed"}

\* No change elsewhere crashes the page.
ViewNeverCrashes == state # "crashed"

\* Once its notices are handled, an open page shows the rows that exist.
CaughtUpViewMatchesStore == (state = "open" /\ ~pending) => view = store

\* The page never refuses an action only because its list is stale and
\* then keeps that stale list, so the user is stuck until a reload.
NoStaleRefusal == ~bad
=============================================================================
