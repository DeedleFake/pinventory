---------------------------- MODULE ClientHooks ----------------------------
(***************************************************************************)
(* Pinventory's browser-side state machines: the LiveView hooks in        *)
(* assets/js/hooks/ and the colocated ones, the theme script, and the     *)
(* service worker. One part per run, picked by Region:                    *)
(*   "pan":    FloorPlanCanvas spaceHeld, Space to pan                     *)
(*   "draft":  FloorPlanCanvas extend draft against someone else's edit   *)
(*   "gap":    FloorPlanCanvas wall-gap draft against a deleted wall      *)
(*   "rail":   FloorRailSort drag order against the server's order        *)
(*   "hover":  PlacementListHover / PlacementCanvasHover highlight        *)
(*   "scroll": the .ScrollSync hook's listeners on the convention page    *)
(*   "copy":   the ClipboardCopy hook's reset timer in Settings           *)
(*   "theme":  the theme script in root.html.heex, across two tabs        *)
(*   "sw":     priv/static/sw.js caches across a deploy                   *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-client-hooks   *)
(* reads from the code.                                                    *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Region,
    BlurClearsSpace,      \* pan: a window blur listener clears spaceHeld
    DraftDropNotified,    \* draft: dropping a draft for a remote change tells the user
    GapErrorShown,        \* gap: a refused wall_gapped says so
    PatchReordersRail,    \* rail: rail rows have stable ids, so a patch reorders them
    DragFollowsPatch,     \* rail: a patch mid-drag updates the order a drag compares
                          \* against and restores (originalOrder)
    UpdateReapplies,      \* hover: updated() puts the hover class back
    ListenersInsideHook,  \* scroll: the observed panes are inside the hook element
    CopyChecksDestroyed,  \* copy: copy() does nothing after destroyed()
    StorageListener,      \* theme: a storage listener applies other tabs' changes
    NavigateNetworkFirst, \* sw: navigations go to the network first
    ActivateDeletesOld    \* sw: activate deletes other pinventory caches

Tabs == {"t1", "t2"}
Versions == {1, 2}

VARIABLES
    a, b, c, d,   \* each region's own state; see each part
    bad

vars == <<a, b, c, d, bad>>

Init ==
    /\ CASE Region = "pan"    -> a = FALSE /\ b = FALSE /\ c = 0 /\ d = 0
         [] Region = "draft"  -> a = FALSE /\ b = 0 /\ c = 0 /\ d = 0
         [] Region = "gap"    -> a = FALSE /\ b = TRUE /\ c = 0 /\ d = 0
         [] Region = "rail"   -> a = <<1, 2>> /\ b = <<1, 2>> /\ c = "idle"
                                 /\ d = [orig |-> <<1, 2>>, n |-> 0]
         [] Region = "hover"  -> a = FALSE /\ b = FALSE /\ c = 0 /\ d = 0
         [] Region = "scroll" -> a = "none" /\ b = 0 /\ c = 0 /\ d = 0
         [] Region = "copy"   -> a = "idle" /\ b = FALSE /\ c = "mounted" /\ d = FALSE
         [] Region = "theme"  -> a = "system" /\ b = [t \in Tabs |-> "system"]
                                 /\ c = [t \in Tabs |-> FALSE] /\ d = 0
         [] Region = "sw"     -> a = {1} /\ b = 1 /\ c = 1 /\ d = 0
    /\ bad = FALSE

Swap(o) == <<o[2], o[1]>>

-----------------------------------------------------------------------------
(* pan. a: the hook's spaceHeld. b: Space is physically down. c: blurs.   *)

PanNext ==
    \/ ~b /\ b' = TRUE /\ a' = TRUE /\ UNCHANGED <<c, d, bad>>              \* keydown
    \/ b /\ b' = FALSE /\ a' = FALSE /\ UNCHANGED <<c, d, bad>>             \* keyup
    \/ b /\ c < 1 /\ b' = FALSE /\ c' = c + 1                               \* Alt-Tab while held:
       /\ a' = (a /\ ~BlurClearsSpace) /\ UNCHANGED <<d, bad>>              \* keyup goes elsewhere

-----------------------------------------------------------------------------
(* draft. a: an extend draft is open. b: someone else's edits to the      *)
(* location's polygon (data-existing-points). c: the user was told.       *)

DraftNext ==
    \/ ~a /\ a' = TRUE /\ UNCHANGED <<b, c, d, bad>>                        \* start extending
    \/ a /\ a' = FALSE /\ UNCHANGED <<b, c, d, bad>>                        \* finish or Escape
    \/ b < 1 /\ b' = b + 1                                                  \* remote edit, patch:
       /\ a' = FALSE                                                        \* syncFromEl clears it
       /\ bad' = (bad \/ (a /\ ~DraftDropNotified)) /\ UNCHANGED <<c, d>>

-----------------------------------------------------------------------------
(* gap. a: a gap draft pinned on the wall. b: the wall exists. c: cuts    *)
(* sent. Walls changing does not clear a gap draft in syncFromEl.         *)

GapNext ==
    \/ ~a /\ b /\ a' = TRUE /\ UNCHANGED <<b, c, d, bad>>                   \* pin on the wall
    \/ b /\ b' = FALSE /\ UNCHANGED <<a, c, d, bad>>                        \* someone erases it
    \/ a /\ c < 1 /\ a' = FALSE /\ c' = c + 1                               \* finish the cut:
       /\ bad' = (bad \/ (~b /\ ~GapErrorShown)) /\ UNCHANGED <<b, d>>      \* wall_gapped

-----------------------------------------------------------------------------
(* rail. a: the server's order. b: the DOM order. c: "idle", "dragging",  *)
(* or "sent" (a reorder_floors on its way). d.orig: the order finishDrag   *)
(* compares and restores, taken at pointerdown. d.n: remote reorders.      *)
(* reorder_floors refuses only a different set of floors, and the change   *)
(* that made the set differ sends this page a notice that patches the rail,*)
(* so a refusal is not modelled apart from that notice.                    *)

Patched(o) == IF PatchReordersRail THEN o ELSE b

RailNext ==
    \/ c = "idle" /\ c' = "dragging" /\ d' = [d EXCEPT !.orig = b]
       /\ UNCHANGED <<a, b, bad>>
    \/ c = "dragging" /\ b' = Swap(b) /\ UNCHANGED <<a, c, d, bad>>         \* the slot moves
    \/ c = "dragging" /\ c' = (IF b # d.orig THEN "sent" ELSE "idle")       \* drop
       /\ UNCHANGED <<a, b, d, bad>>
    \/ c = "dragging" /\ c' = "idle" /\ b' = d.orig                         \* Escape: restoreOrder
       /\ UNCHANGED <<a, d, bad>>
    \/ c = "sent" /\ c' = "idle" /\ a' = b /\ UNCHANGED <<b, d, bad>>       \* the server takes it
    \/ d.n < 1 /\ a' = Swap(a) /\ b' = Patched(Swap(a))                     \* someone else reorders;
       /\ d' = [d EXCEPT !.n = @ + 1,                                         \* the notice patches
                         !.orig = IF DragFollowsPatch /\ c = "dragging" THEN Patched(Swap(a)) ELSE @]
       /\ UNCHANGED <<c, bad>>

-----------------------------------------------------------------------------
(* hover. a: hoveredId is set. b: the .is-list-hover class is on. c:      *)
(* re-renders so far.                                                      *)

HoverNext ==
    \/ ~a /\ a' = TRUE /\ b' = TRUE /\ UNCHANGED <<c, d, bad>>              \* pointerover
    \/ a /\ a' = FALSE /\ b' = FALSE /\ UNCHANGED <<c, d, bad>>             \* pointerout
    \/ a /\ UNCHANGED <<a, b, c, d, bad>>                                   \* over the same id:
                                                                            \* returns early
    \/ c < 1 /\ c' = c + 1 /\ b' = (UpdateReapplies /\ a)                   \* a patch rewrites the
       /\ UNCHANGED <<a, d, bad>>                                           \* group's class attribute

-----------------------------------------------------------------------------
(* scroll. a: "none", "mounted", or "gone". b: listeners on panes that    *)
(* outlive the hook. c: mounts so far.                                    *)

ScrollNext ==
    \/ a # "mounted" /\ c < 2 /\ a' = "mounted" /\ c' = c + 1
       /\ UNCHANGED <<b, d, bad>>
    \/ a = "mounted" /\ a' = "gone"                                         \* destroyed()
       /\ b' = (IF ListenersInsideHook THEN 0 ELSE b + 1) /\ UNCHANGED <<c, d, bad>>

-----------------------------------------------------------------------------
(* copy. a: data-state. b: the reset timer is armed. c: "mounted",        *)
(* "copying" (awaiting the clipboard), or "destroyed". d: copying when     *)
(* destroyed.                                                              *)

CopyNext ==
    \/ c = "mounted" /\ c' = "copying" /\ UNCHANGED <<a, b, d, bad>>        \* click
    \/ c = "copying" /\ d /\ c' = "destroyed"                               \* clipboard resolves
       /\ (IF CopyChecksDestroyed THEN UNCHANGED <<a, b, bad>>              \* after destroyed()
           ELSE a' = "copied" /\ b' = TRUE /\ bad' = TRUE)
       /\ UNCHANGED d
    \/ c = "copying" /\ ~d /\ c' = "mounted" /\ a' = "copied" /\ b' = TRUE /\ UNCHANGED <<d, bad>>
    \/ b /\ c # "destroyed" /\ ~d /\ a' = "idle" /\ b' = FALSE /\ UNCHANGED <<c, d, bad>>
    \/ c \in {"mounted", "copying"} /\ ~d                                   \* destroyed():
       /\ b' = FALSE /\ d' = (c = "copying")                                \* clearTimeout
       /\ c' = (IF c = "copying" THEN "copying" ELSE "destroyed") /\ UNCHANGED <<a, bad>>

-----------------------------------------------------------------------------
(* theme. a: localStorage phx:theme. b: each tab's data-theme. c: a       *)
(* storage event on its way to the tab. d: changes so far.                *)

ThemeNext ==
    \/ \E t \in Tabs, v \in {"system", "light", "dark"} :
         /\ d < 2 /\ v # a /\ d' = d + 1
         /\ a' = v /\ b' = [b EXCEPT ![t] = v]
         /\ c' = [u \in Tabs |-> IF u = t THEN c[u] ELSE StorageListener]
         /\ UNCHANGED bad
    \/ \E t \in Tabs : c[t] /\ b' = [b EXCEPT ![t] = a] /\ c' = [c EXCEPT ![t] = FALSE]
                       /\ UNCHANGED <<a, d, bad>>

-----------------------------------------------------------------------------
(* sw. a: pinventory caches present. b: the active worker's version. c:   *)
(* the deployed version. d: navigations answered from a cache while       *)
(* online.                                                                 *)

SwNext ==
    \/ c = 1 /\ c' = 2 /\ UNCHANGED <<a, b, d, bad>>                        \* deploy
    \/ b < c /\ b' = c                                                     \* install, then activate
       /\ a' = (IF ActivateDeletesOld THEN {c} ELSE a \cup {c})
       /\ UNCHANGED <<c, d, bad>>
    \/ d < 1 /\ d' = d + (IF NavigateNetworkFirst THEN 0 ELSE 1)            \* an online navigation
       /\ bad' = (bad \/ ~NavigateNetworkFirst) /\ UNCHANGED <<a, b, c>>

-----------------------------------------------------------------------------
Next ==
    CASE Region = "pan" -> PanNext
      [] Region = "draft" -> DraftNext
      [] Region = "gap" -> GapNext
      [] Region = "rail" -> RailNext
      [] Region = "hover" -> HoverNext
      [] Region = "scroll" -> ScrollNext
      [] Region = "copy" -> CopyNext
      [] Region = "theme" -> ThemeNext
      [] Region = "sw" -> SwNext

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-client-hooks.                   *)

TypeOK == bad \in BOOLEAN

\* pan: the canvas pans on click only while Space is down.
PanOnlyWhileSpaceDown == a => b

\* draft, gap: no in-progress drawing is thrown away or ignored without
\* telling the user.
NoSilentDraftLoss == ~bad

\* rail: with no drag and nothing in flight, the rail shows the server's order.
RailMatchesServer == c = "idle" => b = a

\* hover: while a row is hovered, its placement is highlighted.
HighlightMatchesHover == a => b

\* scroll: no listener outlives the hook on elements that stay.
NoListenerOutlivesHook == b = 0

\* copy: no timer or DOM write runs after destroyed().
NothingRunsAfterDestroy == ~bad

\* theme: with no storage event on its way, every tab shows the stored theme.
TabsAgreeWhenIdle == (\A t \in Tabs : ~c[t]) => (\A t \in Tabs : b[t] = a)

\* sw: online navigations are never answered from a cache, and after the
\* newest worker activates only its cache is left.
NavigationAlwaysFresh == ~bad
OldCachesGone == b = c => a = {c}
=============================================================================
