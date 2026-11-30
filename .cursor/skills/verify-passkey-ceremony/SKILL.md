---
name: verify-passkey-ceremony
description: Model-check Pinventory's account security state machines: passkey ceremonies (passkey sign-in, sudo reauth with a passkey, adding a passkey in settings) with reconnects and tab switches, the one-time login token that turns a passkey sign-in into a session, the sudo window over every Settings handler, session and one-time token rows, API tokens on an open MCP session, and registration and invite consumption, using TLA+ models whose guard settings are read from the code. Use when a change touches UserLive.Login, UserLive.Settings (any handle_event, handle_params, load_tab, sudo?), UserLive.Registration or InviteRegistration, @passkey_ceremony, Accounts passkey, session token, invite, API token, or password functions, UserToken, UserAuth log_in_user, create_or_extend_session, renew_session, UserSessionController, McpRouter.connect, or assets/js/hooks/passkey.js, or when running /verify-passkey-ceremony.
---

# Verify passkey ceremony

Two TLA+ models. `model/PasskeyCeremony.tla` checks that a passkey challenge is accepted at most once, a sudo reauth never switches the signed-in user, a login token works once and only in the browser it was minted for, a passkey is added only in sudo mode, the passkey button never stays stuck, and a passkey prompt the user completes is not refused, even across a reconnect. `model/AccountSecurity.tla` checks the rest of the account's security state: the sudo window, token rows, API tokens, and sign-up. TLC, the TLA+ model checker, tries every order of the steps below within the bounds.

The LiveView holds one ceremony in `@passkey_ceremony` and handles one event at a time. The browser and the LiveView each send on the socket without waiting for the other side, so a second click can reach the server before the reply that disables the button reaches the browser. A passkey sign-in ends with a token: the LiveView mints it, the page posts it with `phx-trigger-action`, and `UserSessionController.create_from_passkey/2` turns it into a session.

## Run it

From the repo root:

```bash
./.cursor/skills/verify-passkey-ceremony/scripts/check-passkey-ceremony
```

It needs Java 11 or newer, `perl`, and `curl`. It shares `tla2tools.jar` 1.7.4 in `~/.cache/pinventory/` with `verify-save-conflicts`, and downloads and checks it the same way. All runs take about 15 seconds on 8 cores. Output and counterexamples go to `tmp/verify-passkey-ceremony/`.

To check one rule of one run alone, ignoring the known findings list:

```bash
./.cursor/skills/verify-passkey-ceremony/scripts/check-passkey-ceremony --only login:CeremonyUsedOnce
```

`PasskeyCeremony.tla` runs once per page:

- `login`: `UserLive.Login` signed out. Any user's passkey may answer.
- `reauth`: `UserLive.Login` while signed in, for sudo mode. Only the session user's passkeys should work.
- `register`: `UserLive.Settings` adding a passkey. The session starts in sudo mode and sudo can run out at any step.

`AccountSecurity.tla` runs once per part:

- `sudo`: the Settings page open while the 20-minute sudo window ends, and every handler that changes something.
- `sessions`: `user_tokens` rows for one browser that logs in, reauths, ages, logs out, and changes its password. The session, `passkey_login`, and `change_email` contexts behave alike here.
- `api`: an API token revoked while an MCP session that used it is open.
- `signup`: registration's create-then-POST, and two people registering with one invite.

## What it checks

| Rule | Runs | Plain meaning | Harm when broken |
|---|---|---|---|
| `CeremonyUsedOnce` | all | A challenge is accepted at most once, even if the same response arrives twice. | A captured or retried assertion signs in again or adds a passkey again. Synced passkeys report sign count 0, so `advance_sign_count/2` does not stop this. |
| `ReauthStaysSessionUser` | reauth | A sudo reauth never leaves the browser signed in as someone other than the session user. | Reauth on a shared machine swaps the session to another account. |
| `TokenWorksOnce` | login, reauth | A login token makes a session at most once. | A leaked or replayed token posts a second login. |
| `TokenStaysInBrowser` | login, reauth | A login token works only in the browser it was minted for. | A token copied from the page or logs signs in another browser. |
| `PasskeyAddedOnlyInSudo` | register | A passkey is stored only while the session is in sudo mode. | Someone at an unlocked session adds their own passkey to the account without the password. |
| `ButtonNeverStuck` | all | With nothing in flight, no prompt open, and the button on screen, the button is enabled and no ceremony is held. | The passkey button stays disabled until reload. |
| `PromptSurvivesReconnect` | all | A prompt the user completes works even if the socket reconnected while it was open. | "Passkey sign-in failed" after a network blip during the prompt. |
| `CompletedPromptWorks` | all | When the user completes the prompt with their own passkey, and it arrives once, it is accepted (unless sudo ran out on the register page). | "Passkey sign-in failed" or "Could not add passkey." after the user did everything right. |

