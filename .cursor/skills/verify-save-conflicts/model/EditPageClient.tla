--------------------------- MODULE EditPageClient ---------------------------
(***************************************************************************)
(* What the browser and the server each believe about one Pinventory edit *)
(* page: the item, location, new-location (on /locations), and naming    *)
(* convention pages.                                                       *)
(*                                                                         *)
(* Four parts, one per run, picked by Region:                              *)
(*   "guard":   the UnsavedChanges hook (assets/js/hooks/                  *)
(*              unsaved_changes.js) and the page's dirty? assign that      *)
(*              drives it, against what the user has typed                 *)
(*   "focus":   the text in a focused field, which LiveView does not       *)
(*              patch, against the server's form after someone else saves  *)
(*   "panel":   the version-history panel's events, sent from the browser  *)
(*              and handled in order by the server                         *)
(*   "suggest": the item page's name suggestions and their hide timer      *)
(* The browser sends events in order and the server handles them in order *)
(* (one LiveView process, one socket); the browser shows a server change  *)
(* only once the reply for it arrives.                                     *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-save-conflicts *)
(* reads from the code.                                                    *)
(***************************************************************************)
EXTENDS Integers, Sequences, TLC

CONSTANTS
    Region,
    Vals,                   \* interchangeable field values, for "focus"
    \* -- guard --
    HasInvalidInput,        \* the page has quantity inputs that can hold text
                            \* that is not a number
    InvalidInputMarksDirty, \* such text makes dirty? true
    QueryLinks,             \* the page has patch links to itself with a new
                            \* query (?note=, ?version=)
    SamePagePrompts,        \* the hook treats a new query as leaving the page
    RearmAfterStay,         \* the hook re-arms itself when a confirmed link
                            \* keeps the page mounted
    BackWarns,              \* the hook warns on the browser's Back
    HasSuggestions,         \* the page has name suggestions that navigate
    SuggestionWarns,        \* picking one keeps the unsaved-changes warning
    \* -- focus --
    PatchesFocusedField,    \* a reload reaches a focused field the user
                            \* left alone (reconcile/2 pushes reload-field)
    \* -- panel --
    HistoryNilSafe,         \* compare_versions and set_diff_view cope with a
                            \* closed panel
    \* -- suggest --
    HideChecksRef           \* the hide message carries its timer ref and the
                            \* handler ignores an old one

ASSUME Region \in {"guard", "focus", "panel", "suggest"}

VARIABLES
    \* guard
    typed,      \* "none", "valid", or "invalid": the user's unsaved input
    srvDirty,   \* the page's dirty? assign (data-dirty on the hook element)
    hDirty,     \* the hook's this.dirty
    allowNext,  \* the hook's this.allowNext
    at,         \* "page" or "left"
    \* focus
    db, base, srv, br, brBase, focused, w,
    \* panel
    srvOpen, cliOpen, q,
    \* suggest
    sFocused, mbox, show, armed, refGen, gen,
    \* all
    crashed, bad

vars == <<typed, srvDirty, hDirty, allowNext, at, db, base, srv, br, brBase, focused, w,
          srvOpen, cliOpen, q, sFocused, mbox, show, armed, refGen, gen, crashed, bad>>
guardVars == <<typed, srvDirty, hDirty, allowNext, at>>
focusVars == <<db, base, srv, br, brBase, focused, w>>
panelVars == <<srvOpen, cliOpen, q>>
suggestVars == <<sFocused, mbox, show, armed, refGen, gen>>

V1 == CHOOSE v \in Vals : TRUE

Init ==
    /\ typed = "none" /\ srvDirty = FALSE /\ hDirty = FALSE /\ allowNext = FALSE /\ at = "page"
    /\ db = V1 /\ base = V1 /\ srv = V1 /\ br = V1 /\ brBase = V1 /\ focused = FALSE /\ w = 0
    /\ srvOpen = FALSE /\ cliOpen = FALSE /\ q = <<>>
    /\ sFocused = FALSE /\ mbox = <<>> /\ show = FALSE /\ armed = 0 /\ refGen = 0 /\ gen = 0
    /\ crashed = FALSE
    /\ bad = [leftUnwarned |-> FALSE, hidden |-> FALSE]

\* Each action runs only in its region's run and leaves the other regions
\* alone.
InGuard == Region = "guard" /\ UNCHANGED <<focusVars, panelVars, suggestVars, crashed>>
InFocus == Region = "focus" /\ UNCHANGED <<guardVars, panelVars, suggestVars, crashed>>
InPanel == Region = "panel" /\ UNCHANGED <<guardVars, focusVars, suggestVars, bad>>
InSuggest == Region = "suggest" /\ UNCHANGED <<guardVars, focusVars, panelVars, crashed, bad>>

-----------------------------------------------------------------------------
(* guard                                                                   *)

SrvDirty(t) == t = "valid" \/ (t = "invalid" /\ InvalidInputMarksDirty)
Armed == hDirty /\ ~allowNext

\* A phx-change or phx-click the server handles. assign_dirty/2 pushes
\* "unsaved-changes" only when dirty? flips, and the push sets the hook's
\* dirty and clears allowNext. Otherwise updated() runs syncFromEl(), which
\* copies data-dirty unless allowNext is set.
Edit(t) ==
    /\ InGuard
    /\ at = "page" /\ (t = "invalid" => HasInvalidInput)
    /\ typed' = t
    /\ srvDirty' = SrvDirty(t)
    /\ IF SrvDirty(t) # srvDirty
          THEN hDirty' = SrvDirty(t) /\ allowNext' = FALSE
          ELSE IF allowNext THEN UNCHANGED <<hDirty, allowNext>>
          ELSE hDirty' = SrvDirty(t) /\ UNCHANGED allowNext
    /\ UNCHANGED <<at, bad>>

\* how: "link" (a navigate link: the click handler), "tab" (closing the tab
\* or a full reload: beforeunload), "back" (the browser's Back to another
\* LiveView page: popstate). ok: the user's answer to the prompt.
Leave(how, ok) ==
    InGuard /\
    LET warns == Armed /\ (how = "back" => BackWarns)
    IN /\ at = "page"
       /\ IF warns
             THEN IF ok THEN at' = "left" /\ allowNext' = TRUE /\ hDirty' = FALSE
                  ELSE UNCHANGED <<at, allowNext, hDirty>>
             ELSE at' = "left" /\ UNCHANGED <<allowNext, hDirty>>
       /\ bad' = [bad EXCEPT !.leftUnwarned = @ \/ (~warns /\ typed # "none")]
       /\ UNCHANGED <<typed, srvDirty>>

\* A patch link to this page with a new query. isLeavingPage/1 compares
\* the search, so the hook may prompt; the page stays mounted either way.
QueryLink(ok) ==
    /\ InGuard
    /\ at = "page" /\ QueryLinks
    /\ IF SamePagePrompts /\ Armed /\ ok
          THEN IF RearmAfterStay THEN UNCHANGED <<hDirty, allowNext>>
               ELSE allowNext' = TRUE /\ hDirty' = FALSE
          ELSE UNCHANGED <<hDirty, allowNext>>
    /\ UNCHANGED <<typed, srvDirty, at, bad>>

\* select_suggestion navigates to the suggested item, asking first when
\* SuggestionWarns. typed stands for edits other than the name.
Suggestion ==
    /\ InGuard
    /\ at = "page" /\ HasSuggestions
    /\ at' = "left"
    /\ bad' = [bad EXCEPT !.leftUnwarned = @ \/ (~SuggestionWarns /\ typed # "none")]
    /\ UNCHANGED <<typed, srvDirty, hDirty, allowNext>>

GuardNext ==
    \/ \E t \in {"none", "valid", "invalid"} : Edit(t)
    \/ \E how \in {"link", "tab", "back"}, ok \in BOOLEAN : Leave(how, ok)
    \/ \E ok \in BOOLEAN : QueryLink(ok)
    \/ Suggestion

-----------------------------------------------------------------------------
(* focus                                                                   *)
(* base: the saved value the page's form starts from. srv: the form value *)
(* on the server. br: the text in the browser. brBase: the saved value    *)
(* the browser text was last set from. w: someone else's saves.           *)

Focus ==
    InFocus /\ ~focused /\ focused' = TRUE /\ UNCHANGED <<db, base, srv, br, brBase, w, bad>>
Blur ==
    InFocus /\ focused /\ focused' = FALSE /\ UNCHANGED <<db, base, srv, br, brBase, w, bad>>

\* Typing sends phx-change with the browser's whole text.
Type(v) ==
    /\ InFocus
    /\ focused /\ v # br
    /\ br' = v /\ srv' = v
    /\ UNCHANGED <<db, base, brBase, focused, w, bad>>

OtherSave(v) ==
    /\ InFocus
    /\ w < 2 /\ v # db
    /\ db' = v /\ w' = w + 1
    /\ UNCHANGED <<base, srv, br, brBase, focused, bad>>

\* The LiveEdits notice: reconcile/2 reloads a clean field. LiveView does
\* not patch a focused field, so only reload-field can update it.
Notice ==
    /\ InFocus
    /\ db # base /\ srv = base
    /\ base' = db /\ srv' = db
    /\ IF ~focused \/ PatchesFocusedField
          THEN br' = db /\ brBase' = db
          ELSE UNCHANGED <<br, brBase>>
    /\ UNCHANGED <<db, focused, w, bad>>

\* A save whose stale check passes. The user's text was typed on top of
\* brBase; if that is not the saved value being replaced, the user never
\* saw what they overwrote.
Save ==
    /\ InFocus
    /\ srv # base /\ db = base
    /\ db' = srv /\ base' = srv /\ brBase' = srv
    /\ bad' = [bad EXCEPT !.hidden = @ \/ brBase # base]
    /\ UNCHANGED <<srv, br, focused, w>>

FocusNext ==
    \/ Focus \/ Blur \/ Notice \/ Save
    \/ \E v \in Vals : Type(v) \/ OtherSave(v)

-----------------------------------------------------------------------------
(* panel                                                                   *)
(* srvOpen: the server's history assign is set. cliOpen: the browser shows *)
(* the panel. q: events on their way to the server.                        *)

Send(e) == /\ ~crashed /\ Len(q) < 2 /\ q' = Append(q, e) /\ UNCHANGED <<srvOpen, cliOpen, crashed>>

\* A history link (patch to ?note= or ?version=); Escape, click-away, or
\* the close button (JS.patch back); a change of the compare selects or
\* the diff view.
CliOpen ==
    InPanel /\ ~cliOpen /\ Send("open")
CliClose ==
    InPanel /\ cliOpen /\ Send("close")
CliCompare ==
    InPanel /\ cliOpen /\ Send("compare")

Handle ==
    /\ InPanel
    /\ ~crashed /\ q # <<>>
    /\ LET e == Head(q) IN
       IF e = "compare" /\ ~srvOpen /\ ~HistoryNilSafe
          THEN crashed' = TRUE /\ UNCHANGED <<srvOpen, cliOpen>>
          ELSE LET o == IF e = "open" THEN TRUE ELSE IF e = "close" THEN FALSE ELSE srvOpen
               IN srvOpen' = o /\ cliOpen' = o /\ UNCHANGED crashed
    /\ q' = Tail(q)

PanelNext == CliOpen \/ CliClose \/ CliCompare \/ Handle

-----------------------------------------------------------------------------
(* suggest                                                                 *)
(* sFocused: the name field has focus in the browser. mbox: the page's    *)
(* mailbox: "focus", "blur", and <<"hide", g>> from the timer. armed: the *)
(* generation of a timer that has not fired, or 0. refGen: the generation *)
(* in :hide_suggestions_ref, or 0.                                         *)

Put(m) == Len(mbox) < 3 /\ mbox' = Append(mbox, m)

CliFocusName ==
    InSuggest /\ ~sFocused /\ sFocused' = TRUE /\ Put("focus")
                /\ UNCHANGED <<show, armed, refGen, gen>>
CliBlurName ==
    InSuggest /\ sFocused /\ sFocused' = FALSE /\ Put("blur")
               /\ UNCHANGED <<show, armed, refGen, gen>>

\* Process.send_after/3 fires; Process.cancel_timer/1 after this point
\* cannot take the message back.
Fire ==
    InSuggest /\ armed # 0 /\ Put(<<"hide", armed>>) /\ armed' = 0
        /\ UNCHANGED <<sFocused, show, refGen, gen>>

HandleName ==
    /\ InSuggest
    /\ mbox # <<>>
    /\ LET m == Head(mbox) IN
       CASE m = "focus" ->
              \* name_focus: cancel_hide_suggestions, show
              show' = TRUE /\ armed' = 0 /\ refGen' = 0 /\ UNCHANGED gen
         [] m = "blur" ->
              \* name_blur: cancel, then a new timer
              gen < 3 /\ gen' = gen + 1 /\ armed' = gen + 1 /\ refGen' = gen + 1
              /\ UNCHANGED show
         [] OTHER ->
              \* handle_info(:hide_name_suggestions): clear_suggestions
              IF HideChecksRef /\ m[2] # refGen
                 THEN UNCHANGED <<show, armed, refGen, gen>>
                 ELSE show' = FALSE /\ armed' = 0 /\ refGen' = 0 /\ UNCHANGED gen
    /\ mbox' = Tail(mbox)
    /\ UNCHANGED sFocused

SuggestNext == CliFocusName \/ CliBlurName \/ Fire \/ HandleName

-----------------------------------------------------------------------------
Next == GuardNext \/ FocusNext \/ PanelNext \/ SuggestNext

Spec == Init /\ [][Next]_vars

Symmetry == Permutations(Vals)

-----------------------------------------------------------------------------
(* Properties. Each is checked by scripts/check-save-conflicts.            *)

TypeOK ==
    /\ typed \in {"none", "valid", "invalid"} /\ at \in {"page", "left"}
    /\ {srvDirty, hDirty, allowNext, focused, srvOpen, cliOpen, sFocused, show, crashed} \subseteq BOOLEAN
    /\ {db, base, srv, br, brBase} \subseteq Vals
    /\ Len(q) <= 2 /\ Len(mbox) <= 3

\* While the user is on the page, the hook is armed exactly when they have
\* unsaved input.
GuardMatchesUnsaved == at = "page" => (Armed <=> typed # "none")

\* Leaving with unsaved input always asks first.
LeavingWithUnsavedWarns == ~bad.leftUnwarned

\* Once the user is out of a field, it shows the server's value.
BrowserShowsServerText == focused \/ br = srv

\* No save replaces someone else's saved value with text typed on top of
\* an older one.
SaveNeverHidesOthersChange == ~bad.hidden

\* No order of panel events crashes the page.
PageNeverCrashes == ~crashed

\* Once every event is handled, a focused name field shows its suggestions.
SuggestionsShowWhileFocused == (mbox = <<>> /\ sFocused) => show
=============================================================================
