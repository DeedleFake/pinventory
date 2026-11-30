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
(* The invites run also has the latest-invite panel (#latest-invite-url): *)
(* the one-time link for the invite this page just generated.             *)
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
    RefreshOnRefusal,  \* a refused action reloads the list
    HasPanel,          \* the page generates rows and shows the newest
                       \* one's link in a panel (invites only)
    PanelFollowsList   \* reloading the list drops a panel row that is no
                       \* longer in it

ASSUME Kind \in {"pick", "block"}

VARIABLES
    store,    \* rows that exist
    view,     \* rows the page shows
    state,    \* "closed", "open", or "crashed"
    pending,  \* a notice is on its way to the page
    changes,  \* other people's changes so far
    bad,      \* ghost: an action was refused only because the list was stale
    panel     \* the row whose link the panel offers: {} or one row

vars == <<store, view, state, pending, changes, bad, panel>>

Init ==
    /\ store \in SUBSET Rows /\ view = {} /\ state = "closed"
    /\ pending = FALSE /\ changes = 0 /\ bad = FALSE /\ panel = {}

\* Reloading the list: the panel keeps its row only if the reload still
\* lists it, when the code checks.
Reload == /\ view' = store
          /\ panel' = IF PanelFollowsList THEN panel \cap store ELSE panel

\* mount/3 or handle_params/3 loads the list.
Open == state = "closed" /\ state' = "open" /\ view' = store /\ pending' = FALSE
        /\ UNCHANGED <<store, changes, bad, panel>>

\* generate_invite/2: Accounts.create_invite/2, stream_insert, and
\* :latest_url / :latest_invite_id set to the new invite.
Generate(r) ==
    /\ HasPanel /\ state = "open" /\ r \notin store
    /\ store' = store \cup {r} /\ view' = view \cup {r} /\ panel' = {r}
    /\ UNCHANGED <<state, pending, changes, bad>>

\* Someone else creates or deletes a row: another page, or the MCP agent.
\* An invite also leaves the pending list when it is used or expires.
Change(r) ==
    /\ changes < MaxChanges
    /\ store' = IF r \in store THEN store \ {r} ELSE store \cup {r}
    /\ changes' = changes + 1
    /\ pending' = (Subscribes /\ state = "open")
    /\ UNCHANGED <<view, state, bad, panel>>

Notice == state = "open" /\ pending /\ Reload /\ pending' = FALSE
          /\ UNCHANGED <<store, state, changes, bad>>

\* "pick": select_floor, a stock row's quantity and Save, the location
\* filter, or Revoke on an invite. A Revoke that works deletes the invite,
\* stream_deletes it, and clears the panel when it shows that invite.
Pick(r) ==
    /\ Kind = "pick" /\ state = "open" /\ r \in view
    /\ IF r \in store
          THEN IF HasPanel
                  THEN /\ store' = store \ {r} /\ view' = view \ {r}
                       /\ panel' = panel \ {r}
                       /\ UNCHANGED <<state, bad>>
                  ELSE UNCHANGED <<store, view, state, bad, panel>>
       ELSE /\ UNCHANGED store
            /\ IF ~ToleratesMissing
                  THEN state' = "crashed" /\ view' = {} /\ UNCHANGED <<bad, panel>>
               ELSE IF RefreshOnRefusal
                  THEN Reload /\ UNCHANGED <<state, bad>>
               ELSE /\ bad' = TRUE
                    /\ UNCHANGED <<view, state, panel>>
    /\ UNCHANGED <<pending, changes>>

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
    /\ UNCHANGED <<store, state, pending, changes, panel>>

Close == state = "open" /\ state' = "closed" /\ view' = {} /\ pending' = FALSE
         /\ panel' = {} /\ UNCHANGED <<store, changes, bad>>

Next == Open \/ Notice \/ Close \/ TryDelete
        \/ \E r \in Rows : Change(r) \/ Pick(r) \/ Generate(r)

Spec == Init /\ [][Next]_vars

Symmetry == Permutations(Rows)

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-live-views.                     *)

TypeOK == /\ store \subseteq Rows /\ view \subseteq Rows /\ panel \subseteq Rows
          /\ Cardinality(panel) <= 1 /\ state \in {"closed", "open", "crashed"}

\* No change elsewhere crashes the page.
ViewNeverCrashes == state # "crashed"

\* Once its notices are handled, an open page shows the rows that exist.
CaughtUpViewMatchesStore == (state = "open" /\ ~pending) => view = store

\* The page never refuses an action only because its list is stale and
\* then keeps that stale list, so the user is stuck until a reload.
NoStaleRefusal == ~bad

\* Once its notices are handled, the panel never offers a link for a row
\* that is gone: an invite revoked elsewhere, used, or expired.
PanelOffersOnlyPending == (state = "open" /\ ~pending) => panel \subseteq store
=============================================================================
