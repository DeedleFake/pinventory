defmodule PinventoryWeb.UserLive.Settings do
  use PinventoryWeb, :live_view

  alias Pinventory.Accounts
  alias Pinventory.Accounts.ApiToken
  alias Pinventory.Accounts.Passkey.Ceremonies
  alias Pinventory.Audit
  alias Pinventory.LiveEdits
  alias PinventoryWeb.Passkey.Wire
  alias PinventoryWeb.UserAuth

  import PinventoryWeb.AuditHelpers,
    only: [activity_link_target: 1, edit_heading: 1, event_line: 1]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={:settings}>
      <div id="settings-page" class="space-y-6">
        <h1 class="text-xl font-semibold tracking-tight">Settings</h1>

        <nav
          id="settings-tabs"
          class="flex gap-1 rounded-xl border border-base-300 bg-base-200/50 p-1"
          aria-label="Settings sections"
        >
          <.link
            id="settings-tab-account"
            patch={~p"/user/settings"}
            class={[
              "flex-1 rounded-lg px-3 py-2 text-center text-sm font-medium transition-colors duration-150",
              @live_action == :edit && "bg-base-100 text-base-content shadow-sm",
              @live_action != :edit && "text-base-content/70 hover:text-base-content"
            ]}
          >
            Account
          </.link>
          <.link
            id="settings-tab-users"
            patch={~p"/user/settings/users"}
            class={[
              "flex-1 rounded-lg px-3 py-2 text-center text-sm font-medium transition-colors duration-150",
              @live_action == :users && "bg-base-100 text-base-content shadow-sm",
              @live_action != :users && "text-base-content/70 hover:text-base-content"
            ]}
          >
            Users
          </.link>
          <.link
            id="settings-tab-activity"
            patch={~p"/user/settings/activity"}
            class={[
              "flex-1 rounded-lg px-3 py-2 text-center text-sm font-medium transition-colors duration-150",
              @live_action == :activity && "bg-base-100 text-base-content shadow-sm",
              @live_action != :activity && "text-base-content/70 hover:text-base-content"
            ]}
          >
            Activity
          </.link>
        </nav>

        <div :if={@live_action == :edit} id="settings-account" class="space-y-4">
          <.form
            for={@email_form}
            id="email_form"
            phx-submit="update_email"
            phx-change="validate_email"
          >
            <.input
              field={@email_form[:email]}
              type="email"
              label="Email"
              autocomplete="username"
              spellcheck="false"
              required
            />
            <.button variant="primary" phx-disable-with="Changing...">Change Email</.button>
          </.form>

          <div class="divider" />

          <.form
            for={@password_form}
            id="password_form"
            action={~p"/user/update-password"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
          >
            <input
              name={@password_form[:email].name}
              type="hidden"
              id="hidden_user_email"
              spellcheck="false"
              value={@current_email}
            />
            <.input
              field={@password_form[:password]}
              type="password"
              label="New password"
              autocomplete="new-password"
              spellcheck="false"
              required
            />
            <.input
              field={@password_form[:password_confirmation]}
              type="password"
              label="Confirm new password"
              autocomplete="new-password"
              spellcheck="false"
            />
            <.button variant="primary" phx-disable-with="Saving...">
              Save Password
            </.button>
          </.form>

          <div class="divider" />

          <section
            id="passkeys-section"
            phx-hook="Passkey"
            class="space-y-3"
            aria-labelledby="passkeys-heading"
          >
            <div>
              <h2 id="passkeys-heading" class="text-lg font-semibold tracking-tight">Passkeys</h2>
              <p class="mt-1 text-sm opacity-70">
                Log in with your device instead of a password. Passkey logins stay signed in for 14 days.
              </p>
            </div>

            <ul :if={@passkeys != []} id="passkeys" class="space-y-1">
              <li
                :for={cred <- @passkeys}
                id={"passkey-#{cred.id}"}
                class="flex items-center justify-between gap-2 rounded-lg border border-base-300 px-3 py-2 text-sm"
              >
                <span>
                  Added {Calendar.strftime(cred.inserted_at, "%Y-%m-%d")}
                  <span :if={cred.last_used_at} class="opacity-60">
                    · last used {Calendar.strftime(cred.last_used_at, "%Y-%m-%d")}
                  </span>
                </span>
                <button
                  type="button"
                  class="btn btn-ghost btn-xs"
                  phx-click="revoke_passkey"
                  phx-value-id={cred.id}
                  data-confirm="Remove this passkey?"
                >
                  Remove
                </button>
              </li>
            </ul>
            <p :if={@passkeys == []} id="passkeys-empty" class="text-sm opacity-70">
              No passkeys yet.
            </p>

            <p :if={!@passkey_supported?} class="text-sm opacity-70">
              This browser does not support passkeys.
            </p>
            <.button
              :if={@passkey_supported?}
              id="add-passkey-button"
              type="button"
              phx-click="passkey_register"
              disabled={@passkey_challenge != nil}
            >
              Add a passkey
            </.button>
          </section>

          <div class="divider" />

          <section id="agent-access-section" class="space-y-3" aria-labelledby="agent-access-heading">
            <div>
              <h2 id="agent-access-heading" class="text-lg font-semibold tracking-tight">
                Agent access
              </h2>
              <p class="mt-1 text-sm opacity-70">
                Tokens let an AI agent read your inventory and change stock counts. Each token lasts 6 months.
              </p>
            </div>

            <div class="space-y-1.5">
              <label class="label" for="mcp-url">MCP server URL</label>
              <div class="join w-full">
                <input
                  id="mcp-url"
                  type="text"
                  readonly
                  value={@mcp_url}
                  class="input join-item min-w-0 grow font-mono text-xs"
                />
                <.copy_button id="copy-mcp-url" value={@mcp_url} />
              </div>
              <p class="text-xs opacity-70">
                Add this URL and a token to your agent's MCP connector.
              </p>
            </div>

            <.form
              for={@api_token_form}
              id="api-token-form"
              phx-submit="create_api_token"
              phx-change="validate_api_token"
              class="space-y-1.5"
            >
              <label class="label" for="api_token_name">Token name</label>
              <div class="join w-full">
                <input
                  type="text"
                  id="api_token_name"
                  name={@api_token_form[:name].name}
                  value={@api_token_form[:name].value}
                  placeholder="Claude on phone"
                  autocomplete="off"
                  maxlength="80"
                  required
                  class="input join-item min-w-0 grow"
                />
                <button
                  id="create-api-token"
                  type="submit"
                  class="btn btn-primary join-item shrink-0"
                  phx-disable-with="Creating..."
                >
                  <.icon name="hero-plus" class="size-4" /> Create token
                </button>
              </div>
              <p
                :for={msg <- Enum.map(@api_token_form[:name].errors, &translate_error/1)}
                class="mt-1 flex items-center gap-2 text-sm text-error"
              >
                <.icon name="hero-exclamation-circle" class="size-5" />
                {msg}
              </p>
            </.form>

            <div
              :if={@latest_api_token}
              id="latest-api-token"
              class="rounded-xl border border-primary/30 bg-primary/5 p-4 space-y-3"
            >
              <div>
                <p class="text-sm font-medium">New token for {@latest_api_token.name}</p>
                <p class="text-xs opacity-70 mt-0.5">
                  Copy this token now. It cannot be shown again after you leave this page.
                </p>
              </div>
              <div class="join w-full">
                <input
                  id="latest-api-token-value"
                  type="text"
                  readonly
                  value={@latest_api_token.secret}
                  class="input join-item min-w-0 grow font-mono text-xs"
                />
                <.copy_button
                  id="copy-latest-api-token"
                  value={@latest_api_token.secret}
                  class="btn-primary"
                />
              </div>
            </div>

            <div class="flex flex-wrap items-center justify-between gap-2">
              <label class="label cursor-pointer gap-2 text-sm">
                <input
                  id="show-inactive-api-tokens"
                  type="checkbox"
                  class="toggle toggle-sm"
                  checked={@show_inactive_api_tokens?}
                  phx-click="toggle_inactive_api_tokens"
                /> Show revoked and expired
              </label>
              <button
                :if={Enum.any?(@api_tokens, &(token_status(&1) == :active))}
                id="revoke-all-api-tokens"
                type="button"
                class="btn btn-sm btn-error btn-soft"
                phx-click="revoke_all_api_tokens"
                data-confirm="Revoke every active token? Agents using them lose access."
              >
                Revoke all
              </button>
            </div>

            <ul id="api-tokens" class="space-y-2">
              <li
                :for={token <- visible_api_tokens(@api_tokens, @show_inactive_api_tokens?)}
                id={"api-token-#{token.id}"}
                class={[
                  "flex flex-col gap-2 rounded-xl border border-base-300 bg-base-100 px-4 py-3 sm:flex-row sm:items-center sm:justify-between",
                  token_status(token) != :active && "opacity-70"
                ]}
              >
                <div class="min-w-0 space-y-0.5">
                  <p class="flex items-center gap-2 text-sm font-medium">
                    <span class="truncate">{token.name}</span>
                    <span
                      :if={token_status(token) == :revoked}
                      id={"api-token-#{token.id}-status"}
                      class="badge badge-sm badge-error badge-soft"
                    >
                      Revoked {Calendar.strftime(token.revoked_at, "%Y-%m-%d")}
                    </span>
                    <span
                      :if={token_status(token) == :expired}
                      id={"api-token-#{token.id}-status"}
                      class="badge badge-sm badge-warning badge-soft"
                    >
                      Expired
                    </span>
                  </p>
                  <p class="text-xs opacity-70">
                    Created {Calendar.strftime(token.inserted_at, "%Y-%m-%d")} · expires {Calendar.strftime(
                      token.expires_at,
                      "%Y-%m-%d"
                    )}
                    <span :if={token.last_used_at}>
                      · last used {Calendar.strftime(token.last_used_at, "%Y-%m-%d")}
                    </span>
                    <span :if={!token.last_used_at}>· never used</span>
                  </p>
                </div>
                <div class="flex flex-wrap items-center gap-2 shrink-0">
                  <button
                    type="button"
                    id={"replace-api-token-#{token.id}"}
                    class="btn btn-sm btn-ghost"
                    phx-click="replace_api_token"
                    phx-value-id={token.id}
                    data-confirm={
                      token_status(token) == :active &&
                        "Roll this token? The old secret stops working right away."
                    }
                  >
                    {if token_status(token) == :active, do: "Roll", else: "Make replacement"}
                  </button>
                  <button
                    :if={token_status(token) == :active}
                    type="button"
                    id={"revoke-api-token-#{token.id}"}
                    class="btn btn-sm btn-error btn-soft"
                    phx-click="revoke_api_token"
                    phx-value-id={token.id}
                    data-confirm="Revoke this token? The agent using it loses access."
                  >
                    Revoke
                  </button>
                </div>
              </li>
            </ul>
            <p
              :if={visible_api_tokens(@api_tokens, @show_inactive_api_tokens?) == []}
              id="api-tokens-empty"
              class="text-sm opacity-70"
            >
              {if @show_inactive_api_tokens?, do: "No tokens yet.", else: "No active tokens."}
            </p>
          </section>
        </div>

        <div :if={@live_action == :users} id="settings-users" class="space-y-8">
          <section id="invites-section" class="space-y-4" aria-labelledby="invites-heading">
            <div>
              <h2 id="invites-heading" class="text-lg font-semibold tracking-tight">Invites</h2>
              <p class="mt-1 text-sm opacity-70">
                One-time registration links bound to an email. Share them out of band.
              </p>
            </div>

            <.form
              for={@invite_form}
              id="generate-invite-form"
              phx-submit="generate"
              phx-change="validate_invite"
              class="space-y-1.5"
            >
              <label class="label" for={@invite_form[:email].id}>Invite email</label>
              <%!-- join keeps input and button the same height (daisyUI). --%>
              <div class="join w-full">
                <input
                  type="email"
                  id={@invite_form[:email].id}
                  name={@invite_form[:email].name}
                  value={Phoenix.HTML.Form.normalize_value("email", @invite_form[:email].value)}
                  placeholder="user@example.com"
                  autocomplete="off"
                  spellcheck="false"
                  required
                  class={[
                    "input join-item min-w-0 grow",
                    @invite_form[:email].errors != [] &&
                      Phoenix.Component.used_input?(@invite_form[:email]) && "input-error"
                  ]}
                />
                <button
                  id="generate-invite"
                  type="submit"
                  class="btn btn-primary join-item shrink-0"
                  phx-disable-with="Creating..."
                >
                  <.icon name="hero-plus" class="size-4" /> Generate invite
                </button>
              </div>
              <p
                :for={msg <- invite_email_errors(@invite_form)}
                class="mt-1 flex items-center gap-2 text-sm text-error"
              >
                <.icon name="hero-exclamation-circle" class="size-5" />
                {msg}
              </p>
            </.form>

            <div
              :if={@latest_url}
              id="latest-invite"
              class="rounded-xl border border-primary/30 bg-primary/5 p-4 space-y-3"
            >
              <div>
                <p class="text-sm font-medium">New invite ready</p>
                <p :if={@latest_email} class="text-xs opacity-70 mt-0.5">
                  For {@latest_email}
                </p>
                <p class="text-xs opacity-70 mt-0.5">
                  Copy this link now. It cannot be shown again after you leave this page.
                </p>
              </div>
              <div class="join w-full">
                <input
                  id="latest-invite-url"
                  type="text"
                  readonly
                  value={@latest_url}
                  class="input join-item min-w-0 grow font-mono text-xs"
                />
                <.copy_button id="copy-latest-invite" value={@latest_url} class="btn-primary" />
              </div>
            </div>

            <div id="invites" phx-update="stream" class="flex flex-col gap-2">
              <div
                id="invites-empty"
                class="hidden only:block rounded-xl border border-base-300 px-3 py-8 text-center text-sm opacity-60"
              >
                No pending invites.
              </div>

              <div
                :for={{id, invite} <- @streams.invites}
                id={id}
                class={[
                  "rounded-xl border border-base-300 bg-base-100 p-4",
                  "flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
                ]}
              >
                <div class="min-w-0 space-y-1 flex-1">
                  <p class="text-sm font-medium truncate">{invite.email}</p>
                  <p class="text-xs opacity-70">
                    Created {Calendar.strftime(invite.inserted_at, "%Y-%m-%d %H:%M UTC")}
                  </p>
                  <p class="text-xs opacity-70">
                    Expires {Calendar.strftime(invite.expires_at, "%Y-%m-%d %H:%M UTC")}
                  </p>
                </div>
                <div class="flex flex-wrap items-center gap-2 shrink-0">
                  <button
                    type="button"
                    id={"revoke-invite-#{invite.id}"}
                    class="btn btn-sm btn-error btn-soft"
                    phx-click="revoke"
                    phx-value-id={invite.id}
                    data-confirm="Revoke this invite? It can no longer be used."
                  >
                    <.icon name="hero-x-mark" class="size-4" /> Revoke
                  </button>
                </div>
              </div>
            </div>
          </section>

          <div class="divider" />

          <section id="users-section" class="space-y-4" aria-labelledby="users-heading">
            <div>
              <h2 id="users-heading" class="text-lg font-semibold tracking-tight">Users</h2>
              <p class="mt-1 text-sm opacity-70">People who can log in to this app.</p>
            </div>

            <div id="users" phx-update="stream" class="flex flex-col gap-2">
              <div
                id="users-empty"
                class="hidden only:block rounded-xl border border-base-300 px-3 py-8 text-center text-sm opacity-60"
              >
                No users yet.
              </div>

              <div
                :for={{id, user} <- @streams.users}
                id={id}
                class="rounded-xl border border-base-300 bg-base-100 px-4 py-3 flex flex-col gap-1 sm:flex-row sm:items-center sm:justify-between"
              >
                <div class="min-w-0">
                  <p class="text-sm font-medium truncate">{user.email}</p>
                  <p class="text-xs opacity-70">
                    Joined {Calendar.strftime(user.inserted_at, "%Y-%m-%d")}
                  </p>
                </div>
                <span
                  :if={@current_scope.user.id == user.id}
                  class="text-xs font-medium opacity-60 shrink-0"
                >
                  You
                </span>
              </div>
            </div>
          </section>
        </div>

        <div :if={@live_action == :activity} id="settings-activity" class="space-y-4">
          <div>
            <h2 id="activity-heading" class="text-lg font-semibold tracking-tight">Activity</h2>
            <p class="mt-1 text-sm opacity-70">
              Recent changes across items, locations, and stock.
            </p>
          </div>

          <div
            :if={@activity_edits == []}
            id="activity-empty"
            class="rounded-xl border border-base-300 px-3 py-8 text-center text-sm opacity-60"
          >
            No activity yet.
          </div>

          <div id="activity-edits" class="flex flex-col gap-1">
            <%= for edit <- @activity_edits do %>
              <% target = activity_link_target(edit) %>
              <.link
                :if={target}
                id={"activity-edit-#{edit.edit_id}"}
                navigate={activity_navigate_path(target)}
                class={[
                  "flex items-start gap-3 rounded-xl border border-base-300 bg-base-100 p-4",
                  "transition-all hover:border-base-content/20 hover:bg-base-200/40"
                ]}
              >
                <.activity_edit_body edit={edit} />
                <.icon name="hero-chevron-right" class="mt-0.5 size-4 shrink-0 opacity-40" />
              </.link>

              <article
                :if={!target}
                id={"activity-edit-#{edit.edit_id}"}
                class="rounded-xl border border-base-300 bg-base-100 p-4 space-y-2"
              >
                <.activity_edit_body edit={edit} />
              </article>
            <% end %>
          </div>
        </div>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".ClipboardCopy">
        const RESET_MS = 2000
        const ANNOUNCEMENTS = { idle: "", copied: "Copied to clipboard", failed: "Copy failed" }

        export default {
          mounted() {
            this.el.addEventListener("click", (e) => {
              e.preventDefault()
              this.copy(this.el.dataset.copy)
            })
          },
          async copy(value) {
            try {
              await navigator.clipboard.writeText(value)
              this.show("copied")
            } catch {
              this.show("failed")
            }
          },
          show(state) {
            clearTimeout(this.resetTimer)
            this.el.dataset.state = state
            this.el.querySelector("[aria-live]").textContent = ANNOUNCEMENTS[state]
            if (state !== "idle") {
              this.resetTimer = setTimeout(() => this.show("idle"), RESET_MS)
            }
          },
          destroyed() {
            clearTimeout(this.resetTimer)
          }
        }
      </script>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, "Email changed successfully.")

        {:error, _} ->
          put_flash(socket, :error, "Email change link is invalid or it has expired.")
      end

    {:ok, push_navigate(socket, to: ~p"/user/settings")}
  end

  def mount(_params, session, socket) do
    if connected?(socket), do: LiveEdits.subscribe(:invites)
    user = socket.assigns.current_scope.user
    socket = assign(socket, :session_token, session["user_token"])
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    {:ok,
     socket
     |> assign(:current_email, user.email)
     |> assign(:email_form, to_form(email_changeset))
     |> assign(:password_form, to_form(password_changeset))
     |> assign(:invite_form, to_form(Accounts.change_invite(%{}), as: :invite))
     |> assign(:trigger_submit, false)
     |> assign(:latest_url, nil)
     |> assign(:latest_email, nil)
     |> assign(:latest_invite_id, nil)
     |> assign(:invite_expiry_ref, nil)
     |> assign(:activity_edits, [])
     |> assign(:passkeys, [])
     |> assign(:passkey_supported?, true)
     |> assign(:passkey_challenge, nil)
     |> assign(:passkey_binding, session["passkey_binding"])
     |> assign(:api_tokens, [])
     |> assign(:api_token_form, api_token_form())
     |> assign(:latest_api_token, nil)
     |> assign(:show_inactive_api_tokens?, false)
     |> assign(:mcp_url, url(~p"/mcp"))
     |> stream(:invites, [])
     |> stream(:users, [])}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    # Another tab unrenders the Passkeys section and its hook, so a pending
    # passkey:register push may have no listener. Re-enable the button; the
    # ceremony stays in Passkey.Ceremonies in case its prompt did open.
    {:noreply, socket |> assign(:passkey_challenge, nil) |> prepare_tab()}
  end

  # Account, Users, and Activity all require a recent password login (sudo mode).
  # confirm-email is handled in mount and does not use this path.
  defp prepare_tab(%{assigns: %{live_action: action}} = socket)
       when action in [:edit, :users, :activity] do
    if sudo?(socket) do
      load_tab(socket, action)
    else
      require_sudo_redirect(socket)
    end
  end

  defp prepare_tab(socket), do: socket

  defp require_sudo_redirect(socket) do
    # Expected flow when sudo mode expired. Login reauth copy explains why.
    # Do not flash :error — that looks like a failure on open.
    redirect(socket, to: ~p"/user/log-in")
  end

  defp invite_email_errors(form) do
    field = form[:email]

    if Phoenix.Component.used_input?(field) do
      Enum.map(field.errors, &translate_error/1)
    else
      []
    end
  end

  defp load_tab(socket, :edit) do
    socket
    |> assign(:page_title, "Settings")
    |> assign(:passkeys, Accounts.list_passkey_credentials(socket.assigns.current_scope.user))
    |> assign(:api_tokens, Accounts.list_api_tokens(socket.assigns.current_scope.user))
  end

  defp load_tab(socket, :users) do
    invites = Accounts.list_pending_invites()

    socket
    |> assign(:page_title, "Users")
    |> stream(:invites, invites, reset: true)
    |> stream(:users, Accounts.list_users(), reset: true)
    |> keep_latest_invite_if_pending(invites)
    |> schedule_invite_expiry(invites)
  end

  defp load_tab(socket, :activity) do
    socket
    |> assign(:page_title, "Activity")
    |> assign(:activity_edits, Audit.list_recent_edits(limit: 50))
  end

  defp keep_latest_invite_if_pending(socket, invites) do
    if Enum.any?(invites, &(&1.id == socket.assigns.latest_invite_id)) do
      socket
    else
      assign(socket, latest_url: nil, latest_email: nil, latest_invite_id: nil)
    end
  end

  defp schedule_invite_expiry(socket, []), do: assign(socket, :invite_expiry_ref, nil)

  defp schedule_invite_expiry(socket, invites) do
    next = invites |> Enum.map(& &1.expires_at) |> Enum.min(DateTime)
    ref = make_ref()
    delay = max(DateTime.diff(next, DateTime.utc_now(), :millisecond), 0)
    Process.send_after(self(), {:invite_expired, ref}, delay)
    assign(socket, :invite_expiry_ref, ref)
  end

  defp reload_users_tab(%{assigns: %{live_action: :users}} = socket) do
    if sudo?(socket), do: load_tab(socket, :users), else: socket
  end

  defp reload_users_tab(socket), do: socket

  defp generate_invite(socket, email) do
    case Accounts.create_invite(email, socket.assigns.current_scope) do
      {:ok, invite, plain_token} ->
        invite_url = url(~p"/user/invite/#{plain_token}")

        {:noreply,
         socket
         |> assign(:latest_url, invite_url)
         |> assign(:latest_email, invite.email)
         |> assign(:latest_invite_id, invite.id)
         |> assign(:invite_form, to_form(Accounts.change_invite(%{}), as: :invite))
         |> stream_insert(:invites, invite, at: 0)
         |> put_flash(:info, "Invite created. Copy the link now — it will not be shown again.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, invite_form: to_form(changeset, as: :invite, action: :insert))}
    end
  end

  defp revoke_invite(socket, id) do
    case Accounts.revoke_invite(id) do
      {:ok, invite} ->
        socket =
          socket
          |> stream_delete(:invites, invite)
          |> put_flash(:info, "Invite revoked.")

        socket =
          if socket.assigns.latest_invite_id == invite.id do
            socket
            |> assign(:latest_url, nil)
            |> assign(:latest_email, nil)
            |> assign(:latest_invite_id, nil)
          else
            socket
          end

        {:noreply, socket}

      {:error, _} ->
        {:noreply, socket |> load_tab(:users) |> put_flash(:error, "Could not revoke invite.")}
    end
  end

  defp api_token_form(params \\ %{}, errors \\ []),
    do: to_form(params, as: :api_token, errors: errors)

  defp token_status(token), do: ApiToken.status(token, DateTime.utc_now())

  defp visible_api_tokens(tokens, true), do: tokens
  defp visible_api_tokens(tokens, false), do: Enum.filter(tokens, &(token_status(&1) == :active))

  defp show_new_api_token(socket, secret, token, message) do
    socket
    |> assign(:latest_api_token, %{id: token.id, name: token.name, secret: secret})
    |> assign(:api_token_form, api_token_form())
    |> assign(:api_tokens, Accounts.list_api_tokens(socket.assigns.current_scope.user))
    |> put_flash(:info, message)
  end

  defp activity_navigate_path({:item, item_id}), do: ~p"/item/#{item_id}"

  defp activity_navigate_path({:location, location_id}),
    do: ~p"/location/#{location_id}"

  attr :id, :string, required: true
  attr :value, :string, required: true
  attr :class, :string, default: nil

  # Every label stays in the same grid cell so the button keeps the widest
  # label's width and the join group does not shift when the state changes.
  defp copy_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      class={[
        "btn join-item shrink-0 group transition-[scale,color,background-color,border-color,box-shadow] active:scale-95",
        "data-[state=copied]:btn-success data-[state=failed]:btn-error",
        @class
      ]}
      phx-hook=".ClipboardCopy"
      phx-mounted={JS.ignore_attributes(["data-state"])}
      data-copy={@value}
      data-state="idle"
    >
      <span class="grid">
        <span class="col-start-1 row-start-1 flex items-center justify-center gap-1.5 invisible group-data-[state=idle]:visible">
          <.icon name="hero-clipboard-document" class="size-4" /> Copy
        </span>
        <span class="col-start-1 row-start-1 flex items-center justify-center gap-1.5 invisible group-data-[state=copied]:visible">
          <.icon name="hero-check" class="size-4" /> Copied
        </span>
        <span class="col-start-1 row-start-1 flex items-center justify-center gap-1.5 invisible group-data-[state=failed]:visible">
          <.icon name="hero-exclamation-triangle" class="size-4" /> Failed
        </span>
      </span>
      <span class="sr-only" aria-live="polite"></span>
    </button>
    """
  end

  attr :edit, :map, required: true

  defp activity_edit_body(assigns) do
    ~H"""
    <div class="min-w-0 flex-1 space-y-2">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <p class="text-sm font-medium">{edit_heading(@edit)}</p>
        <time
          class="text-xs tabular-nums opacity-60"
          datetime={DateTime.to_iso8601(@edit.inserted_at)}
        >
          {Calendar.strftime(@edit.inserted_at, "%Y-%m-%d %H:%M UTC")}
        </time>
      </div>
      <ul class="space-y-1 border-t border-base-300/80 pt-2">
        <li
          :for={event <- @edit.events}
          id={"activity-event-#{event.id}"}
          class="text-sm opacity-80"
        >
          {event_line(event)}
        </li>
      </ul>
    </div>
    """
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"user" => user_params} = params

    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user

    if sudo?(socket) do
      case Accounts.change_user_email(user, user_params) do
        %{valid?: true} = changeset ->
          Accounts.deliver_user_update_email_instructions(
            Ecto.Changeset.apply_action!(changeset, :insert),
            user.email,
            &url(~p"/user/settings/confirm-email/#{&1}")
          )

          info = "A link to confirm your email change has been sent to the new address."
          {:noreply, socket |> put_flash(:info, info)}

        changeset ->
          {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
      end
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("validate_password", params, socket) do
    %{"user" => user_params} = params

    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"user" => user_params} = params
    user = socket.assigns.current_scope.user

    if sudo?(socket) do
      case Accounts.change_user_password(user, user_params) do
        %{valid?: true} = changeset ->
          {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

        changeset ->
          {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
      end
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("validate_invite", %{"invite" => invite_params}, socket) do
    invite_form =
      invite_params
      |> Accounts.change_invite()
      |> Map.put(:action, :validate)
      |> to_form(as: :invite)

    {:noreply, assign(socket, invite_form: invite_form)}
  end

  def handle_event("generate", %{"invite" => invite_params}, socket) do
    if sudo?(socket) do
      generate_invite(socket, Map.get(invite_params, "email", ""))
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    if sudo?(socket) do
      revoke_invite(socket, id)
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  # Passkey enrollment. Sudo is checked at start and finish. Passkey.Ceremonies
  # holds the ceremony under this browser's binding, so a reconnect's new
  # process can still finish the open prompt. @passkey_challenge is the one
  # this page started; it disables the button.
  def handle_event("passkey_register", _params, socket) do
    user = socket.assigns.current_scope.user

    if sudo?(socket) do
      if socket.assigns.passkey_challenge != nil do
        {:noreply, socket}
      else
        {options, ceremony} = Accounts.begin_passkey_registration(user)
        challenge = Ceremonies.put(socket.assigns.passkey_binding, ceremony)

        {:noreply,
         socket
         |> assign(:passkey_challenge, challenge)
         |> push_event("passkey:register", %{options: options})}
      end
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("passkey_attestation", params, socket) do
    user = socket.assigns.current_scope.user
    ceremony = Ceremonies.take(socket.assigns.passkey_binding, params["challenge"])
    socket = assign(socket, :passkey_challenge, nil)

    with true <- sudo?(socket) || :sudo,
         %Accounts.Passkey.Ceremony{} <- ceremony,
         {:ok, attestation} <- Wire.attestation(params["credential"]),
         {:ok, _cred} <- Accounts.finish_passkey_registration(user, ceremony, attestation) do
      {:noreply,
       socket
       |> assign(:passkeys, Accounts.list_passkey_credentials(user))
       |> put_flash(:info, "Passkey added.")}
    else
      :sudo ->
        {:noreply, require_sudo_redirect(socket)}

      {:error, :duplicate} ->
        {:noreply, put_flash(socket, :error, "That passkey is already registered.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Could not add passkey.")}
    end
  end

  def handle_event("passkey_cancel", params, socket) do
    Ceremonies.take(socket.assigns.passkey_binding, params["challenge"])
    {:noreply, assign(socket, :passkey_challenge, nil)}
  end

  def handle_event("passkey_unsupported", _params, socket) do
    {:noreply, assign(socket, passkey_supported?: false, passkey_challenge: nil)}
  end

  def handle_event("revoke_passkey", %{"id" => id}, socket) do
    user = socket.assigns.current_scope.user

    cond do
      not sudo?(socket) ->
        {:noreply, require_sudo_redirect(socket)}

      true ->
        keep = socket.assigns.session_token

        case Accounts.revoke_passkey_credential(user, id, keep_session_token: keep) do
          {:ok, {_cred, expired_tokens}} ->
            # Sign out every other browser; this one keeps its session.
            UserAuth.disconnect_sessions(expired_tokens)

            {:noreply,
             socket
             |> assign(:passkeys, Accounts.list_passkey_credentials(user))
             |> put_flash(:info, "Passkey removed. Other sessions were signed out.")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Could not remove passkey.")}
        end
    end
  end

  # Tracking the typed name lets the form clear after a token is created.
  def handle_event("validate_api_token", %{"api_token" => params}, socket) do
    {:noreply, assign(socket, :api_token_form, api_token_form(params))}
  end

  def handle_event("create_api_token", %{"api_token" => params}, socket) do
    user = socket.assigns.current_scope.user

    if sudo?(socket) do
      case Accounts.create_api_token(user, params["name"]) do
        {:ok, {secret, token}} ->
          {:noreply,
           show_new_api_token(
             socket,
             secret,
             token,
             "Token created. Copy it now. It will not be shown again."
           )}

        {:error, %Ecto.Changeset{errors: errors}} ->
          {:noreply, assign(socket, :api_token_form, api_token_form(params, errors))}
      end
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("replace_api_token", %{"id" => id}, socket) do
    user = socket.assigns.current_scope.user

    rolled? = Enum.any?(socket.assigns.api_tokens, &(&1.id == id and token_status(&1) == :active))

    with true <- sudo?(socket) || :sudo,
         {:ok, {secret, token}} <- Accounts.replace_api_token(user, id) do
      message =
        if rolled?,
          do:
            "Token rolled. The old secret no longer works. Copy the new one now. It will not be shown again.",
          else: "Replacement created. Copy it now. It will not be shown again."

      {:noreply, show_new_api_token(socket, secret, token, message)}
    else
      :sudo -> {:noreply, require_sudo_redirect(socket)}
      _ -> {:noreply, put_flash(socket, :error, "Could not make a replacement.")}
    end
  end

  def handle_event("revoke_api_token", %{"id" => id}, socket) do
    user = socket.assigns.current_scope.user

    with true <- sudo?(socket) || :sudo,
         {:ok, token} <- Accounts.revoke_api_token(user, id) do
      {:noreply,
       socket
       |> update(:latest_api_token, &if(&1 && &1.id == token.id, do: nil, else: &1))
       |> assign(:api_tokens, Accounts.list_api_tokens(user))
       |> put_flash(:info, "Token revoked.")}
    else
      :sudo -> {:noreply, require_sudo_redirect(socket)}
      _ -> {:noreply, put_flash(socket, :error, "Could not revoke token.")}
    end
  end

  def handle_event("revoke_all_api_tokens", _params, socket) do
    user = socket.assigns.current_scope.user

    if sudo?(socket) do
      count = Accounts.revoke_all_api_tokens(user)

      {:noreply,
       socket
       |> assign(:latest_api_token, nil)
       |> assign(:api_tokens, Accounts.list_api_tokens(user))
       |> put_flash(:info, "Revoked #{count} #{if count == 1, do: "token", else: "tokens"}.")}
    else
      {:noreply, require_sudo_redirect(socket)}
    end
  end

  def handle_event("toggle_inactive_api_tokens", _params, socket) do
    {:noreply, update(socket, :show_inactive_api_tokens?, &(!&1))}
  end

  # Sudo is re-checked against the database, not the user loaded at mount:
  # if this session was deleted (password change, passkey removal, log out)
  # and the disconnect broadcast has not landed, gated events still fail.
  @impl true
  def handle_info({LiveEdits, :invites, _event}, socket) do
    {:noreply, reload_users_tab(socket)}
  end

  def handle_info({:invite_expired, ref}, %{assigns: %{invite_expiry_ref: ref}} = socket) do
    {:noreply, reload_users_tab(socket)}
  end

  def handle_info({:invite_expired, _ref}, socket), do: {:noreply, socket}

  defp sudo?(socket) do
    with token when is_binary(token) <- socket.assigns[:session_token],
         {%{id: id} = user, _} <- Accounts.get_user_by_session_token(token),
         true <- id == socket.assigns.current_scope.user.id do
      Accounts.sudo_mode?(user)
    else
      _ -> false
    end
  end
end
