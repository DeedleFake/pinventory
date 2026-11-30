defmodule PinventoryWeb.LocationLive do
  use PinventoryWeb, :live_view

  alias Pinventory.Audit
  alias Pinventory.Items
  alias Pinventory.LiveEdits
  alias Pinventory.Locations
  alias PinventoryWeb.Presence

  import PinventoryWeb.AuditHelpers,
    only: [
      activity_event_line: 1,
      edit_heading: 1,
      format_event_time: 1,
      edit_author: 1,
      linkable_item_id_for_edit: 1
    ]

  import PinventoryWeb.ConfirmDeleteComponents
  import PinventoryWeb.LiveEditComponents

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={:locations}>
      <div
        id="location-page"
        class="space-y-4"
        phx-hook="UnsavedChanges"
        data-dirty={to_string(@dirty?)}
      >
        <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <h1 class="text-xl font-semibold tracking-tight">Edit location</h1>
          <div id="location-delete-actions" class="flex flex-wrap items-center justify-end gap-2">
            <p
              :if={@delete_blocked_reason}
              id="location-delete-reason"
              class="text-sm opacity-70"
            >
              {@delete_blocked_reason}
            </p>
            <button
              type="button"
              id="location-delete"
              class="btn btn-ghost text-error hover:bg-error/10"
              phx-click="open_delete"
              disabled={@delete_blocked_reason != nil}
            >
              <.icon name="hero-trash" class="size-4" /> Delete
            </button>
          </div>
        </div>

        <.editors id="location-editors" editors={@editors} />

        <.stale_section
          :if={@latest}
          id="location-name-stale"
          by={if @latest_edit, do: edit_author(@latest_edit), else: "Someone else"}
          saved="a new name"
          their_edit={@latest_edit && edit_heading(@latest_edit)}
        >
          <p id="location-name-stale-diff" class="text-sm">
            <span class="opacity-70">Their name:</span>
            <span class="font-medium">{@latest.name}</span>
            <span class="opacity-70">· Yours:</span>
            <span class="font-medium">{current_name(@form)}</span>
          </p>
        </.stale_section>

        <.form
          for={@form}
          id="location-form"
          class="space-y-1"
          phx-change="validate"
          phx-submit="save"
        >
          <div
            id="location-name-section"
            data-name-dirty={to_string(@name_dirty?)}
            class={[
              "relative space-y-1.5 rounded-xl border px-3 py-2 transition-colors duration-200",
              @name_dirty? && "border-primary ring-1 ring-primary/30 bg-primary/5",
              not @name_dirty? && "border-base-300 bg-base-100"
            ]}
          >
            <label class="label mb-1" for={@form[:name].id}>Name</label>
            <div class="join w-full">
              <input
                type="text"
                id={@form[:name].id}
                name={@form[:name].name}
                value={Phoenix.HTML.Form.normalize_value("text", @form[:name].value)}
                placeholder="Location name..."
                autocomplete="off"
                phx-debounce="300"
                class={[
                  "input join-item min-w-0 grow",
                  @form[:name].errors != [] &&
                    Phoenix.Component.used_input?(@form[:name]) && "input-error"
                ]}
              />
              <button
                type="submit"
                id="location-save"
                class="btn btn-primary join-item shrink-0"
                disabled={not @dirty? or @latest != nil}
              >
                Save
              </button>
            </div>
            <p
              :for={msg <- field_errors(@form[:name])}
              class="flex items-center gap-2 text-sm text-error"
            >
              <.icon name="hero-exclamation-circle" class="size-5" />
              {msg}
            </p>
            <p
              :if={@name_dirty?}
              id="location-name-hint"
              class="text-xs text-primary"
            >
              Unsaved name change · was {@baseline_name}
            </p>
          </div>
        </.form>

        <div
          id="location-total"
          class={[
            "flex items-center justify-between gap-4 rounded-xl border px-4 py-2.5",
            "border-base-300 bg-base-100"
          ]}
        >
          <p class="text-xs font-semibold tracking-wide uppercase opacity-50">
            Total quantity
          </p>
          <span
            id="location-total-value"
            class="text-2xl font-semibold tracking-tight tabular-nums opacity-80"
          >
            {@total_quantity}
          </span>
        </div>

        <div class="space-y-2">
          <h2 class="text-sm font-medium opacity-80">Items</h2>

          <div id="location-items" class="flex flex-col gap-1" phx-update="stream">
            <div
              id="location-items-empty"
              class="hidden only:block rounded-xl border border-base-300 px-3 py-8 text-center text-sm opacity-60"
            >
              No items at this location.
            </div>

            <.link
              :for={{id, item} <- @streams.items}
              navigate={~p"/item/#{item.id}"}
              id={id}
              class={[
                "flex items-center gap-3 rounded-xl border border-base-300 bg-base-100 p-3",
                "transition-all hover:border-base-content/20 hover:bg-base-200/40"
              ]}
            >
              <div class="min-w-0 flex-1 truncate font-medium">{item.name}</div>
              <div
                id={"#{id}-quantity"}
                class="shrink-0 min-w-8 text-right text-xl font-semibold tabular-nums"
              >
                {item.quantity}
              </div>
              <.icon name="hero-chevron-right" class="size-4 shrink-0 opacity-40" />
            </.link>
          </div>
        </div>

        <section
          id="location-activity"
          class="space-y-3 border-t border-base-300 pt-6"
          aria-labelledby="location-activity-heading"
        >
          <div>
            <h2 id="location-activity-heading" class="text-sm font-medium opacity-80">Activity</h2>
            <p class="mt-0.5 text-xs opacity-60">History for this location</p>
          </div>

          <div
            :if={@location_edits == []}
            id="location-activity-empty"
            class="rounded-xl border border-base-300 px-3 py-6 text-center text-sm opacity-60"
          >
            No activity yet.
          </div>

          <div
            :if={@location_edits != []}
            id="location-activity-list"
            class="flex flex-col gap-1"
          >
            <%= for edit <- @location_edits do %>
              <% href = location_activity_href(edit) %>
              <.link
                :if={href}
                id={"location-edit-#{edit.edit_id}"}
                navigate={href}
                class={[
                  "flex items-start gap-3 rounded-xl border border-base-300 bg-base-100 p-4",
                  "transition-all hover:border-base-content/20 hover:bg-base-200/40"
                ]}
              >
                <.location_activity_edit_body edit={edit} />
                <.icon name="hero-chevron-right" class="mt-0.5 size-4 shrink-0 opacity-40" />
              </.link>

              <article
                :if={!href}
                id={"location-edit-#{edit.edit_id}"}
                class="rounded-xl border border-base-300 bg-base-100 p-4 space-y-2"
              >
                <.location_activity_edit_body edit={edit} />
              </article>
            <% end %>
          </div>
        </section>

        <.name_confirm_delete_modal
          :if={@delete_modal?}
          id_prefix="location-delete"
          title="Delete location"
          entity_name={@location.name}
          confirm_label="Type the location name to confirm"
          form={@delete_form}
          confirm_ready?={@delete_confirm_ready?}
        >
          <:impact>
            <p id="location-delete-impact" class="text-sm opacity-70">
              This will delete {@location.name}.
            </p>
          </:impact>
        </.name_confirm_delete_modal>
      </div>
    </Layouts.app>
    """
  end

  attr :edit, :map, required: true

  defp location_activity_edit_body(assigns) do
    ~H"""
    <div class="min-w-0 flex-1 space-y-2">
      <div class="flex flex-wrap items-baseline justify-between gap-2">
        <p class="text-sm font-medium">{edit_heading(@edit)}</p>
        <time
          class="text-xs tabular-nums opacity-60"
          datetime={DateTime.to_iso8601(@edit.inserted_at)}
        >
          {format_event_time(@edit.inserted_at)}
        </time>
      </div>
      <ul class="space-y-1 border-t border-base-300/80 pt-2">
        <.activity_event_line
          :for={event <- @edit.events}
          id={"location-event-#{event.id}"}
          event={event}
        />
      </ul>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: LiveEdits.subscribe(:items)

    {:ok,
     socket
     |> assign(:name_dirty?, false)
     |> assign(:dirty?, false)
     |> assign(:total_quantity, 0)
     |> assign(:has_items?, false)
     |> assign(:delete_modal?, false)
     |> assign(:delete_form, delete_form(""))
     |> assign(:delete_confirm_ready?, false)
     |> assign(:delete_blocked_reason, nil)
     |> assign(:location_edits, [])
     |> assign(:latest, nil)
     |> assign(:latest_edit, nil)
     |> assign(:editors, [])
     |> stream_configure(:items, dom_id: &"location-item-#{&1.id}")}
  end

  @impl true
  def handle_params(%{"location_id" => location_id}, _uri, socket) do
    case Locations.get(location_id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Location not found.")
         |> push_navigate(to: ~p"/locations")}

      location ->
        items = Items.list_items_at_location(location.id)
        if connected?(socket), do: LiveEdits.subscribe({:location, location.id})

        {:noreply,
         socket
         |> show_location(location)
         |> Presence.track_editor({:location, location.id})
         |> assign(:total_quantity, total_quantity(items))
         |> assign(:has_items?, items != [])
         |> stream(:items, items, reset: true)
         |> close_delete_modal()
         |> sync_dirty()}
    end
  end

  @impl true
  def handle_event("validate", %{"location" => params}, socket) do
    form =
      socket.assigns.location
      |> Locations.change_location(params)
      |> Map.put(:action, :validate)
      |> to_location_form()

    {:noreply,
     socket
     |> assign(:form, form)
     |> sync_dirty()}
  end

  def handle_event("save", %{"location" => params}, socket) do
    changeset = Locations.change_location(socket.assigns.location, params)

    case Locations.update(socket.assigns.current_scope, changeset) do
      {:ok, location} ->
        {:noreply,
         socket
         |> show_location(location)
         |> put_flash(:info, "Location saved")}

      {:error, :stale} ->
        {:noreply,
         socket
         |> assign(:form, to_location_form(changeset))
         |> sync_dirty()
         |> reconcile(Locations.get(socket.assigns.location.id))}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_location_form(changeset, action: :validate))
         |> sync_dirty()}
    end
  end

  def handle_event(event, _params, %{assigns: %{latest: nil}} = socket)
      when event in ~w(keep_my_edits load_latest),
      do: {:noreply, socket}

  # The newer saved location becomes the baseline and the form keeps the
  # user's name, so Save writes it on top of that version.
  def handle_event("keep_my_edits", _params, socket) do
    name = current_name(socket.assigns.form)

    {:noreply,
     socket
     |> show_location(socket.assigns.latest)
     |> assign(
       :form,
       to_location_form(Locations.change_location(socket.assigns.latest, %{"name" => name}))
     )
     |> sync_dirty()}
  end

  def handle_event("load_latest", _params, socket) do
    {:noreply, show_location(socket, socket.assigns.latest)}
  end

  def handle_event("open_delete", _params, socket) do
    {:noreply, open_delete_modal(socket)}
  end

  def handle_event("close_delete", _params, socket) do
    {:noreply, close_delete_modal(socket)}
  end

  def handle_event("validate_delete", params, socket) do
    {:noreply, assign_delete_form(socket, delete_name_from_params(params))}
  end

  def handle_event("confirm_delete", params, socket) do
    raw_name = delete_name_from_params(params)

    cond do
      unsaved_name?(socket) ->
        {:noreply,
         socket
         |> close_delete_modal()
         |> put_flash(:error, "Save or revert the name first.")}

      not confirm_name_matches?(raw_name, saved_name(socket)) ->
        {:noreply, assign_delete_form(socket, raw_name)}

      true ->
        case Locations.delete(socket.assigns.current_scope, socket.assigns.location) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign_dirty(false)
             |> put_flash(:info, "Location deleted")
             |> push_navigate(to: ~p"/locations")}

          {:error, :location_has_items} ->
            {:noreply,
             socket
             |> refresh_location_items()
             |> close_delete_modal()
             |> put_flash(:error, "Remove items from this location first.")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Could not delete the location")}
        end
    end
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    {:noreply, Presence.refresh_editors(socket)}
  end

  def handle_info({LiveEdits, :items, _event}, socket),
    do: {:noreply, refresh_location_items(socket)}

  def handle_info({LiveEdits, {:location, id}, :saved}, socket) do
    {:noreply, reconcile(socket, Locations.get(id))}
  end

  def handle_info({LiveEdits, {:location, _id}, :deleted}, socket) do
    {:noreply, reconcile(socket, nil)}
  end

  # Brings the page up to the saved location. An unedited name reloads in
  # place; an edited one keeps the user's text and shows the warning. A name
  # renamed back to the page's baseline clears the warning.
  defp reconcile(socket, nil) do
    socket
    |> assign_dirty(false)
    |> put_flash(:error, "Someone deleted this location.")
    |> push_navigate(to: ~p"/locations")
  end

  defp reconcile(socket, latest) do
    location = socket.assigns.location
    edits = Audit.list_edits_for_location(location.id)

    cond do
      latest.name == location.name ->
        socket
        |> assign(:latest, nil)
        |> assign(:latest_edit, nil)
        |> assign(:location_edits, edits)

      not socket.assigns.name_dirty? ->
        socket
        |> show_location(latest)
        |> push_event("reload-field", %{
          id: "location_name",
          from: current_name(socket.assigns.form),
          to: latest.name
        })

      true ->
        socket
        |> assign(:latest, latest)
        |> assign(:latest_edit, Enum.find(edits, &renamed?/1))
        |> assign(:location_edits, edits)
    end
  end

  defp renamed?(edit), do: Enum.any?(edit.events, &(&1.action == "location.updated"))

  defp show_location(socket, location) do
    socket
    |> assign(:page_title, location.name)
    |> assign(:location, location)
    |> assign(:baseline_name, location.name)
    |> assign(:form, to_location_form(Locations.change_location(location)))
    |> assign(:location_edits, Audit.list_edits_for_location(location.id))
    |> assign(:latest, nil)
    |> assign(:latest_edit, nil)
    |> sync_dirty()
  end

  defp to_location_form(changeset, opts \\ []) do
    to_form(changeset, Keyword.merge([as: :location, id: "location"], opts))
  end

  defp sync_dirty(socket) do
    name = current_name(socket.assigns.form)
    name_dirty? = name != socket.assigns.baseline_name

    socket
    |> assign(:name_dirty?, name_dirty?)
    |> assign(:delete_blocked_reason, location_delete_blocked_reason(socket, name_dirty?))
    |> assign_dirty(name_dirty?)
  end

  defp location_delete_blocked_reason(_socket, true), do: "Save or revert the name first."

  defp location_delete_blocked_reason(socket, false) do
    if socket.assigns.has_items? do
      "Remove items from this location first."
    else
      nil
    end
  end

  defp open_delete_modal(socket) do
    socket = refresh_location_items(socket)

    if delete_blocked?(socket) do
      socket
    else
      socket
      |> assign(:delete_modal?, true)
      |> assign_delete_form("")
    end
  end

  defp close_delete_modal(socket) do
    socket
    |> assign(:delete_modal?, false)
    |> assign_delete_form("")
  end

  defp assign_delete_form(socket, raw_name) when is_binary(raw_name) do
    socket
    |> assign(:delete_form, delete_form(raw_name))
    |> assign(:delete_confirm_ready?, confirm_name_matches?(raw_name, saved_name(socket)))
  end

  defp unsaved_name?(socket) do
    current_name(socket.assigns.form) != saved_name(socket)
  end

  defp saved_name(%{assigns: %{location: %{name: name}}}) when is_binary(name), do: name
  defp saved_name(_), do: ""

  defp delete_blocked?(socket) do
    unsaved_name?(socket) or socket.assigns.has_items?
  end

  defp refresh_location_items(socket) do
    items = Items.list_items_at_location(socket.assigns.location.id)

    socket
    |> assign(:has_items?, items != [])
    |> assign(:total_quantity, total_quantity(items))
    |> stream(:items, items, reset: true)
    |> sync_dirty()
  end

  defp assign_dirty(socket, dirty?) do
    if socket.assigns.dirty? == dirty? do
      socket
    else
      socket
      |> assign(:dirty?, dirty?)
      |> push_event("unsaved-changes", %{dirty: dirty?})
    end
  end

  defp current_name(%Phoenix.HTML.Form{source: %Ecto.Changeset{} = changeset}) do
    Ecto.Changeset.get_field(changeset, :name) || ""
  end

  defp total_quantity(items) do
    Enum.reduce(items, 0, fn item, acc -> acc + (item.quantity || 0) end)
  end

  defp location_activity_href(edit) do
    case linkable_item_id_for_edit(edit) do
      nil -> nil
      item_id -> ~p"/item/#{item_id}"
    end
  end

  defp field_errors(field) do
    if Phoenix.Component.used_input?(field) do
      Enum.map(field.errors, &translate_error/1)
    else
      []
    end
  end
end