`AccountSecurity.tla`:

| Rule | Run | Plain meaning | Harm when broken |
|---|---|---|---|
| `MutationsOnlyInSudo` | sudo | Nothing in Settings changes the account or its users outside sudo mode. | Someone at a stale, unlocked Settings tab creates or revokes invites without the password. |
| `ReauthRetiresOld` | sessions | After a reauth, only the browser's new session token works. | A session token copied before the reauth keeps working for up to 14 days. |
| `ExpiredRowsGoAway` | sessions | Every expired token row is deleted eventually (a temporal property). | `user_tokens` grows forever with dead session, passkey login, and email change rows. |
| `RevokedTokenStopsWorking` | api | A revoked API token stops working, even on an MCP session opened before. | A revoked agent keeps changing the inventory. |
| `AccountHasWayIn` | signup | A registered account always has a way to sign in. | An account exists that nobody can use, and the email is taken. |
| `InviteUsedOnce` | signup | An invite registers at most one account. | One shared link makes two accounts. |

## Read the result

- `PASS <run>: ...` lists every rule that held in every reachable state of that run.
- `FAIL <run>:<rule>` means a new break. Open the `.out` file it names. Its `State N:` lines are the steps.
- `KNOWN FINDING still present` is expected for the findings below. The check exits 0 when only those fail.
- `FIXED? <run>:<rule> now passes` means the model no longer finds that break. Confirm the fix with a test, then remove it from `KNOWN_FINDINGS` in the script and from Findings below. The check exits 1 until you do.
- `TOOL ERROR` means TLC did not finish. Read the `.out` file.

TLC stops at the first broken rule of a run. When a run fails, rerun the other rules of that run with `--only` to see whether they hold.

Read every result with the `/statechart` skill. It turns a violation into its shortest path in plain words. On a pass it draws how the ceremony moves between states.

## Real bug or modeling error

The script prints `code facts` first. Each is a model constant read from the code by a regex in the script. A regex that stops matching turns its fact FALSE. Page facts are read per run: `login` and `reauth` from `login.ex` (`passkey_start`, `passkey_assertion`), `register` from `settings.ex` (`passkey_register`, `passkey_attestation`).

