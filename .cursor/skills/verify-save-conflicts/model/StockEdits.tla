----------------------------- MODULE StockEdits -----------------------------
(***************************************************************************)
(* Concurrent writes to one item's stock in Pinventory.                    *)
(*                                                                         *)
(* Actors: edit pages (PinventoryWeb.EditItemLive), the MCP agent tools    *)
(* (Items.change_stock/4, Items.move_stock/5), item delete                 *)
(* (Items.delete_item/2) and location delete (Locations.delete/2).         *)
(*                                                                         *)
(* Each action is one SQLite transaction. The repo runs immediate          *)
(* transactions (config/config.exs), so a transaction holds the write      *)
(* lock from its first read and is one atomic step here.                   *)
(*                                                                         *)
(* A stock map is a function Locs -> Int where 0 means no item_locations   *)
(* row, matching Items.stock_map/1 and normalize_desired_stock/1.          *)
(*                                                                         *)
(* The boolean constants are code facts. scripts/check-save-conflicts     *)
(* derives each one from the code, so a change that removes a guard flips  *)
(* its constant and the checker shows the consequence.                     *)
(***************************************************************************)
EXTENDS Integers, TLC

CONSTANTS
    Pages,      \* open edit-page sessions
    Locs,       \* locations
    Max,        \* stands for DraftStock.max_quantity() (1_000_000)
    MaxWrites,  \* bound on committed writes, for a finite state space

    \* Items.update_item/4 treats stock as an edited section when the stock
    \* changed, and check_sections/3 first reads the item in the save's
    \* transaction and rejects the save when an edited section's saved value
    \* differs from the copy the caller started from. So a save that changes
    \* stock compares the stored stock with its base, and a save to a deleted
    \* item is stale.
    StockLock,
    \* update_item/4 runs sync_stock/3 only when the stock changed, so a
    \* name or notes save never writes the stock it started from.
    SyncOnlyChangedStock,
    \* Items.write_stock/4 reads the item inside Repo.transact under
    \* immediate transactions, so change_stock/move_stock read and write
    \* in one step.
    AgentReadsInTx,
    \* changed_count/3 rejects a count below 0 with {:below_zero, current}.
    ChangeStockChecksBelowZero,
    \* changed_count/3 rejects a count above max_quantity with :too_many.
    ChangeStockChecksMax,
    \* moved_counts/4 rejects a move that pushes the target above max.
    MoveStockChecksMax,
    \* moved_counts/4 rejects moving more than the source holds.
    MoveStockChecksEnough,
    \* DraftStock.put/3 (used by the edit page's + and - buttons through
    \* DraftStock.adjust/3) caps a draft count at max_quantity.
    AdjustCapsAtMax,
    \* ItemLocation.changeset/2 refuses a quantity above max_quantity, so
    \* update_item/4 rolls back any save that would store one.
    SaveChecksMax,
    \* item_locations.quantity must be positive: ItemLocation.changeset/2
    \* validates it and the migration adds a CHECK constraint. TRUE when
    \* either guard is present.
    QuantityMustBePositive,
    \* Locations.delete/2 refuses when any item has stock there.
    LocationDeleteChecksStock,
    \* EditItemLive's {:error, :stale} branch reloads with Items.get_item!/1,
    \* which raises when the item is gone. When FALSE, the branch reloads
    \* with Items.get_item/1 and leaves for the items list on nil.
    StaleReloadRaises,
    \* EditItemLive's reconcile/2 splits the changed sections by
    \* section_dirty?/2 and reloads only the clean ones, and stock counts as
    \* dirty while its draft differs from the baseline. When FALSE, reconcile
    \* reloads edited stock in place and drops the draft.
    ReconcileKeepsEditedStock,
    \* McpRouter's error_message/2 builds the below_zero and not_enough
    \* replies without assuming the location still exists. When FALSE it
    \* reads Locations.get(id).name after the refused write, and a location
    \* deleted in between raises in the tool call.
    ErrorNameNilSafe

ASSUME Max \in Nat /\ Max >= 1 /\ MaxWrites \in Nat

Zero == [l \in Locs |-> 0]

RECURSIVE SumOver(_, _)
SumOver(f, S) ==
    IF S = {} THEN 0
    ELSE LET l == CHOOSE x \in S : TRUE IN f[l] + SumOver(f, S \ {l})
Total(f) == SumOver(f, Locs)

VARIABLES
    itemExists,  \* the items row exists
    stock,       \* item_locations quantities, 0 = no row
    locExists,   \* locations rows
    page,        \* per edit-page session state (socket assigns)
    agent,       \* MCP read snapshot, used only when ~AgentReadsInTx
    reply,       \* location a refused MCP write's error reply names, or NoLoc
    writes,      \* ghost: number of committed writes, to bound the state space
    bad          \* ghost: which properties some step has broken

vars == <<itemExists, stock, locExists, page, agent, reply, writes, bad>>

NoLoc == "none"

ClosedPage == [state |-> "closed", baseStock |-> Zero, draft |-> Zero, fields |-> FALSE,
               stale |-> FALSE, staleStock |-> Zero]

NoBad == [lostUpdate |-> FALSE, pageOverMax |-> FALSE, agentOverMax |-> FALSE,
          moveTotal |-> FALSE, stockDiscarded |-> FALSE, draftDropped |-> FALSE,
          agentCrash |-> FALSE]

Init ==
    /\ itemExists = TRUE
    /\ stock \in [Locs -> 0..Max]
    /\ locExists = [l \in Locs |-> TRUE]
    /\ page = [p \in Pages |-> ClosedPage]
    /\ agent = [phase |-> "idle", snap |-> Zero]
    /\ reply = NoLoc
    /\ writes = 0
    /\ bad = NoBad

(***************************************************************************)
(* The write half of Items.update_item/4, one Multi in one transaction.    *)
(*   checked:   check_sections/3 compares the stored stock with the base.  *)
(*   baseStock: stock of the copy the caller started from.                 *)
(* Outcome is "ok", "stale" ({:error, :stale}) or "error" (any other       *)
(* error; the transaction rolls back).                                     *)
(***************************************************************************)
Outcome(newStock, checked, baseStock) ==
    IF StockLock /\ ~itemExists THEN "stale" \* check_sections/3 finds no row
    ELSE IF ~itemExists THEN "error"        \* the write fails on the missing row
    ELSE IF checked /\ stock # baseStock THEN "stale"
    ELSE IF \E l \in Locs : newStock[l] > 0 /\ ~locExists[l] THEN "error"
                                            \* validate_locations_exist/3
    ELSE IF QuantityMustBePositive /\ \E l \in Locs : newStock[l] < 0 THEN "error"
                                            \* ItemLocation quantity > 0
    ELSE IF SaveChecksMax /\ \E l \in Locs : newStock[l] > Max THEN "error"
                                            \* ItemLocation quantity <= max
    ELSE "ok"

OverMaxChange(newStock) == \E l \in Locs : newStock[l] # stock[l] /\ newStock[l] > Max

\* writesStock: sync_stock/3 runs and stores newStock.
Commit(newStock, writesStock) ==
    /\ stock' = IF writesStock THEN newStock ELSE stock
    /\ writes' = IF writesStock THEN writes + 1 ELSE writes
    /\ itemExists' = itemExists
    /\ locExists' = locExists

-----------------------------------------------------------------------------
(* Edit page: PinventoryWeb.EditItemLive                                   *)

\* load_item/2 then show_item/2: the page keeps the item it loaded.
Open(p) ==
    /\ page[p].state = "closed"
    /\ itemExists
    /\ page' = [page EXCEPT ![p] = [ClosedPage EXCEPT
                   !.state = "editing", !.baseStock = stock, !.draft = stock]]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

