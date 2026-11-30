# Log in

Log in lets a returning user open the app with email and password, or with a passkey enrolled in Settings. With no users, `/user/log-in` sends the browser to first-account registration. Launch seeds a user, so the default verification instance shows the password form.

## Sub-features

- `login-form` shows Email, Password, and Keep me logged in for 14 days when users exist.
- `login-success` posts `#login_form_password` and lands on the page that sent you to log in (`/locations` if you opened it logged out), else Items.
- `login-passkey` shows `#passkey-login-button` with `Log in with a passkey`. It opens the browser's passkey prompt and lands on Items. The button disables while a prompt is open. A second start that still reaches the server is ignored, so the open prompt still works. A prompt opened before a LiveView reconnect still logs in after it.
- `login-fail` keeps the user on `/user/log-in` with flash `Invalid email or password` and the email field still filled.
- `login-closed-register` redirects `/user/register` to log in once a user exists.
- `login-required` sends `/` to `/user/log-in` when there is no session.
- `login-reauth` is the sudo prompt. Opening `/user/settings` after 20 minutes without a login shows `/user/log-in` with heading `Confirm your password`, `#user_email` disabled, no `#user_remember_me`, and `Confirm` and `Confirm with a passkey` buttons. Confirming replaces the session token: the old `users_tokens` session row is deleted and a new one is inserted, so a copy of the old cookie stops working.

## How to get to it (user POV)

- Open `/user/log-in`.
- Open `/` while logged out.
- Open `/user/register` after the first account exists.
- Open any app path logged out (`/locations`). Log in sends you back there.

## Driving it with verify-pinventory

Preconditions:

- `verify-pinventory doctor` reports `http://127.0.0.1:4010` and user `verify@example.com`.
- Browser has no Pinventory session (fresh launch, or the login page after logout).

- **Closed registration.** Open register. Run `verify-pinventory browser goto /user/register`. The heading is `Log in` or the flash includes `Registration is closed`. `#registration_form` is absent.
- **Login required.** Open home logged out. Run `verify-pinventory browser goto /`. The URL is `/user/log-in` and `#login_form_password` is visible. `#app-nav` is absent.
- **Form.** Confirm fields. Run `verify-pinventory browser exists '#user_email'` and `verify-pinventory browser exists '#user_password'` and `verify-pinventory browser exists '#user_remember_me'`. Form text includes `Keep me logged in for 14 days`. HTML for `#user_remember_me` includes `checked=""`. Do not trust `browser attr … checked` (empty string and missing both print blank).
- **Passkey button.** Run `verify-pinventory browser exists '#passkey-login-button'`. Text includes `Log in with a passkey`. Do not click it from `browser`; on `127.0.0.1` the prompt fails at once with `SecurityError`.
- **Passkey ceremonies.** Run `node ./.cursor/skills/verify-pinventory/scripts/passkey-check.mjs`. Every line prints `ok`: enroll, Add passkey re-enabled after a tab switch, a second passkey start ignored, a prompt that survives a reconnect, and passkey sudo. Exit code is 0. See Helpers in the skill body.
- **Bad password.** Fill and submit. Run `verify-pinventory browser fill '#user_email' 'verify@example.com'`, `verify-pinventory browser fill '#user_password' 'wrong-password'`, `verify-pinventory browser click '#login_form_password button'`. Wait for `#flash-error`. Text includes `Invalid email or password`. `#items-page` is absent and `#user_email` still has `verify@example.com`.
- **Good password.** Run `verify-pinventory browser login`. `#items-page` is visible. Heading text is `Items`. `#nav-items` has `aria-current="page"`.
- **Return to.** Logged out, run `verify-pinventory browser goto /locations`. Fill `#user_email` / `#user_password` and click `#login_form_password button` by hand (`browser login` waits for `#items-page`). `#locations-page` is visible, `#items-page` is absent.
- **Sudo prompt.** At least 20 minutes after login, run `verify-pinventory browser goto /user/settings`. To skip the wait, age the session in the disposable database first: `verify-pinventory sqlite "update users_tokens set authenticated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now', '-30 minutes') where context = 'session';"`. `#settings-page` is absent. Heading is `Confirm your password` and `browser enabled '#user_email'` prints `disabled`. Run `verify-pinventory sqlite "select hex(token) from users_tokens where context = 'session';"` before and after. Fill `#user_password` and click `#login_form_password button`. The browser lands on `/user/settings`, and the session row has a new token.
- **Proof.** Run `verify-pinventory browser screenshot log-in/items.png` and `verify-pinventory browser html log-in/items.html`. Both show `Items` and `#app-nav`.

## Gotchas

- Launch always inserts `verify@example.com`. First-account `#registration_form` is not reachable on a launched instance. Prove that path only on a database with zero users, which this harness does not create.
- Login is a LiveView that then POSTs `#login_form_password` to `/user/log-in`. Wait for `#items-page`, not for the button click to finish.
- `a[aria-label="Log out"]` ends the session and lands on `/user/log-in`.
- Settings later needs sudo mode. A login from this recipe starts that window (20 minutes).
- `Keep me logged in for 14 days` is checked by default (`#user_remember_me`).
- Passkeys need the origin the RP id names, `http://localhost:<port>`, not `127.0.0.1`, and an authenticator. `passkey-check.mjs` runs in its own incognito context on `localhost` with a Chromium virtual authenticator. That authenticator lasts only as long as one CDP session, so the harness `browser` commands cannot drive a ceremony.
- Each `passkey-check.mjs` run enrolls one more passkey on `verify@example.com`, so `#passkeys-empty` is gone afterwards.
- Expired `users_tokens` rows (sessions past 14 days, email-change tokens, passkey login tokens) are deleted when the server starts and every hour after. Read from source (`Accounts.TokenSweeper`); a launched run is too short to see it.