| Constant | TRUE when the code has |
|---|---|
| `StartIgnoredWhilePending` | the start handler doing nothing while `@passkey_ceremony` is set. FALSE today: a second start replaces the pending ceremony |
| `ConsumesCeremony` | the response handler setting `@passkey_ceremony` to nil before its `with`, so every attempt uses the ceremony up |
| `CancelClears` | `passkey_cancel` setting `@passkey_ceremony` to nil |
| `ReauthBindsUser` | `passkey_start` passing `[user: current_scope.user]` when `reauth?`, and `finish_passkey_authentication/2` checking `is_nil(bound_user_id) or cred.user_id == bound_user_id` |
| `ControllerChecksSessionUser` | `create_from_passkey/2` calling `passkey_failed/1` when the token's user is not the session user |
| `TokenOneTime` | `consume_passkey_login_token/2` requiring `{1, _}` from the `Repo.delete_all` of the row |
| `TokenBound` | `UserToken.passkey_login_hash/2` hashing the browser binding into the token hash, and the controller passing `get_session(conn, :passkey_binding)` |
| `SudoAtStart` | `passkey_register` checking `sudo?(socket)` before it begins |
| `SudoAtFinish` | `passkey_attestation` starting its `with` on `true <- sudo?(socket) \|\| :sudo` |
| `ReconnectKeepsCeremony` | `login.ex` and `settings.ex` reading the ceremony back from the session. FALSE today: it lives only in socket assigns |
| `TabSwitchClearsCeremony` | `load_tab/2` or `handle_params/3` in `settings.ex` setting `:passkey_ceremony` to nil. FALSE today |
| `SudoChecked` | the set of Settings handlers in `HANDLERS` (in the script) whose `handle_event` clause calls `sudo?(socket)`. Today every one except `generate` and `revoke` |
| `ReauthRetiresOldToken` | `UserAuth.create_or_extend_session/3` deleting the old session token. FALSE today |
| `CleanupExpired` | any function under `lib/` that calls `Repo.delete_all` and `ago(`. FALSE today |
| `ConnectChecksEachRequest` | `McpRouter.connect/2` calling `Accounts.fetch_scope_for_api_token/1`, and `Phantom.Plug` (in `deps/`) calling `router.connect(conn)` per request |
| `RegistrationSetsPassword` | `User.registration_changeset/3` casting `:password` and calling `validate_password` |
| `InviteReReadsInTx` | `register_user_with_invite/2` calling `get_pending_invite_by_token/1` again first inside `Repo.transact` |

`ReauthStaysSessionUser` has two guards, `ReauthBindsUser` and `ControllerChecksSessionUser`. Either one alone keeps it passing, so it fails only when both are gone. A FALSE on one of them is still a lost layer: read the change.

When a rule fails:

1. A fact flipped, and the change meant to remove or move that guard. If the guard is gone, the failure is real. If it moved or was renamed, update its regex and rerun.
2. A fact flipped by accident, for example after a reformat. Fix the regex.
3. No fact changed, but a rule fails. The change altered behavior that the model describes as fixed. Find the action in the table below, compare it with the code, and update the model to match the code. Never loosen a rule to make it pass.

Replay a counterexample against the real code before calling it a bug. `Pinventory.SoftAuthenticator` in `test/support` signs real assertions, so a LiveView test can send `render_hook(view, "passkey_start", %{})` twice and then answer the first challenge with `render_hook(view, "passkey_assertion", ...)`.

## Where the models come from

### PasskeyCeremony.tla

A challenge is a number. An assertion passes `Wax` only for the challenge it was signed for. Users are `Me` (the session user on reauth and register) and `Other`.

| Model action | Code |
|---|---|
| `Click` | the passkey button, `phx-click` with `disabled={@passkey_ceremony != nil}`. A click can land before the reply that disables it |
| `Receive` | the browser applying a reply. `assets/js/hooks/passkey.js` runs `navigator.credentials.get` or `create` on `passkey:authenticate` or `passkey:register`. The browser rejects a second request while one is open, and the hook sends `passkey_cancel` |
| `Complete` | the user finishing the prompt: the hook sends `passkey_assertion` or `passkey_attestation` |
| `Dismiss` | the user closing the prompt or it timing out: the hook sends `passkey_cancel` |
| `Resend` | the same response arriving again, for a replay. LiveView does not resend events by itself |
| `Expire` | sudo mode ending (`sudo?/1` turns false after 20 minutes or when the session token goes) |
| `Start` | `handle_event("passkey_start")` with `Accounts.begin_passkey_authentication/1` (bound to the session user on reauth), or `handle_event("passkey_register")` with `sudo?/1`, `require_sudo_redirect/1`, `Accounts.begin_passkey_registration/1` |
| `Respond` | `handle_event("passkey_assertion")`: clear `@passkey_ceremony`, `Accounts.finish_passkey_authentication/2`, `Accounts.mint_passkey_login_token/2`. Or `handle_event("passkey_attestation")`: clear, `sudo?/1`, `Accounts.finish_passkey_registration/4` |
| `Cancel` | `handle_event("passkey_cancel")` |
| `Reconnect` | the socket dropping and LiveView rejoining: a new process runs `mount/3` with `@passkey_ceremony` nil, and messages on the old socket are lost. The browser's prompt stays open and the hook still sends its result |
| `TabAway`, `Tab`, `TabBack` | register: another Settings tab (a patch, `handle_params/3` and `load_tab/2`). The Passkeys section renders only under `:edit`, so its hook is destroyed and a `push_event` that arrives later has no listener. Only while no prompt is open, since the prompt is modal |
| `Post` | `phx-trigger-action` posting the token to `UserSessionController.create_from_passkey/2`: `Accounts.consume_passkey_login_token/2`, which checks `UserToken.passkey_login_hash/2`, then the session user check and `UserAuth.log_in_user/3`. `from = "elsewhere"` is a leaked token posted by another browser |

