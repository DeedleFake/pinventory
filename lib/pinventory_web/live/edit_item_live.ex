defmodule PinventoryWeb.EditItemLive do
  use PinventoryWeb, :live_view

  alias Pinventory.Audit
  alias Pinventory.Items
  alias Pinventory.Items.DraftStock
  alias Pinventory.Items.Item
  alias Pinventory.LiveEdits
  alias Pinventory.Locations
  alias Pinventory.NamingConvention
  alias PinventoryWeb.Presence

  import PinventoryWeb.AuditHelpers,
    only: [
      activity_event_line: 1,
      edit_author: 1,
      edit_heading: 1,
      format_event_time: 1,
      linkable_location_id: 1
    ]

  import PinventoryWeb.ConfirmDeleteComponents
  import PinventoryWeb.LiveEditComponents
  import PinventoryWeb.MarkdownComponents
  import PinventoryWeb.NoteHistoryComponents
  import PinventoryWeb.VersionHistoryComponents

  @sections_by_param Map.new(Item.sections(), &{Atom.to_string(&1), &1})

  # The Activity action that saves each section.
  @section_actions %{name: "item.updated", notes: "item.notes_changed", stock: "stock.changed"}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} nav={:items}>
      <div
        id="item-page"
        class="space-y-4"
        phx-hook="UnsavedChanges"
        data-dirty={to_string(@dirty?)}
      >
        <%!-- Save sits up here because a phone keyboard covers the bottom of the page. --%>
        <div class="flex items-center justify-between gap-3">
          <h1 class="shrink-0 text-xl font-semibold tracking-tight">
            {page_heading(@live_action)}
          </h1>
          <div id="item-actions" class="flex flex-wrap items-center justify-end gap-2">
            <p
              :if={@live_action == :edit and @delete_blocked_reason}
              id="item-delete-reason"
              class="w-full text-right text-sm opacity-70 sm:w-auto"
            >
              {@delete_blocked_reason}
            </p>
            <button
              :if={@live_action == :edit}
              type="button"
              id="item-delete"
              class="btn btn-ghost text-error hover:bg-error/10"
              phx-click="open_delete"
              disabled={@delete_blocked_reason != nil}
            >
              <.icon name="hero-trash" class="size-4" /> Delete
            </button>
            <.button
              type="submit"
              form="item-form"
              id="item-save"
              variant="primary"
              disabled={not @dirty? or @invalid_quantities != %{} or @conflicts != []}
            >
              Save
            </.button>
          </div>
        </div>

        <.editors :if={@live_action == :edit} id="item-editors" editors={@editors} />

        <%!-- Name lives in its own form so stock Enter keys do not submit Save. --%>
        <.form
          for={@form}
          id="item-form"
          class="space-y-1"
          phx-change="validate"
          phx-submit="save"
        >
          <.stale_section
            :if={:name in @conflicts}
            id="item-name-stale"
            section="name"
            saved="a new name"
            {stale_by(@item_edits, :name)}
          >
            <p id="item-name-stale-diff" class="text-sm">
              <span class="opacity-70">Their name:</span>
              <span class="font-medium">{@latest.name}</span>
              <span class="opacity-70">· Yours:</span>
              <span class="font-medium">{current_name(@form)}</span>
            </p>
          </.stale_section>

          <div
            id="item-name-section"
            data-name-dirty={to_string(@name_dirty?)}
            class={[
              "relative space-y-1 rounded-xl border px-3 py-2 transition-colors duration-200",
              @name_dirty? && "border-primary ring-1 ring-primary/30 bg-primary/5",
              not @name_dirty? && "border-base-300 bg-base-100"
            ]}
          >
            <.input
              type="text"
              field={@form[:name]}
              label="Name"
              placeholder="Item name..."
              autocomplete="off"
              phx-debounce="300"
              phx-focus="name_focus"
              phx-blur="name_blur"
              wrapperclass="mb-0"
            />

            <p
              :if={@name_dirty?}
              id="item-name-hint"
              class="text-xs text-primary"
            >
              Unsaved name change · was {@baseline_name}
            </p>

            <.suggestion_list
              :if={@live_action == :new and @suggestions != []}
              suggestions={@suggestions}
            />
          </div>

          <.naming_convention_panel text={@naming_convention} />

          <div :if={:notes in @conflicts} class="mt-3">
            <.stale_section
              id="item-notes-stale"
              section="notes"
              saved="new notes"
              {stale_by(@item_edits, :notes)}
            >
              <div class="space-y-1">
                <p class="text-xs font-semibold opacity-70">Notes: their version → yours</p>
                <.text_diff
                  id="item-notes-stale-diff"
                  rows={Pinventory.TextDiff.rows(@latest.notes, @current_notes)}
                />
              </div>
            </.stale_section>
          </div>

          <div
            id="item-notes-section"
            data-notes-dirty={to_string(@notes_dirty?)}
            class={[
              "relative mt-3 space-y-1 rounded-xl border px-3 py-2 transition-colors duration-200",
              @notes_dirty? && "border-primary ring-1 ring-primary/30 bg-primary/5",
              not @notes_dirty? && "border-base-300 bg-base-100"
            ]}
          >
            <div class="flex items-center justify-between gap-2">
              <label for="item_notes" class="text-sm font-medium opacity-80">Notes</label>
              <.edited_menu versions={@note_versions} history_path={&note_history_path(@item, &1)} />
            </div>
            <.input
              type="textarea"
              field={@form[:notes]}
              rows="3"
              placeholder="e.g. Bottom shelf of the fridge"
              phx-debounce="300"
              class="textarea w-full text-sm"
              wrapperclass="mb-0"
            />
            <p :if={@notes_dirty?} id="item-notes-hint" class="text-xs text-primary">
              Unsaved note change<span :if={@restored_from}> · restored from v{@restored_from}</span>
            </p>
          </div>
        </.form>

        <div class="space-y-4">
          <.stock_total
            mode={@stock_total_mode}
            current={@total_current}
            baseline={@total_baseline}
          />

          <h2 class="text-sm font-medium opacity-80">Locations</h2>

          <.stale_section
            :if={:stock in @conflicts}
            id="item-stock-stale"
            section="stock"
            saved="new quantities"
            {stale_by(@item_edits, :stock)}
          >
            <ul id="item-stock-stale-diff" class="space-y-0.5 text-sm">
              <li
                :for={
                  {location, theirs, yours} <- stock_differences(@locations, @latest, @quantities)
                }
                id={"item-stock-stale-diff-#{location.id}"}
              >
                <span class="font-medium">{location.name}</span>
                <span class="opacity-70">· Theirs:</span> {theirs}
                <span class="opacity-70">· Yours:</span> {yours}
              </li>
            </ul>
          </.stale_section>

          <div
            :if={@locations == []}
            id="item-locations-empty"
            class="rounded-xl border border-base-300 px-3 py-8 text-center text-sm opacity-60"
          >
            No locations yet.
            <.link navigate={~p"/locations"} class="link link-primary">
              Add locations
            </.link>
          </div>

          <%!-- Own form so LiveView input events work; separate from name/save form. --%>
          <form
            :if={@locations != []}
            id="item-stock-form"
            class="flex flex-col gap-1"
            phx-submit="stock_noop"
          >
            <div id="item-locations" class="flex flex-col gap-1">
              <.location_row
                :for={location <- @locations}
                location={location}
                quantity={DraftStock.get(@quantities, location.id)}
                invalid_raw={Map.get(@invalid_quantities, location.id)}
                dirty?={Map.get(@location_dirty, location.id, false)}
              />
            </div>
          </form>
        </div>

        <section
          :if={@live_action == :edit}
          id="item-activity"
          class="space-y-3 border-t border-base-300 pt-6"
          aria-labelledby="item-activity-heading"
        >
          <div>
            <h2 id="item-activity-heading" class="text-sm font-medium opacity-80">Activity</h2>
            <p class="mt-0.5 text-xs opacity-60">History for this item</p>
          </div>

          <div
            :if={@item_edits == []}
            id="item-activity-empty"
            class="rounded-xl border border-base-300 px-3 py-6 text-center text-sm opacity-60"
          >
            No activity yet.
          </div>

          <div
            :if={@item_edits != []}
            id="item-activity-list"
            class="flex flex-col gap-1"
          >
            <article
              :for={edit <- @item_edits}
              id={"item-edit-#{edit.edit_id}"}
              class="rounded-xl border border-base-300 bg-base-100 p-4 space-y-2"
            >
              <div class="flex flex-wrap items-baseline justify-between gap-2">
                <p class="text-sm font-medium">{edit_heading(edit)}</p>
                <time
                  class="text-xs tabular-nums opacity-60"
                  datetime={DateTime.to_iso8601(edit.inserted_at)}
                >
                  {format_event_time(edit.inserted_at)}
                </time>
              </div>
              <ul class="space-y-1 border-t border-base-300/80 pt-2">
                <.activity_event_line
                  :for={event <- edit.events}
                  id={"item-event-#{event.id}"}
                  event={event}
                  href={item_activity_event_href(event)}
                  patch={note_event_patch(@item, @note_versions, event)}
                />
              </ul>
            </article>
          </div>
        </section>

        <.history_window
          :if={@note_history}
          id="note"
          title="Note history"
          initial_label="Empty note"
          versions={@note_versions}
          from={@note_history.from}
          to={@note_history.to}
          view={@note_history.view}
          current_text={@current_notes}
          history_path={&note_history_path(@item, &1)}
          close_path={~p"/item/#{@item}"}
        />

        <.name_confirm_delete_modal
          :if={@live_action == :edit and @delete_modal?}
          id_prefix="item-delete"
          title="Delete item"
          entity_name={@item.name}
          confirm_label="Type the item name to confirm"
          form={@delete_form}
          confirm_ready?={@delete_confirm_ready?}
        >
          <:impact>
            <p id="item-delete-impact" class="text-sm opacity-70">
              This will delete {@item.name}.
            </p>
            <p id="item-delete-impact-total" class="text-sm opacity-70">
              Total quantity: {@delete_total}.
            </p>
            <p id="item-delete-impact-locations" class="text-sm opacity-70">
              Locations with stock: {@delete_location_count}.
            </p>
          </:impact>
        </.name_confirm_delete_modal>
      </div>
    </Layouts.app>
    """
  end

  attr :text, :string, required: true

  # A native <details> opens and closes in the browser, so the form keeps what
  # the user typed. ignore_attributes keeps LiveView patches from closing it.
  defp naming_convention_panel(assigns) do
    ~H"""
    <details
      id="item-naming-convention"
      class="group mt-2 rounded-xl border border-base-300 bg-base-100"
      phx-mounted={JS.ignore_attributes(["open"])}
    >
      <summary class="flex cursor-pointer list-none items-center gap-2 rounded-xl px-3 py-2 text-sm font-medium select-none hover:bg-base-200/60 active:bg-base-200 [&::-webkit-details-marker]:hidden">
        <.icon name="hero-book-open" class="size-4 opacity-70" />
        <span class="flex-1 opacity-80">Naming convention</span>
        <.icon
          name="hero-chevron-down"
          class="size-4 opacity-60 transition-transform group-open:rotate-180"
        />
      </summary>
      <div class="space-y-2 border-t border-base-300 px-3 py-2">
        <.markdown
          id="item-naming-convention-body"
          text={@text}
          class="text-sm"
          empty="No naming convention yet."
        />
        <div class="flex justify-end">
          <.link
            href={~p"/items/naming-convention"}
            target="_blank"
            rel="noopener"
            id="item-naming-convention-edit"
            class="btn btn-ghost btn-xs transition-transform active:scale-95"
          >
            Edit <.icon name="hero-arrow-top-right-on-square" class="size-3.5" />
          </.link>
        </div>
      </div>
    </details>
    """
  end

  attr :mode, :atom, required: true
  attr :current, :integer, required: true
  attr :baseline, :integer, required: true

  # Presentation only: mode / totals come from sync_dirty/1.
  defp stock_total(assigns) do
    {chrome_class, accent_class, hint} =
      case assigns.mode do
        :clean ->
          {"border-base-300 bg-base-100 ring-transparent", nil, nil}

        :rebalance ->
          {"border-primary/50 bg-primary/10 ring-primary/25", "text-primary",
           "Unsaved · total unchanged"}

        :total_changed ->
          {"border-warning/50 bg-warning/10 ring-warning/25", "text-warning",
           "Unsaved · total changed"}
      end

    assigns =
      assigns
      |> assign(:chrome_class, chrome_class)
      |> assign(:accent_class, accent_class)
      |> assign(:hint, hint)

    ~H"""
    <%!-- Fixed min-height: dirty content fits without growing; clean content centers. --%>
    <div
      id="item-total"
      data-stock-dirty={to_string(@mode != :clean)}
      data-total-changed={to_string(@mode == :total_changed)}
      class={[
        "flex min-h-20 items-center justify-between gap-4 rounded-2xl border px-4 py-3",
        "ring-1 transition-colors duration-200",
        @chrome_class
      ]}
    >
      <div class="min-w-0">
        <p class="text-xs font-semibold tracking-wide uppercase opacity-60">
          Total quantity
        </p>
        <p
          :if={@hint}
          id="item-total-hint"
          class="mt-0.5 text-xs opacity-70"
        >
          {@hint}
        </p>
      </div>

      <div class="flex shrink-0 items-center gap-2 sm:gap-3">
        <div
          :if={@mode != :clean}
          class="flex min-w-[1.75rem] flex-col items-center text-center leading-none"
        >
          <span class="text-[0.65rem] font-medium uppercase tracking-wide opacity-50">
            Was
          </span>
          <span
            id="item-total-was"
            class="text-lg font-medium tabular-nums opacity-50 line-through decoration-base-content/30"
          >
            {@baseline}
          </span>
        </div>

        <.icon
          :if={@mode != :clean}
          name="hero-arrow-right"
          class={"size-4 shrink-0 sm:size-5 #{@accent_class}"}
        />

        <div class="flex min-w-[1.75rem] flex-col items-center justify-center text-center leading-none">
          <span
            :if={@mode != :clean}
            class={["text-[0.65rem] font-medium uppercase tracking-wide", @accent_class]}
          >
            Now
          </span>
          <span
            id="item-total-value"
            class={[
              "text-3xl font-semibold tracking-tight tabular-nums sm:text-4xl",
              @accent_class
            ]}
          >
            {@current}
          </span>
        </div>
      </div>
    </div>
    """
  end

  attr :suggestions, :list, required: true

  defp suggestion_list(assigns) do
    ~H"""
    <div
      id="item-suggestions"
      class={[
        "absolute z-30 mt-1.5 w-full overflow-hidden rounded-xl",
        "border-2 border-primary/50 bg-base-100 shadow-2xl",
        "ring-4 ring-primary/15"
      ]}
      role="listbox"
      aria-label="Matching items"
    >
      <div class={[
        "flex items-center gap-2 border-b border-primary/20",
        "bg-primary/10 px-3 py-2 text-xs font-semibold tracking-wide",
        "text-primary uppercase"
      ]}>
        <.icon name="hero-magnifying-glass" class="size-3.5 shrink-0 opacity-80" />
        <span>Similar items already exist</span>
      </div>

      <div class="max-h-56 divide-y divide-base-300/80 overflow-y-auto">
        <button
          :for={suggestion <- @suggestions}
          type="button"
          id={"item-suggestion-#{suggestion.id}"}
          role="option"
          class={[
            "flex w-full items-center gap-3 px-3 py-2.5 text-left text-sm",
            "transition-colors hover:bg-primary/15 focus:bg-primary/15 focus:outline-none"
          ]}
          phx-click="select_suggestion"
          phx-value-id={suggestion.id}
        >
          <.icon name="hero-cube" class="size-4 shrink-0 text-primary/70" />
          <span class="min-w-0 flex-1 truncate font-medium">{suggestion.name}</span>
          <span class={[
            "inline-flex shrink-0 items-center gap-1 rounded-full",
            "bg-primary/15 px-2 py-0.5 text-xs font-medium text-primary"
          ]}>
            Open <.icon name="hero-arrow-right" class="size-3" />
          </span>
        </button>
      </div>
    </div>
    """
  end

  attr :location, :map, required: true
  attr :quantity, :integer, required: true
  attr :invalid_raw, :string, default: nil, doc: "typed text that is not a valid quantity"
  attr :dirty?, :boolean, required: true

  defp location_row(assigns) do
    ~H"""
    <div
      id={"location-row-#{@location.id}"}
      data-dirty={to_string(@dirty?)}
      class={[
        "rounded-xl border bg-base-100 p-2 transition-all",
        @dirty? && "border-primary ring-1 ring-primary/30 bg-primary/5",
        (not @dirty? and @quantity > 0) && "border-primary/40 bg-primary/5",
        (not @dirty? and @quantity == 0) && "border-base-300 hover:border-base-content/20"
      ]}
    >
      <div class="flex flex-row items-center gap-2">
        <div class="min-w-0 flex-1 truncate px-1 text-sm font-medium">
          {@location.name}
        </div>

        <div class="flex shrink-0 items-center gap-1">
          <button
            type="button"
            id={"quantity-dec-#{@location.id}"}
            class="btn btn-sm btn-square btn-ghost"
            phx-click="adjust"
            phx-value-location-id={@location.id}
            phx-value-delta="-1"
            disabled={@quantity == 0}
            aria-label={"Decrease #{@location.name}"}
          >
            <.icon name="hero-minus" class="size-4" />
          </button>

          <input
            type="number"
            id={"quantity-#{@location.id}"}
            name={"quantities[#{@location.id}]"}
            value={@invalid_raw || @quantity}
            min="0"
            max={DraftStock.max_quantity()}
            step="1"
            class={[
              "input input-sm no-spinner w-20 text-center tabular-nums",
              @invalid_raw && "input-error"
            ]}
            aria-invalid={to_string(@invalid_raw != nil)}
            aria-describedby={@invalid_raw && "quantity-error-#{@location.id}"}
            phx-change="set_quantity"
          />

          <button
            type="button"
            id={"quantity-inc-#{@location.id}"}
            class="btn btn-sm btn-square btn-ghost"
            phx-click="adjust"
            phx-value-location-id={@location.id}
            phx-value-delta="1"
            disabled={@quantity >= DraftStock.max_quantity()}
            aria-label={"Increase #{@location.name}"}
          >
            <.icon name="hero-plus" class="size-4" />
          </button>
        </div>
      </div>
      <p
        :if={@invalid_raw}
        id={"quantity-error-#{@location.id}"}
        class="px-1 pt-1 text-right text-xs text-error"
      >
        Enter a whole number from 0 to {DraftStock.max_quantity()}.
      </p>
    </div>
    """
  end

  # Delay hide so a click on a suggestion can run before the list is removed.
  @hide_suggestions_ms 200

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:suggestions, [])
     |> assign(:show_suggestions?, false)
     |> assign(:hide_suggestions_ref, nil)
     |> assign(:name_dirty?, false)
     |> assign(:dirty?, false)
     |> assign(:stock_total_mode, :clean)
     |> assign(:total_current, 0)
     |> assign(:total_baseline, 0)
     |> assign(:location_dirty, %{})
     |> assign(:invalid_quantities, %{})
     |> assign(:item_edits, [])
     |> assign(:note_versions, [])
     |> assign(:notes_dirty?, false)
     |> assign(:restored_from, nil)
     |> assign(:note_history, nil)
     |> assign(:latest, nil)
     |> assign(:conflicts, [])
     |> assign(:editors, [])
     |> assign(:delete_modal?, false)
     |> assign(:delete_form, delete_form(""))
     |> assign(:delete_confirm_ready?, false)
     |> assign(:delete_blocked_reason, nil)
     |> assign(:delete_total, 0)
     |> assign(:delete_location_count, 0)
     |> assign(:naming_convention, NamingConvention.current().text)
     |> tap(fn socket ->
       if connected?(socket) do
         LiveEdits.subscribe(:naming_convention)
         Locations.subscribe()
       end
     end)}
  end

  @impl true
  def handle_params(%{"item_id" => item_id} = params, _uri, socket) do
    socket =
      case socket.assigns do
        %{item: %Item{id: ^item_id}} -> socket
        _ -> load_item(socket, item_id)
      end

    {:noreply, apply_note_param(socket, params["note"])}
  end

  def handle_params(_params, _uri, socket) do
    item = %Item{}
    locations = Locations.list()
    quantities = DraftStock.from_locations(locations)

    socket =
      socket
      |> assign(:page_title, "New item")
      |> assign(:live_action, :new)
      |> assign(:item, item)
      |> assign(:locations, locations)
      |> assign(:baseline_name, "")
      |> assign(:baseline_quantities, quantities)
      |> assign(:quantities, quantities)
      |> assign(:invalid_quantities, %{})
      |> assign(:form, to_item_form(Items.change_item(item)))
      |> assign(:item_edits, [])
      |> assign(:note_versions, [])
      |> clear_suggestions()
      |> close_delete_modal()
      |> sync_dirty()

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", params, socket) do
    name = get_in(params, ["item", "name"]) || ""
    notes = get_in(params, ["item", "notes"]) || current_notes(socket.assigns)

    form =
      socket.assigns.item
      |> Items.change_item(%{"name" => name, "notes" => notes})
      |> Map.put(:action, :validate)
      |> to_item_form()

    suggestions =
      if socket.assigns.show_suggestions? do
        load_suggestions(socket.assigns.live_action, name)
      else
        []
      end

    restored_from =
      if current_notes(%{form: form}) == current_notes(socket.assigns),
        do: socket.assigns.restored_from

    {:noreply,
     socket
     |> assign(:form, form)
     |> assign(:suggestions, suggestions)
     |> assign(:restored_from, restored_from)
     |> sync_dirty()}
  end

  def handle_event("name_focus", _params, socket) do
    name = current_name(socket.assigns.form)

    {:noreply,
     socket
     |> cancel_hide_suggestions()
     |> assign(:show_suggestions?, true)
     |> assign(:suggestions, load_suggestions(socket.assigns.live_action, name))}
  end

  def handle_event("name_blur", _params, socket) do
    ref = make_ref()
    Process.send_after(self(), {:hide_name_suggestions, ref}, @hide_suggestions_ms)

    {:noreply, assign(socket, :hide_suggestions_ref, ref)}
  end

  def handle_event("set_quantity", params, socket) do
    case quantity_change_from_params(params) do
      {:ok, location_id, raw} ->
        {:noreply, put_typed_quantity(socket, location_id, DraftStock.parse_quantity(raw), raw)}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("adjust", %{"location-id" => location_id, "delta" => delta}, socket) do
    case parse_adjust_delta(delta) do
      {:ok, delta} ->
        quantities = DraftStock.adjust(socket.assigns.quantities, location_id, delta)

        {:noreply,
         socket
         |> assign(:quantities, quantities)
         |> update(:invalid_quantities, &Map.delete(&1, location_id))
         |> sync_dirty()}

      :error ->
        {:noreply, socket}
    end
  end

  # Picking a suggestion drops the typed name, so only other edits need a warning.
  def handle_event("select_suggestion", %{"id" => id}, socket) do
    socket = clear_suggestions(socket)
    to = ~p"/item/#{id}"

    if section_dirty?(socket.assigns, :stock) or section_dirty?(socket.assigns, :notes) do
      {:noreply, push_event(socket, "confirm-leave", %{to: to})}
    else
      {:noreply, socket |> assign_dirty(false) |> push_navigate(to: to)}
    end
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
      socket.assigns.live_action != :edit ->
        {:noreply, socket}

      unsaved_name?(socket) ->
        {:noreply,
         socket
         |> close_delete_modal()
         |> put_flash(:error, "Save or revert the name first.")}

      not confirm_name_matches?(raw_name, saved_name(socket)) ->
        {:noreply, assign_delete_form(socket, raw_name)}

      true ->
        case Items.delete_item(socket.assigns.current_scope, socket.assigns.item) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign_dirty(false)
             |> put_flash(:info, "Item deleted")
             |> push_navigate(to: ~p"/")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Could not delete the item")}
        end
    end
  end

  def handle_event(event, _params, %{assigns: %{note_history: nil}} = socket)
      when event in ~w(compare_versions set_diff_view),
      do: {:noreply, socket}

  def handle_event("compare_versions", %{"from" => from, "to" => to}, socket) do
    {:noreply,
     update(socket, :note_history, fn history ->
       %{history | from: note_number(socket, from), to: note_number(socket, to)}
     end)}
  end

  def handle_event("set_diff_view", %{"view" => view}, socket) when view in ~w(inline split) do
    {:noreply, update(socket, :note_history, &%{&1 | view: String.to_existing_atom(view)})}
  end

  # Restore only fills the form. The normal Save writes it as a new version.
  def handle_event("restore_version", %{"number" => number}, socket) do
    number = note_number(socket, number)
    text = Enum.at(socket.assigns.note_versions, number).text

    form =
      socket.assigns.item
      |> Items.change_item(%{"name" => current_name(socket.assigns.form), "notes" => text})
      |> to_item_form()

    {:noreply,
     socket
     |> assign(:form, form)
     |> assign(:restored_from, number)
     |> sync_dirty()
     |> push_patch(to: ~p"/item/#{socket.assigns.item}")}
  end

  # Takes the section from the newer saved item as the baseline and keeps the
  # user's edits to it, so the unsaved highlights show what Save would change
  # on top of their version.
  def handle_event("keep_my_edits", %{"section" => section}, socket) do
    section = Map.fetch!(@sections_by_param, section)
    name = current_name(socket.assigns.form)
    notes = current_notes(socket.assigns)

    {:noreply,
     socket
     |> assign_base(Item.put_section(socket.assigns.item, socket.assigns.latest, section))
     |> put_drafts(name, notes)
     |> update(:conflicts, &List.delete(&1, section))
     |> sync_dirty()}
  end

  def handle_event("load_latest", %{"section" => section}, socket) do
    section = Map.fetch!(@sections_by_param, section)

    {:noreply,
     socket
     |> load_section(socket.assigns.latest, section)
     |> update(:conflicts, &List.delete(&1, section))
     |> sync_dirty()}
  end

  # Stock form only exists so LiveView can serialize inputs; Enter must not navigate.
  def handle_event("stock_noop", _params, socket), do: {:noreply, socket}

  # The disabled Save button is only a browser hint; refuse a save that still arrives.
  def handle_event("save", _params, socket) when socket.assigns.invalid_quantities != %{} do
    {:noreply, socket}
  end

  def handle_event("save", params, socket) do
    name = get_in(params, ["item", "name"]) || current_name(socket.assigns.form)
    notes = get_in(params, ["item", "notes"]) || current_notes(socket.assigns)
    quantities = socket.assigns.quantities
    attrs = %{"name" => name, "notes" => notes}
    scope = socket.assigns.current_scope

    result =
      case socket.assigns.live_action do
        :new -> Items.create_item(scope, attrs, quantities)
        :edit -> Items.update_item(scope, socket.assigns.item, attrs, quantities)
      end

    case result do
      {:ok, item} ->
        message = if socket.assigns.live_action == :new, do: "Item created", else: "Item saved"

        socket =
          socket
          |> assign_dirty(false)
          |> put_flash(:info, message)

        socket =
          if socket.assigns.live_action == :new do
            push_navigate(socket, to: ~p"/item/#{item.id}")
          else
            show_item(socket, item)
          end

        {:noreply, socket}

      {:error, %Ecto.Changeset{data: %Item{}} = changeset} ->
        suggestions =
          if socket.assigns.show_suggestions? do
            load_suggestions(socket.assigns.live_action, name)
          else
            []
          end

        {:noreply,
         socket
         |> assign(:form, to_item_form(changeset, action: :validate))
         |> assign(:suggestions, suggestions)
         |> sync_dirty()}

      {:error, :stale} ->
        {:noreply,
         socket
         |> put_drafts(name, notes)
         |> sync_dirty()
         |> reconcile(Items.get_item(socket.assigns.item.id))}

      {:error, %Ecto.Changeset{data: %Items.ItemLocation{}} = changeset} ->
        {:noreply,
         socket
         |> reload_locations(Locations.list())
         |> put_flash(:error, stock_save_error_message(changeset))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not save item stock")}
    end
  end

  @impl true
  def handle_info(
        {:hide_name_suggestions, ref},
        %{assigns: %{hide_suggestions_ref: ref}} = socket
      ) do
    {:noreply, clear_suggestions(socket)}
  end

  def handle_info({:hide_name_suggestions, _ref}, socket), do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    {:noreply, Presence.refresh_editors(socket)}
  end

  def handle_info({LiveEdits, {:item, id}, :saved}, socket) do
    {:noreply, reconcile(socket, Items.get_item(id))}
  end

  def handle_info({LiveEdits, {:item, _id}, :deleted}, socket) do
    {:noreply, reconcile(socket, nil)}
  end

  def handle_info({:locations_changed, _by}, socket) do
    {:noreply, reload_locations(socket, Locations.list())}
  end

  def handle_info({LiveEdits, :naming_convention, :saved}, socket) do
    {:noreply, assign(socket, :naming_convention, NamingConvention.current().text)}
  end

  # Brings the page up to a newer saved item, one section at a time. A section
  # with no unsaved edits reloads in place. A section with unsaved edits keeps
  # them and shows a warning, until the user keeps or drops them.
  defp reconcile(socket, nil) do
    socket
    |> assign_dirty(false)
    |> put_flash(:error, "Someone deleted this item, so your changes were not saved.")
    |> push_navigate(to: ~p"/")
  end

  defp reconcile(socket, %Item{} = latest) do
    {conflicts, reloads} =
      socket.assigns.item
      |> Item.changed_sections(latest)
      |> Enum.split_with(&section_dirty?(socket.assigns, &1))

    reloads
    |> Enum.reduce(socket, fn section, acc ->
      acc |> load_section(latest, section) |> reload_field(section, acc.assigns)
    end)
    |> assign(:latest, latest)
    |> assign(:conflicts, conflicts)
    |> assign(:item_edits, Audit.list_edits_for_item(latest.id))
    |> assign(:note_versions, Items.note_versions(latest.id))
    |> sync_dirty()
  end

  defp section_dirty?(assigns, :name), do: assigns.name_dirty?
  defp section_dirty?(assigns, :notes), do: assigns.notes_dirty?

  defp section_dirty?(assigns, :stock),
    do: assigns.stock_total_mode != :clean or assigns.invalid_quantities != %{}

  # Takes one section of `latest` as both the baseline and the draft.
  defp load_section(socket, latest, section) do
    name = current_name(socket.assigns.form)
    notes = current_notes(socket.assigns)
    socket = assign_base(socket, Item.put_section(socket.assigns.item, latest, section))

    case section do
      :name ->
        put_drafts(socket, latest.name, notes)

      :notes ->
        socket |> put_drafts(name, latest.notes) |> assign(:restored_from, nil)

      :stock ->
        socket
        |> assign(:quantities, socket.assigns.baseline_quantities)
        |> assign(:invalid_quantities, %{})
    end
  end

  # LiveView leaves a focused field's text alone, so the browser swaps in the
  # reloaded value itself when the field still shows the old one.
  defp reload_field(socket, :name, before) do
    push_event(socket, "reload-field", %{
      id: "item_name",
      from: current_name(before.form),
      to: current_name(socket.assigns.form)
    })
  end

  defp reload_field(socket, :notes, before) do
    push_event(socket, "reload-field", %{
      id: "item_notes",
      from: current_notes(before) || "",
      to: current_notes(socket.assigns) || ""
    })
  end

  defp reload_field(socket, :stock, _before), do: socket

  # Who saved a section last, and that save's Activity heading.
  defp stale_by(edits, section) do
    case Enum.find(edits, fn edit ->
           Enum.any?(edit.events, &(&1.action == @section_actions[section]))
         end) do
      nil -> %{by: "Someone else", their_edit: nil}
      edit -> %{by: edit_author(edit), their_edit: edit_heading(edit)}
    end
  end

  defp stock_differences(locations, latest, quantities) do
    theirs = Items.stock_map(latest)

    for location <- locations,
        their_count = Map.get(theirs, location.id, 0),
        your_count = DraftStock.get(quantities, location.id),
        their_count != your_count,
        do: {location, their_count, your_count}
  end

  defp item_activity_event_href(event) do
    case linkable_location_id(event) do
      nil -> nil
      location_id -> ~p"/location/#{location_id}"
    end
  end

  defp load_item(socket, item_id) do
    case Items.get_item(item_id) do
      nil ->
        socket
        |> put_flash(:error, "Item not found.")
        |> push_navigate(to: ~p"/")

      item ->
        if connected?(socket), do: LiveEdits.subscribe({:item, item.id})

        socket
        |> assign(:live_action, :edit)
        |> Presence.track_editor({:item, item.id})
        |> assign(:locations, Locations.list())
        |> show_item(item)
        |> close_delete_modal()
    end
  end

  defp reload_locations(socket, locations) do
    ids = MapSet.new(locations, & &1.id)

    dropped =
      for location <- socket.assigns.locations,
          not MapSet.member?(ids, location.id),
          Map.get(socket.assigns.location_dirty, location.id, false) or
            Map.has_key?(socket.assigns.invalid_quantities, location.id),
          do: location.name

    socket
    |> assign(:locations, locations)
    |> update(:quantities, &DraftStock.from_locations(locations, &1))
    |> update(:baseline_quantities, &DraftStock.from_locations(locations, &1))
    |> update(:invalid_quantities, &Map.filter(&1, fn {id, _} -> MapSet.member?(ids, id) end))
    |> sync_dirty()
    |> put_dropped_flash(dropped)
  end

  defp put_dropped_flash(socket, []), do: socket

  defp put_dropped_flash(socket, names) do
    put_flash(
      socket,
      :error,
      "#{Enum.join(names, ", ")} was deleted, so the quantity you typed there was dropped."
    )
  end

  defp show_item(socket, %Item{} = item) do
    socket = assign_base(socket, item)

    socket
    |> assign(:quantities, socket.assigns.baseline_quantities)
    |> assign(:invalid_quantities, %{})
    |> assign(:form, to_item_form(Items.change_item(item)))
    |> assign(:item_edits, Audit.list_edits_for_item(item.id))
    |> assign(:note_versions, Items.note_versions(item.id))
    |> assign(:restored_from, nil)
    |> assign(:latest, nil)
    |> assign(:conflicts, [])
    |> clear_suggestions()
    |> sync_dirty()
  end

  # The saved item the page's edits start from. Its sections can come from
  # different reads, as each one reloads or is kept on its own.
  defp assign_base(socket, %Item{} = item) do
    socket
    |> assign(:item, item)
    |> assign(:page_title, item.name)
    |> assign(:baseline_name, item.name)
    |> assign(
      :baseline_quantities,
      DraftStock.from_locations(socket.assigns.locations, Items.stock_map(item))
    )
  end

  defp put_drafts(socket, name, notes) do
    form =
      socket.assigns.item
      |> Items.change_item(%{"name" => name, "notes" => notes})
      |> to_item_form()

    assign(socket, :form, form)
  end

  defp apply_note_param(%{assigns: %{note_versions: versions}} = socket, number)
       when is_binary(number) and versions != [] do
    case Integer.parse(number) do
      {n, ""} when n >= 0 and n < length(versions) ->
        view = if socket.assigns.note_history, do: socket.assigns.note_history.view, else: :inline

        socket
        |> clear_flash()
        |> assign(:note_history, %{from: max(n - 1, 0), to: n, view: view})

      _ ->
        assign(socket, :note_history, nil)
    end
  end

  defp apply_note_param(socket, _number), do: assign(socket, :note_history, nil)

  defp note_number(socket, raw) do
    raw
    |> String.to_integer()
    |> max(0)
    |> min(length(socket.assigns.note_versions) - 1)
  end

  defp note_history_path(item, number), do: ~p"/item/#{item}?note=#{number}"

  defp note_event_patch(item, versions, %{action: "item.notes_changed", id: event_id}) do
    case Enum.find(versions, &(&1.event_id == event_id)) do
      nil -> nil
      version -> note_history_path(item, version.number)
    end
  end

  defp note_event_patch(_item, _versions, _event), do: nil

  defp page_heading(:new), do: "New item"
  defp page_heading(:edit), do: "Edit item"

  defp stock_save_error_message(%Ecto.Changeset{} = changeset) do
    case Keyword.get(changeset.errors, :location_id) do
      {msg, _opts} -> "Could not save item stock: location #{msg}"
      nil -> "Could not save item stock"
    end
  end

  defp to_item_form(changeset, opts \\ []) do
    to_form(changeset, Keyword.merge([as: :item, id: "item"], opts))
  end

  defp load_suggestions(:new, name) do
    name = String.trim(name)

    if String.length(name) >= 2 do
      Items.suggest_items(name)
    else
      []
    end
  end

  defp load_suggestions(:edit, _name), do: []

  defp clear_suggestions(socket) do
    socket
    |> cancel_hide_suggestions()
    |> assign(:show_suggestions?, false)
    |> assign(:suggestions, [])
  end

  defp cancel_hide_suggestions(socket), do: assign(socket, :hide_suggestions_ref, nil)

  defp parse_adjust_delta("1"), do: {:ok, 1}
  defp parse_adjust_delta("-1"), do: {:ok, -1}
  defp parse_adjust_delta(_), do: :error

  # A typo keeps the last valid quantity and blocks Save. Saving 0 would remove the stock.
  defp put_typed_quantity(socket, location_id, {:ok, quantity}, _raw) do
    socket
    |> assign(:quantities, DraftStock.put(socket.assigns.quantities, location_id, quantity))
    |> update(:invalid_quantities, &Map.delete(&1, location_id))
    |> sync_dirty()
  end

  defp put_typed_quantity(socket, location_id, :error, raw) do
    socket
    |> update(:invalid_quantities, &Map.put(&1, location_id, raw))
    |> sync_dirty()
  end

  # Browser form change events send quantities[id] and _target, not phx-value-location-id.
  defp quantity_change_from_params(%{
         "_target" => ["quantities", location_id],
         "quantities" => quantities
       })
       when is_binary(location_id) and is_map(quantities) do
    {:ok, location_id, Map.get(quantities, location_id, "0")}
  end

  defp quantity_change_from_params(%{"location-id" => location_id} = params)
       when is_binary(location_id) do
    raw =
      get_in(params, ["quantities", location_id]) ||
        Map.get(params, "quantity") ||
        "0"

    {:ok, location_id, raw}
  end

  defp quantity_change_from_params(%{"quantities" => quantities}) when is_map(quantities) do
    case Map.to_list(quantities) do
      [{location_id, raw}] when is_binary(location_id) -> {:ok, location_id, raw}
      _ -> :error
    end
  end

  defp quantity_change_from_params(_), do: :error

  # Single owner of dirty / total-mode rules for name, stock, rows, and save.
  defp sync_dirty(socket) do
    name = current_name(socket.assigns.form)
    quantities = socket.assigns.quantities
    baseline_quantities = socket.assigns.baseline_quantities
    stock_dirty? = DraftStock.dirty?(quantities, baseline_quantities)
    total_current = DraftStock.total(quantities)
    total_baseline = DraftStock.total(baseline_quantities)

    # Only flag on edit: new items always start from an empty baseline name.
    name_dirty? = socket.assigns.live_action == :edit and name != socket.assigns.baseline_name

    stock_total_mode =
      cond do
        not stock_dirty? -> :clean
        total_current != total_baseline -> :total_changed
        true -> :rebalance
      end

    location_dirty =
      Map.new(quantities, fn {location_id, qty} ->
        {location_id, qty != DraftStock.get(baseline_quantities, location_id)}
      end)

    notes_dirty? = current_notes(socket.assigns) != socket.assigns.item.notes

    dirty? =
      name != socket.assigns.baseline_name or stock_dirty? or notes_dirty? or
        socket.assigns.invalid_quantities != %{}

    socket
    |> assign(:name_dirty?, name_dirty?)
    |> assign(:notes_dirty?, notes_dirty?)
    |> assign(:current_notes, current_notes(socket.assigns))
    |> assign(:restored_from, notes_dirty? && socket.assigns.restored_from)
    |> assign(:stock_total_mode, stock_total_mode)
    |> assign(:total_current, total_current)
    |> assign(:total_baseline, total_baseline)
    |> assign(:location_dirty, location_dirty)
    |> assign(:delete_blocked_reason, item_delete_blocked_reason(name_dirty?))
    |> assign_dirty(dirty?)
  end

  defp item_delete_blocked_reason(true), do: "Save or revert the name first."
  defp item_delete_blocked_reason(false), do: nil

  defp open_delete_modal(socket) do
    cond do
      socket.assigns.live_action != :edit ->
        socket

      unsaved_name?(socket) ->
        socket

      true ->
        {total, location_count} = item_stock_summary(socket.assigns.item)

        socket
        |> assign(:delete_modal?, true)
        |> assign(:delete_total, total)
        |> assign(:delete_location_count, location_count)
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
    socket.assigns.live_action == :edit and
      current_name(socket.assigns.form) != saved_name(socket)
  end

  defp saved_name(%{assigns: %{item: %Item{name: name}}}) when is_binary(name), do: name
  defp saved_name(_), do: ""

  defp item_stock_summary(%Item{} = item) do
    stock = Items.stock_map(item)
    {stock |> Map.values() |> Enum.sum(), map_size(stock)}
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

  defp current_notes(%{form: %Phoenix.HTML.Form{source: %Ecto.Changeset{} = changeset}}) do
    Ecto.Changeset.get_field(changeset, :notes)
  end

  defp current_name(%Phoenix.HTML.Form{source: %Ecto.Changeset{} = changeset}) do
    Ecto.Changeset.get_field(changeset, :name) || ""
  end
end