Close(p) ==
    /\ page[p].state = "editing"
    /\ page' = [page EXCEPT ![p] = ClosedPage]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

\* handle_event("set_quantity"): DraftStock.parse_quantity/1 accepts 0..max.
Type(p, l, n) ==
    /\ page[p].state = "editing"
    /\ page' = [page EXCEPT ![p].draft[l] = n]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

\* handle_event("adjust"): DraftStock.adjust/3 clamps at 0, and at Max when
\* AdjustCapsAtMax. The + button is also disabled at Max, which the model
\* leaves out because a client can still send the event.
Adjust(p, l, d) ==
    LET raw == page[p].draft[l] + d
        lo == IF raw < 0 THEN 0 ELSE raw
        n == IF AdjustCapsAtMax /\ lo > Max THEN Max ELSE lo
    IN /\ page[p].state = "editing"
       /\ page' = [page EXCEPT ![p].draft[l] = n]
       /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

\* Typing a new name or notes.
EditFields(p) ==
    /\ page[p].state = "editing"
    /\ ~page[p].fields
    /\ page' = [page EXCEPT ![p].fields = TRUE]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

\* reconcile/2 with the refetched item, for a page whose item still exists.
\* It compares the page's base item with the latest one, section by section,
\* by value. Edited stock keeps its draft and shows the conflict. Unedited
\* stock reloads in place. reconcile/2 replaces the conflict list, so a
\* reload, or stock changed back to the baseline, also clears the conflict.
Reconcile(pg) ==
    IF stock = pg.baseStock THEN [pg EXCEPT !.stale = FALSE]
    ELSE IF ReconcileKeepsEditedStock /\ pg.draft # pg.baseStock
    THEN [pg EXCEPT !.stale = TRUE, !.staleStock = stock]
    ELSE [pg EXCEPT !.stale = FALSE, !.baseStock = stock, !.draft = stock]