Ghost variables exist only for checking: `accepted` is the challenges already accepted, and `bad` records which rule a step broke. `bad.replayed` notes that a resent response was handled. From then on `CompletedPromptWorks` is not judged, because the handler clears whatever ceremony is pending before it checks the response, so a stale resend uses up the current ceremony. That is fail-closed and needs a duplicate event, which LiveView does not send.

### AccountSecurity.tla

| Model action | Code |
|---|---|
| `OpenSettings`, `SudoEnds`, `Reauth` | `prepare_tab/1` needing `sudo?/1`, `Accounts.sudo_mode?/2` after 20 minutes, a reauth on `/user/log-in` |
| `Act(h)` | `handle_event(h)` in `settings.ex`; a checked one calls `require_sudo_redirect/1` when `sudo?/1` is false |
| `LogIn`, `ReLogIn` | `UserAuth.log_in_user/3` and `create_or_extend_session/3`; for the same user `renew_session/2` returns the conn as it is |
| `Age`, `Dropped`, `Cleanup` | a row's validity running out (only the lookup queries check it), the browser signed out, a cleanup job if any |
| `LogOut`, `PasswordChange` | `log_out_user/1`, `Accounts.update_user_password/2` and `update_user_and_delete_all_tokens/1` |
| `McpConnect`, `Revoke`, `Request` | the MCP client's `initialize`, `revoke_api_token`/`revoke_all_api_tokens`/`replace_api_token`, a tool call through `Phantom.Plug`, which runs `McpRouter.connect/2` each time |
| `Register`, `PostLands`, `PostFails`, `PasswordLogIn` | `Registration` and `InviteRegistration` creating the account, then `trigger_submit` posting to `UserSessionController`; the login page |
| `InviteCheck`, `InviteCommit` | `register_user_with_invite/2`: the check outside the transaction, then `Repo.transact` with the re-read, `Repo.insert`, and `Invite.use_changeset/2` |

## Bounds and assumptions

- At most 2 challenges per run (`MaxC = 2`), at most 2 messages in flight each way (`MaxMsgs = 2`), at most 2 tokens (`StateBound`).
- One browser tab per run. Another browser appears only as the poster of a leaked token.
- Events and replies each arrive in order.
- `Wax` accepts exactly the right signature for the right challenge, and `advance_sign_count/2` is not modeled, as with a synced passkey (sign count 0).
- At most one reconnect or tab switch per run.
- `AccountSecurity`: one browser and three token ids in `sessions`, each used once; one API token; two registrants. Time is abstract: a row ages in one step. API tokens surviving a password change or passkey removal is policy, so no rule checks it.

## Not covered

- The password login form, magic links, and remember-me cookies.
- `passkey_unsupported`, passkey revoke and rename, and the duplicate-passkey error.
- `Wire.assertion/1` and `Wire.attestation/1` decoding, `passkey_codec.js`, and the WebAuthn checks inside `Wax` (origin, RP ID, user verification).
- Challenge expiry, and how long each token context lasts.
- The Settings invite list and the latest invite link going stale. `verify-live-views` covers those.
- Anything beyond the bounds above.

## Findings

Each finding is in `KNOWN_FINDINGS` in the script, as `run:rule`.

