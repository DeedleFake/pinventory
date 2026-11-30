-------------------------- MODULE AccountSecurity --------------------------
(***************************************************************************)
(* The account's other security state machines, one part per run, picked *)
(* by Region:                                                              *)
(*   "sudo":     the 20-minute sudo window and UserLive.Settings handlers  *)
(*               that change the account or its users                      *)
(*   "sessions": user_tokens rows (session, passkey_login, change_email)   *)
(*               as a browser logs in, reauths, ages, and logs out         *)
(*   "api":      an API token and the MCP session that uses it             *)
(*   "signup":   registration's account-then-POST, and an invite consumed  *)
(*               by two people at once                                     *)
(*                                                                         *)
(* The boolean constants are code facts that scripts/check-passkey-        *)
(* ceremony reads from the code.                                           *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Region,
    Handlers,        \* Settings handle_event names that change something
    SudoChecked,     \* the handlers that check sudo?(socket) first
    Ids,             \* token row ids, each used once
    \* Logging in again as the same user (sudo reauth) deletes the
    \* browser's previous session token. FALSE: renew_session/2 is skipped
    \* for the same user and the old row stays valid until it expires.
    ReauthRetiresOldToken,
    \* Some code deletes user_tokens rows whose validity has run out.
    CleanupExpired,
    \* The MCP router's connect/2 looks the API token up on every request.
    ConnectChecksEachRequest,
    \* A registered account has a password, so a failed login POST after
    \* registration can be retried from the login page.
    RegistrationSetsPassword,
    \* register_user_with_invite re-reads the invite inside its transaction.
    InviteReReadsInTx

ASSUME Region \in {"sudo", "sessions", "api", "signup"} /\ SudoChecked \subseteq Handlers

VARIABLES
    \* sudo
    sudo, open,
    \* sessions
    rows, cur, used,
    \* api
    tokenValid, mcpOpen,
    \* signup
    account, loggedIn, posting, invite, checked,
    bad

vars == <<sudo, open, rows, cur, used, tokenValid, mcpOpen, account, loggedIn, posting,
          invite, checked, bad>>
sudoVars == <<sudo, open>>
sessionVars == <<rows, cur, used>>
apiVars == <<tokenValid, mcpOpen>>
signupVars == <<account, loggedIn, posting, invite, checked>>

Registrants == {"r1", "r2"}

Init ==
    /\ sudo = TRUE /\ open = FALSE
    /\ rows = [t \in Ids |-> "none"] /\ cur = 0 /\ used = {}
    /\ tokenValid = TRUE /\ mcpOpen = FALSE
    /\ account = FALSE /\ loggedIn = FALSE /\ posting = FALSE
    /\ invite = "pending" /\ checked = {}
    /\ bad = [noSudo |-> FALSE, revokedWorks |-> FALSE, inviteTwice |-> FALSE]

InSudo == Region = "sudo" /\ UNCHANGED <<sessionVars, apiVars, signupVars>>
InSessions == Region = "sessions" /\ UNCHANGED <<sudoVars, apiVars, signupVars, bad>>
InApi == Region = "api" /\ UNCHANGED <<sudoVars, sessionVars, signupVars>>
InSignup == Region = "signup" /\ UNCHANGED <<sudoVars, sessionVars, apiVars>>

-----------------------------------------------------------------------------
(* sudo                                                                    *)

\* handle_params/3: prepare_tab/1 loads the tab only in sudo mode.
OpenSettings == InSudo /\ ~open /\ sudo /\ open' = TRUE /\ UNCHANGED <<sudo, bad>>
\* Twenty minutes pass since the last password or passkey login.
SudoEnds == InSudo /\ sudo /\ sudo' = FALSE /\ UNCHANGED <<open, bad>>
\* Reauth on /user/log-in, which leaves Settings and comes back.
Reauth == InSudo /\ ~sudo /\ sudo' = TRUE /\ open' = FALSE /\ UNCHANGED bad

\* A handler on the open page. A checked one redirects to the login page
\* when sudo has ended; an unchecked one goes ahead.
Act(h) ==
    /\ InSudo /\ open
    /\ IF h \in SudoChecked /\ ~sudo
          THEN open' = FALSE /\ UNCHANGED bad
          ELSE /\ bad' = [bad EXCEPT !.noSudo = @ \/ ~sudo] /\ UNCHANGED open
    /\ UNCHANGED sudo

-----------------------------------------------------------------------------
(* sessions                                                                *)
(* rows[t]: "none" (no row), "valid", or "expired" (still a row, but      *)
(* past its validity, so lookups ignore it). cur: the browser's token.    *)

Fresh == Ids \ used

\* UserAuth.log_in_user/3 from signed out: a new session token.
LogIn ==
    /\ InSessions /\ cur = 0 /\ Fresh # {}
    /\ \E t \in Fresh : rows' = [rows EXCEPT ![t] = "valid"] /\ cur' = t /\ used' = used \cup {t}

\* log_in_user/3 while signed in as the same user: a sudo reauth.
ReLogIn ==
    /\ InSessions /\ cur # 0 /\ rows[cur] = "valid" /\ Fresh # {}
    /\ \E t \in Fresh :
         /\ rows' = [rows EXCEPT ![t] = "valid",
                                 ![cur] = IF ReauthRetiresOldToken THEN "none" ELSE @]
         /\ cur' = t /\ used' = used \cup {t}

\* A row's validity runs out (14 days for a session, minutes for the
\* others). Nothing changes in the table.
Age(t) == InSessions /\ rows[t] = "valid" /\ rows' = [rows EXCEPT ![t] = "expired"]
          /\ UNCHANGED <<cur, used>>

\* The browser finds its token no longer works and is signed out.
Dropped == InSessions /\ cur # 0 /\ rows[cur] # "valid" /\ cur' = 0 /\ UNCHANGED <<rows, used>>

\* log_out_user/1 deletes the browser's token.
LogOut == InSessions /\ cur # 0 /\ rows' = [rows EXCEPT ![cur] = "none"] /\ cur' = 0
          /\ UNCHANGED used

\* update_user_password/2 deletes every token of the user.
PasswordChange == InSessions /\ rows' = [t \in Ids |-> "none"] /\ cur' = 0 /\ UNCHANGED used

\* A cleanup of expired rows, if the code has one.
Cleanup(t) == InSessions /\ CleanupExpired /\ rows[t] = "expired"
              /\ rows' = [rows EXCEPT ![t] = "none"] /\ UNCHANGED <<cur, used>>

-----------------------------------------------------------------------------
(* api                                                                     *)

\* The agent's MCP client initializes a session with the bearer token.
McpConnect == InApi /\ tokenValid /\ ~mcpOpen /\ mcpOpen' = TRUE /\ UNCHANGED <<tokenValid, bad>>
\* revoke_api_token, revoke_all_api_tokens, or replace_api_token in Settings.
Revoke == InApi /\ tokenValid /\ tokenValid' = FALSE /\ UNCHANGED <<mcpOpen, bad>>
\* A tool call on the open session. Phantom.Plug runs router.connect/2 on
\* every request.
Request ==
    /\ InApi /\ mcpOpen
    /\ LET works == tokenValid \/ ~ConnectChecksEachRequest
       IN bad' = [bad EXCEPT !.revokedWorks = @ \/ (works /\ ~tokenValid)]
    /\ UNCHANGED <<tokenValid, mcpOpen>>

-----------------------------------------------------------------------------
(* signup                                                                  *)

\* UserLive.Registration or InviteRegistration: the account is created,
\* then trigger_submit posts the form to UserSessionController.
Register == InSignup /\ ~account /\ account' = TRUE /\ posting' = TRUE
            /\ UNCHANGED <<loggedIn, invite, checked, bad>>
PostLands == InSignup /\ posting /\ posting' = FALSE /\ loggedIn' = TRUE
             /\ UNCHANGED <<account, invite, checked, bad>>
\* The POST fails: the tab closes, the network drops, the CSRF token is stale.
PostFails == InSignup /\ posting /\ posting' = FALSE
             /\ UNCHANGED <<account, loggedIn, invite, checked, bad>>
PasswordLogIn == InSignup /\ account /\ ~loggedIn /\ ~posting /\ RegistrationSetsPassword
                 /\ loggedIn' = TRUE /\ UNCHANGED <<account, posting, invite, checked, bad>>

\* Two people register with the same invite link. get_pending_invite_by_token
\* runs first, outside the transaction ...
InviteCheck(r) == InSignup /\ r \notin checked /\ invite = "pending" /\ checked' = checked \cup {r}
                  /\ UNCHANGED <<account, loggedIn, posting, invite, bad>>
\* ... then the transaction inserts the user and marks the invite used.
InviteCommit(r) ==
    /\ InSignup /\ r \in checked
    /\ checked' = checked \ {r}
    /\ IF InviteReReadsInTx /\ invite # "pending"
          THEN UNCHANGED <<invite, bad>>
          ELSE /\ bad' = [bad EXCEPT !.inviteTwice = @ \/ invite = "used"]
               /\ invite' = "used"
    /\ UNCHANGED <<account, loggedIn, posting>>

-----------------------------------------------------------------------------
Next ==
    \/ OpenSettings \/ SudoEnds \/ Reauth \/ \E h \in Handlers : Act(h)
    \/ LogIn \/ ReLogIn \/ Dropped \/ LogOut \/ PasswordChange
    \/ \E t \in Ids : Age(t) \/ Cleanup(t)
    \/ McpConnect \/ Revoke \/ Request
    \/ Register \/ PostLands \/ PostFails \/ PasswordLogIn
    \/ \E r \in Registrants : InviteCheck(r) \/ InviteCommit(r)

Spec == Init /\ [][Next]_vars /\ \A t \in Ids : WF_vars(Cleanup(t))

-----------------------------------------------------------------------------
(* Rules. Each is checked by scripts/check-passkey-ceremony.               *)

TypeOK ==
    /\ rows \in [Ids -> {"none", "valid", "expired"}] /\ cur \in Ids \cup {0}
    /\ invite \in {"pending", "used"}

\* Nothing in Settings changes the account or its users outside sudo mode.
MutationsOnlyInSudo == ~bad.noSudo

\* After a reauth, only the browser's new session token works.
ReauthRetiresOld == \A t \in Ids : rows[t] = "valid" => t = cur

\* Every expired token row is deleted eventually. (Temporal.)
ExpiredRowsGoAway == \A t \in Ids : [](rows[t] = "expired" => <>(rows[t] = "none"))

\* A revoked API token stops working, even on an MCP session opened before.
RevokedTokenStopsWorking == ~bad.revokedWorks

\* A registered account always has a way to sign in.
AccountHasWayIn == account => (loggedIn \/ posting \/ RegistrationSetsPassword)

\* An invite registers at most one account.
InviteUsedOnce == ~bad.inviteTwice
=============================================================================