\* Reconcile reloads stock over an unsaved draft that differs from both the
\* baseline and the latest counts.
DropsDraft(pg) ==
    /\ itemExists /\ stock # pg.baseStock /\ ~ReconcileKeepsEditedStock
    /\ pg.draft # pg.baseStock /\ pg.draft # stock

\* handle_event("save") -> Items.update_item(scope, socket.assigns.item, ...)
Save(p) ==
    LET pg == page[p]
        newStock == pg.draft
        stockChanged == newStock # pg.baseStock
        checked == StockLock /\ stockChanged
        writesStock == stockChanged \/ ~SyncOnlyChangedStock
        out == Outcome(newStock, checked, pg.baseStock)
    IN /\ pg.state = "editing"
       /\ (pg.fields \/ stockChanged)  \* else update_item returns {:ok, item} unwritten
       /\ \/ /\ out = "ok"
             /\ Commit(newStock, writesStock)
             /\ bad' = [bad EXCEPT !.lostUpdate = @ \/ (writesStock /\ stock # pg.baseStock),
                                   !.pageOverMax = @ \/ OverMaxChange(newStock)]
             \* show_item/2 with the saved item, read back with every section current
             /\ page' = [page EXCEPT ![p] = [ClosedPage EXCEPT
                            !.state = "editing", !.baseStock = stock', !.draft = stock']]
          \/ /\ out = "stale"
             /\ page' = [page EXCEPT ![p] =
                   IF ~itemExists /\ StaleReloadRaises
                   THEN [ClosedPage EXCEPT !.state = "crashed"]
                   ELSE IF ~itemExists
                   THEN ClosedPage   \* reconcile/2 with nil: flash, then the list
                   ELSE Reconcile(pg)]
             /\ bad' = [bad EXCEPT !.draftDropped = @ \/ DropsDraft(pg)]
             /\ UNCHANGED <<itemExists, stock, locExists, writes>>
          \/ /\ out = "error"
             /\ UNCHANGED <<itemExists, stock, locExists, page, writes, bad>>
       /\ UNCHANGED <<agent, reply>>

\* handle_info for a Pinventory.LiveEdits notice. Every committed save or
\* delete of the item broadcasts one, and the page then refetches the item.
\* A deleted item sends the page to the items list. Otherwise reconcile/2.
\* Notices may arrive at any time, including after a change was undone.
Notice(p) ==
    LET pg == page[p]
    IN /\ pg.state = "editing"
       /\ page' = [page EXCEPT ![p] = IF ~itemExists THEN ClosedPage ELSE Reconcile(pg)]
       /\ bad' = [bad EXCEPT !.draftDropped = @ \/ DropsDraft(pg)]
       /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes>>

\* handle_event("keep_my_edits") for stock: the stock section of the item the
\* last reconcile fetched (socket.assigns.latest) becomes the baseline, and
\* the draft stays.
KeepMyEdits(p) ==
    /\ page[p].state = "editing" /\ page[p].stale
    /\ page' = [page EXCEPT ![p] = [@ EXCEPT !.stale = FALSE,
                   !.baseStock = page[p].staleStock]]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

\* handle_event("load_latest") for stock: load_section/3 takes the latest
\* stock as baseline and draft. Name and notes edits stay.
LoadLatest(p) ==
    /\ page[p].state = "editing" /\ page[p].stale
    /\ page' = [page EXCEPT ![p] = [@ EXCEPT !.stale = FALSE,
                   !.baseStock = page[p].staleStock, !.draft = page[p].staleStock]]
    /\ UNCHANGED <<itemExists, stock, locExists, agent, reply, writes, bad>>