- `login:CompletedPromptWorks`, `reauth:CompletedPromptWorks`, `register:CompletedPromptWorks`. The user double-clicks the passkey button. Both `passkey_start` events reach the LiveView before the reply that disables the button. The second start replaces `@passkey_ceremony` with a new challenge. The browser opens the first prompt and rejects the second request, so the hook sends `passkey_cancel`, which clears the ceremony. The user completes the first prompt, and `passkey_assertion` finds no ceremony: "Passkey sign-in failed". Without the browser's rejection, the first prompt's assertion fails against the second challenge. Fails closed, so no security impact, but the user must press the button again. Since dd8083e (#14), on both pages. A scratch LiveView test confirmed the server side. That a fast double click sends two events is inferred from the `disabled` attribute being the only guard.

- `login:PromptSurvivesReconnect`, `reauth:PromptSurvivesReconnect`, `register:PromptSurvivesReconnect`. The user presses the passkey button and the prompt opens. The socket drops and LiveView reconnects: the new process's `mount/3` starts with `@passkey_ceremony` nil. The user completes the prompt, the hook sends `passkey_assertion` (or `passkey_attestation`) to the new process, and it finds no ceremony: "Passkey sign-in failed". The user must press the button again.
- `register:ButtonNeverStuck`. The user presses "Add passkey" and opens another Settings tab before the reply arrives. The Passkeys section is not rendered there, so its hook is destroyed, and the `passkey:register` push arrives with no listener. `load_tab/2` does not clear `@passkey_ceremony`. Back on the Passkeys tab the button renders `disabled={@passkey_ceremony != nil}` and stays disabled until reload.
- `sudo:MutationsOnlyInSudo`. The user opens Settings in sudo mode and leaves the tab open. Twenty minutes later `sudo?/1` is false, but `handle_event("generate")` and `handle_event("revoke")` never call it, so the stale tab still creates and revokes invites. Every other handler in the list checks.
- `sessions:ReauthRetiresOld`. The user is signed in and reauths for sudo. `create_or_extend_session/3` mints a new token, but `renew_session/2` skips the same user and nothing deletes the old token, so its row stays valid until it expires. This is the `phx.gen.auth` default.
- `sessions:ExpiredRowsGoAway`. A token row expires. Only the validity queries look at its age; no code deletes expired rows, so it stays forever. The same holds for `passkey_login` and `change_email` rows that are never used.

## Coverage

Sync commit: `f2154b6fd6e95309198b2a5aa338521208772306`

Move the sync commit forward only after you confirm, at the new commit, that the model and the code facts still describe the code below. The script lists covered files changed since the sync commit.

- `lib/pinventory_web/live/user_live/login.ex`: `handle_event/3` for `passkey_start`, `passkey_assertion`, `passkey_cancel`, the passkey button's `disabled` attribute in `render/1`
- `lib/pinventory_web/live/user_live/settings.ex`: `mount/3`, `handle_params/3`, `prepare_tab/1`, `load_tab/2`, every `handle_event/3` in the script's `HANDLERS` and `passkey_cancel`, `sudo?/1`, `require_sudo_redirect/1`
- `lib/pinventory_web/live/user_live/registration.ex`: the save handler and `trigger_submit`
- `lib/pinventory_web/live/user_live/invite_registration.ex`: the save handler and `trigger_submit`
- `lib/pinventory_web/user_auth.ex`: `log_in_user/3`, `log_out_user/1`, `create_or_extend_session/3`, `renew_session/2`
- `lib/pinventory/accounts/user.ex`: `registration_changeset/3`
- `lib/pinventory_web/mcp_router.ex`: `connect/2`
- `lib/pinventory/accounts.ex`: `register_user_with_invite/2`, `get_pending_invite_by_token/1`, `sudo_mode?/2`, `update_user_password/2`, `update_user_and_delete_all_tokens/1`, `fetch_scope_for_api_token/1`, `begin_passkey_authentication/1`, `finish_passkey_authentication/2`, `begin_passkey_registration/1`, `finish_passkey_registration/4`, `mint_passkey_login_token/2`, `consume_passkey_login_token/2`
- `lib/pinventory/accounts/user_token.ex`: `build_passkey_login_token/2`, `verify_passkey_login_token_query/2`, `passkey_login_hash/2`
- `lib/pinventory_web/controllers/user_session_controller.ex`: `create_from_passkey/2`
- `assets/js/hooks/passkey.js`: the `passkey:authenticate` and `passkey:register` handlers