-----------------------------------------------------------------------------
(* MCP agent: Items.change_stock/4 and Items.move_stock/5 via write_stock/4 *)
(* write_stock/4 reads the item, computes counts, then calls               *)
(* update_item(scope, item, %{}, Map.merge(before, updates)).              *)

\* One agent write from snapshot snap. updates is the new counts at the
\* touched locations.
AgentWrite(snap, touched, updates, isMove) ==
    LET newStock == [l \in Locs |-> IF l \in touched THEN updates[l] ELSE snap[l]]
        out == Outcome(newStock, StockLock, snap)
    IN /\ itemExists /\ \A l \in touched : locExists[l]  \* fetch_item_for_stock, check_locations
       /\ newStock # snap                                  \* else update_item is a no-op
       /\ \/ /\ out = "ok"
             /\ Commit(newStock, TRUE)
             /\ bad' = [bad EXCEPT !.lostUpdate = @ \/ stock # snap,
                                   !.agentOverMax = @ \/ OverMaxChange(newStock),
                                   !.moveTotal = @ \/ (isMove /\ Total(newStock) # Total(stock))]
          \/ /\ out # "ok"
             /\ UNCHANGED <<itemExists, stock, locExists, writes, bad>>
       /\ UNCHANGED page

\* The compute step returns {:ok, updates} or {:error, reason}.
Rejected == [ok |-> FALSE, counts |-> Zero]
Accepted(u) == [ok |-> TRUE, counts |-> u]

\* changed_count/3
ChangeCounts(snap, l, op, n) ==
    LET new == IF op = "add" THEN snap[l] + n ELSE n
    IN IF ChangeStockChecksBelowZero /\ new < 0 THEN Rejected
       ELSE IF ChangeStockChecksMax /\ new > Max THEN Rejected
       ELSE Accepted([x \in {l} |-> new])

\* moved_counts/4
MoveCounts(snap, f, t, q) ==
    IF MoveStockChecksEnough /\ q > snap[f] THEN Rejected
    ELSE IF MoveStockChecksMax /\ snap[t] + q > Max THEN Rejected
    ELSE Accepted([x \in {f, t} |-> IF x = f THEN snap[f] - q ELSE snap[t] + q])

Snap == IF AgentReadsInTx THEN [snap |-> stock] ELSE agent

AgentReady == /\ reply = NoLoc
              /\ IF AgentReadsInTx THEN agent.phase = "idle" ELSE agent.phase = "read"
AgentDone == agent' = [phase |-> "idle", snap |-> Zero]

\* Only reachable when ~AgentReadsInTx: the read is its own transaction.
AgentRead ==
    /\ ~AgentReadsInTx /\ agent.phase = "idle" /\ itemExists
    /\ agent' = [phase |-> "read", snap |-> stock]
    /\ UNCHANGED <<itemExists, stock, locExists, page, reply, writes, bad>>

ChangeStock(l, op, n) ==
    LET s == Snap
        u == ChangeCounts(s.snap, l, op, n)
    IN /\ AgentReady
       /\ u.ok
       /\ AgentWrite(s.snap, {l}, u.counts, FALSE)
       /\ AgentDone
       /\ UNCHANGED reply

MoveStock(f, t, q) ==
    LET s == Snap
        u == MoveCounts(s.snap, f, t, q)
    IN /\ AgentReady /\ f # t
       /\ u.ok
       /\ AgentWrite(s.snap, {f, t}, u.counts, TRUE)
       /\ AgentDone
       /\ UNCHANGED reply

\* A refused count: Items.change_stock/4 or move_stock/5 returns
\* {:error, {:below_zero, n}} or {:error, {:not_enough, n}} and its
\* transaction ends. The tool then builds the error reply, naming the
\* location (the source, for a move), in AgentReply.
Refused(l) ==
    /\ itemExists /\ locExists[l]
    /\ reply' = l
    /\ AgentDone
    /\ UNCHANGED <<itemExists, stock, locExists, page, writes, bad>>

ChangeStockRefused(l, n) ==
    /\ AgentReady /\ ChangeStockChecksBelowZero /\ Snap.snap[l] + n < 0
    /\ Refused(l)

MoveStockRefused(f, t, q) ==
    /\ AgentReady /\ MoveStockChecksEnough /\ f # t /\ q > Snap.snap[f]
    /\ Refused(f)

\* error_message/2 reads the location's name, in a later query.
AgentReply ==
    /\ reply # NoLoc
    /\ bad' = [bad EXCEPT !.agentCrash = @ \/ (~locExists[reply] /\ ~ErrorNameNilSafe)]
    /\ reply' = NoLoc
    /\ UNCHANGED <<itemExists, stock, locExists, page, agent, writes>>

-----------------------------------------------------------------------------
(* Deletes                                                                 *)

\* Items.delete_item/2: deletes without comparing any section; item_locations
\* cascade (on_delete: :delete_all).
DeleteItem ==
    /\ itemExists
    /\ itemExists' = FALSE
    /\ stock' = Zero
    /\ writes' = writes + 1
    /\ UNCHANGED <<locExists, page, agent, reply, bad>>

\* Locations.delete/2: location_has_items?/2 runs in the same transaction.
DeleteLocation(l) ==
    /\ locExists[l]
    /\ ~LocationDeleteChecksStock \/ stock[l] = 0
    /\ locExists' = [locExists EXCEPT ![l] = FALSE]
    /\ stock' = [stock EXCEPT ![l] = 0]
    /\ bad' = [bad EXCEPT !.stockDiscarded = @ \/ stock[l] > 0]
    /\ writes' = IF stock[l] > 0 THEN writes + 1 ELSE writes
    /\ UNCHANGED <<itemExists, page, agent, reply>>

-----------------------------------------------------------------------------
Next ==
    \/ \E p \in Pages :
        \/ Open(p) \/ Close(p) \/ EditFields(p) \/ Save(p) \/ Notice(p)
        \/ KeepMyEdits(p) \/ LoadLatest(p)
        \/ \E l \in Locs : \/ \E n \in 0..Max : Type(p, l, n)
                           \/ \E d \in {-1, 1} : Adjust(p, l, d)
    \/ AgentRead
    \/ \E l \in Locs : \E n \in -(Max + 1)..(Max + 1) : ChangeStock(l, "add", n)
    \/ \E l \in Locs : \E n \in 0..(Max + 1) : ChangeStock(l, "set", n)
    \/ \E f, t \in Locs : \E q \in 1..(Max + 1) : MoveStock(f, t, q)
    \/ \E l \in Locs : \E n \in -(Max + 1)..-1 : ChangeStockRefused(l, n)
    \/ \E f, t \in Locs : \E q \in 1..(Max + 1) : MoveStockRefused(f, t, q)
    \/ AgentReply
    \/ DeleteItem
    \/ \E l \in Locs : DeleteLocation(l)

Spec == Init /\ [][Next]_vars

\* Pages are interchangeable, and so are locations.
Symmetry == Permutations(Pages) \cup Permutations(Locs)

\* Bounds the state space: writes, and draft counts the + button can raise.
StateBound ==
    /\ writes <= MaxWrites
    /\ \A p \in Pages, l \in Locs : page[p].draft[l] <= Max + 1

-----------------------------------------------------------------------------
(* Properties. Each is checked by scripts/check-save-conflicts.            *)

TypeOK ==
    /\ itemExists \in BOOLEAN
    /\ stock \in [Locs -> Int]
    /\ locExists \in [Locs -> BOOLEAN]
    /\ page \in [Pages -> [state : {"closed", "editing", "crashed"},
                           baseStock : [Locs -> Int], draft : [Locs -> Int],
                           fields : BOOLEAN, stale : BOOLEAN,
                           staleStock : [Locs -> Int]]]
    /\ reply \in Locs \cup {NoLoc}

\* An MCP stock call that is refused still answers with its error, and
\* never raises because a location went away.
AgentCallsNeverCrash == ~bad.agentCrash

\* No save overwrites stock other than the stock its writer started from.
NoLostUpdate == ~bad.lostUpdate

\* No stored count is ever negative.
StockNeverNegative == \A l \in Locs : stock[l] >= 0

\* The agent tools never store a count above max_quantity.
AgentNeverStoresOverMax == ~bad.agentOverMax

\* An edit-page save never stores a count above max_quantity.
EditPageNeverStoresOverMax == ~bad.pageOverMax

\* move_stock never changes the item's total.
MoveKeepsTotal == ~bad.moveTotal

\* Deleting a location never throws stock away.
LocationDeleteKeepsStock == ~bad.stockDiscarded

\* A save that loses a race never crashes the edit page.
StaleSaveNeverCrashes == \A p \in Pages : page[p].state # "crashed"

\* A notice or a stale save never throws away a page's unsaved stock edits.
UnsavedStockSurvives == ~bad.draftDropped
=============================================================================
