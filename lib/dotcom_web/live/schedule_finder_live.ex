defmodule DotcomWeb.ScheduleFinderLive do
  @moduledoc """
  The primary view for looking up schedules, predictions, and relevant alerts
  for a given route/direction/stop.
  """

  use DotcomWeb, :live_view

  import CSSHelpers
  import DotcomWeb.Components.Alerts
  import Dotcom.Alerts, only: [subheading_data: 1]
  import Dotcom.Utils.ServiceDateTime, only: [service_date: 0]
  import Dotcom.Utils.Time, only: [format!: 2]
  import DotcomWeb.RouteComponents, only: [lined_list: 1]

  alias Dotcom.InSeatTransfers
  alias Dotcom.ServicePatterns
  alias DotcomWeb.Components.Departures
  alias DotcomWeb.Live.UpcomingDeparturesLive
  alias DotcomWeb.RouteComponents
  alias MbtaMetro.Components.SystemIcons
  alias Phoenix.LiveView
  alias Phoenix.LiveView.AsyncResult
  alias Phoenix.LiveView.JS
  alias Routes.Route
  alias Stops.Stop

  @date_time Application.compile_env!(:dotcom, :date_time_module)
  @routes_repo Application.compile_env!(:dotcom, :repo_modules)[:routes]
  @schedule_finder Application.compile_env!(:dotcom, :schedule_finder_module)
  @stops_repo Application.compile_env!(:dotcom, :repo_modules)[:stops]

  @impl LiveView
  # If no params are passed, forward the user to the schedule page
  def mount(params, _session, socket) when params == %{} do
    {:ok, push_navigate(socket, to: ~p"/schedules")}
  end

  # Assigns are already set!
  def mount(_params, _session, %{assigns: %{route: route}} = socket) when not is_nil(route) do
    {:ok, socket}
  end

  # Compute all the things
  def mount(params, _session, socket) do
    case validate_params(params) do
      {:ok, %{route: route, stop: stop, direction_id: direction_id}} ->
        today = service_date()
        yesterday = today |> Date.shift(day: -1)

        yesterday_service_date? =
          future_trips_from_yesterdays_service?(%{
            direction_id: direction_id,
            now: @date_time.now(),
            route_id: route.id,
            stop_id: stop.id,
            yesterday: yesterday
          })

        {
          :ok,
          socket
          |> subscribe_to_alerts()
          |> assign_new(:route, fn -> route end)
          |> assign_page_title(route)
          |> assign(:today, today)
          |> assign_new(:vehicle_name, fn -> Route.vehicle_name(route) end)
          |> assign_new(:direction_id, fn -> direction_id end)
          |> assign_new(:stop, fn -> stop end)
          |> assign_new(:alerts, fn -> [] end)
          |> assign_new(:loaded_trips, fn -> %{} end)
          |> assign_new(:served_dates, fn ->
            ServicePatterns.served_dates_for_route(route.id)
          end)
          |> assign_new(:service_today?, fn %{served_dates: dates} ->
            today in dates
          end)
          |> assign_new(:holiday_services, fn ->
            ServicePatterns.upcoming_holidays_and_service(route.id)
          end)
          |> assign(:daily_schedule_date, if(yesterday_service_date?, do: yesterday, else: today))
          |> assign_alerts()
          |> assign_departures()
          |> assign_duplex_stop?()
        }

      _ ->
        # Raising this error will render the 404 page
        raise DotcomWeb.NotFoundError
    end
  end

  @impl LiveView
  def terminate(_, _) do
    # stop listening for new alerts
    _ = Alerts.Cache.Store.unsubscribe()
  end

  @impl LiveView
  def render(assigns) do
    ~H"""
    <.route_banner route={@route} direction_id={@direction_id} duplex_stop={@duplex_stop} />
    <.stop_banner stop={@stop} />
    <div
      class="container"
      id={"#{@route.id}-#{@direction_id}-#{@stop.id}-schedule-finder"}
    >
      <div class="flex flex-col gap-y-xl max-w-xl mx-auto mt-xl relative">
        <.alert_banner alerts={@alerts} />
        <section>
          <h2 class="mt-0 mb-md">{~t"Upcoming Departures"}</h2>
          <%= if @service_today? do %>
            {live_render(@socket, UpcomingDeparturesLive,
              id: "upcoming-#{@route.id}-#{@direction_id}-#{@stop.id}",
              session: %{
                "route_id" => @route.id,
                "direction_id" => @direction_id,
                "stop_id" => @stop.id
              }
            )}
          <% else %>
            <.callout>{~t(No service today)}</.callout>
          <% end %>
        </section>
        <section>
          <h2 class="mt-0 mb-md">{~t(Daily Schedules)}</h2>
          <.service_picker
            :if={length(@served_dates) > 0}
            id={"service-picker-#{@route.id}"}
            today={@today}
            displayed_date={@daily_schedule_date}
            valid_dates={@served_dates}
            holiday_services={@holiday_services}
          />
          <h3 class="mb-sm text-lg">
            {format!(@daily_schedule_date, :date_full_ordinal)}
          </h3>
          <.async_result :let={departures} assign={@departures}>
            <:loading>
              <div class="mt-lg mb-md flex justify-center" data-test="departures_loading">
                <.spinner aria_label={~t"Loading schedules for selected service"} />
              </div>
            </:loading>
            <:failed :let={_fail}>
              <.error_container data-test="departures_error">
                {~t"There was a problem loading schedules"}
              </.error_container>
            </:failed>
            <%= if length(departures) > 0 do %>
              <div
                id="departures-container"
                phx-mounted={
                  JS.transition({"transition-opacity ease-out", "opacity-30", "opacity-100"})
                }
                phx-remove={
                  JS.transition({"transition-opacity ease-in", "opacity-100", "opacity-30"})
                }
              >
                <%= if @route.type in [0, 1] do %>
                  <div
                    :for={
                      {route, destination, times} <-
                        get_subway_groups(departures, @direction_id, @stop.id)
                    }
                    class="mt-md mb-md"
                    data-test="subway_group"
                  >
                    <.subway_destination route={route} destination={destination} />
                    <.first_last times={times} vehicle_name={@vehicle_name} />
                  </div>
                <% else %>
                  <.first_last
                    times={Enum.map(departures, & &1.time)}
                    vehicle_name={@vehicle_name}
                  />
                  <.departures_table departures={departures} loaded_trips={@loaded_trips} />
                <% end %>
              </div>
            <% else %>
              <.callout data-test="no_service">
                {no_service_message(@route, @stop, @daily_schedule_date)}
              </.callout>
            <% end %>
          </.async_result>
        </section>
      </div>
    </div>
    """
  end

  @impl LiveView
  def handle_params(params, _uri, socket) do
    case validate_params(params) do
      {:ok, %{route: route, stop: stop, direction_id: direction_id}} ->
        {:noreply,
         socket
         |> assign(:route, route)
         |> assign(:stop, stop)
         |> assign(:direction_id, direction_id)}

      _ ->
        {:noreply, socket}
    end
  end

  @impl LiveView
  def handle_event(
        "open_trip",
        %{"schedule_id" => schedule_id, "stop_sequence" => stop_sequence, "trip" => trip_id},
        socket
      ) do
    date = socket.assigns.daily_schedule_date
    loaded_trips = socket.assigns.loaded_trips

    if Map.get(loaded_trips, schedule_id) do
      {:noreply, socket}
    else
      socket =
        update(socket, :loaded_trips, &Map.put(&1, schedule_id, AsyncResult.loading()))

      {stop_sequence, _} = Integer.parse(stop_sequence)

      GenServer.cast(
        self(),
        {:get_next, {schedule_id, [trip_id, stop_sequence, date]}}
      )

      {:noreply, socket}
    end
  end

  def handle_event("select_service", %{"date" => selected_service_date}, socket) do
    case Date.from_iso8601(selected_service_date) do
      {:ok, date} ->
        {:noreply,
         socket
         |> assign(:daily_schedule_date, date)
         |> assign_departures()}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("koyomi:days", params, socket) do
    Koyomi.Live.handle_days(socket, params, &service_days(&1, socket.assigns))
  end

  def handle_event(
        "toggle_direction",
        _,
        %{assigns: %{route: route, stop: stop, direction_id: direction_id}} = socket
      ) do
    new_dir = 1 - direction_id

    {:noreply,
     socket
     |> assign(:direction_id, new_dir)
     |> assign_departures()
     |> push_patch(
       to: "/departures/?route_id=#{route.id}&stop_id=#{stop.id}&direction_id=#{new_dir}",
       replace: true
     )}
  end

  def handle_event(_, _, socket), do: {:noreply, socket}

  @impl Phoenix.LiveView
  def handle_cast({:get_next, {schedule_id, args}}, socket) do
    {:noreply,
     socket
     |> update(:loaded_trips, fn loaded_trips, %{stop: stop} ->
       result =
         case Kernel.apply(@schedule_finder, :next_arrivals, args) do
           {:ok, arrivals} ->
             arrivals
             |> trim_arrivals(stop)
             |> AsyncResult.ok()

           error ->
             AsyncResult.failed(error, :reason)
         end

       Map.put(loaded_trips, schedule_id, result)
     end)}
  end

  @impl LiveView
  def handle_info(%{event: "alerts_updated"}, socket) do
    {:noreply, assign_alerts(socket)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp subscribe_to_alerts(socket) do
    if connected?(socket) do
      _ = Alerts.Cache.Store.subscribe()
      socket
    else
      socket
    end
  end

  defp validate_params(%{
         "direction_id" => direction,
         "route_id" => route_id,
         "stop_id" => stop_id
       }) do
    with {direction_id, _} when direction_id in [0, 1] <- Integer.parse(direction),
         %Route{} = route <- @routes_repo.get(route_id),
         %Stop{} = stop <- @stops_repo.get(stop_id) do
      {:ok, %{route: route, stop: stop, direction_id: direction_id}}
    else
      _ ->
        :error
    end
  end

  defp validate_params(_), do: :error

  defp assign_page_title(assigns, %{name: long_name}) do
    assigns |> assign(:page_title, long_name <> " | " <> ~t(Departures) <> " | " <> ~t(MBTA))
  end

  defp assign_alerts(%{assigns: %{stop: stop}} = socket) when not is_nil(stop) do
    route = socket.assigns.route

    direction = socket.assigns.direction_id

    alerts =
      @schedule_finder.current_alerts(stop, route)
      |> Enum.filter(fn %{informed_entity: %{direction_id: direction_id}} ->
        Enum.any?([nil, direction], &(&1 in direction_id))
      end)
      |> filter_stale_alerts(stop)
      |> Enum.map(fn alert ->
        Map.put(
          alert,
          :subheading_data,
          subheading_data(status: alert.effect, alerts: [alert], route_ids: [route.id])
        )
      end)

    assign(socket, :alerts, alerts)
  end

  defp assign_alerts(socket), do: assign(socket, :alerts, [])

  # Returns alerts that are fresh or are for this stop.  Stale alerts not for this stop will be filtered out.
  defp filter_stale_alerts(alerts, stop) do
    alerts
    |> Enum.filter(fn alert ->
      alert.informed_entity.stop
      |> Enum.any?(fn alert_stop -> alert_stop == stop.id end) or
        !(alert |> Alerts.Alert.stale?())
    end)
  end

  defp assign_departures(socket) do
    route_id = socket.assigns.route.id
    direction_id = socket.assigns.direction_id
    date = socket.assigns.daily_schedule_date
    stop = socket.assigns.stop

    if stop do
      assign_async(
        socket,
        :departures,
        fn ->
          get_departures(route_id, direction_id, stop.id, date)
        end,
        reset: true
      )
    else
      assign(socket, :departures, AsyncResult.ok([]))
    end
  end

  defp trim_arrivals(arrivals, stop) do
    InSeatTransfers.trim_at_return(arrivals, &(&1.stop_id == stop.id))
  end

  defp get_departures(route_id, direction_id, stop_id, date) do
    case @schedule_finder.daily_departures(route_id, direction_id, stop_id, date) do
      {:ok, departures} -> {:ok, %{departures: departures}}
      error -> error
    end
  end

  defp get_subway_groups(departures, direction_id, stop_id) do
    @schedule_finder.subway_groups(departures, direction_id, stop_id)
  end

  defp assign_duplex_stop?(
         %{assigns: %{route: route, stop: stop, direction_id: direction_id}} = socket
       ) do
    route_stops = Stops.Repo.by_route(route.id, 1 - direction_id)

    # Check if this stop is also served in the other direction, if so it's a duplex stop
    duplex_stop = stop in route_stops
    # Check if this stop is at the end of the line (terminal), if so treat it as a one-way stop
    terminal_stop = stop == List.first(route_stops) || stop == List.last(route_stops)

    socket |> assign(:duplex_stop, duplex_stop && !terminal_stop)
  end

  # Schedule Finder components =================================================

  attr :alerts, :list, required: true

  defp alert_banner(%{alerts: []} = assigns) do
    ~H""
  end

  defp alert_banner(assigns) do
    ~H"""
    <.alert_status_group alerts={@alerts} />
    """
  end

  attr :route, Route, required: true
  attr :direction_id, :string, required: true
  attr :duplex_stop, :boolean, default: false

  def route_banner(assigns) do
    mode = assigns.route |> Route.type_atom() |> atom_to_class()
    line_name = assigns.route |> Route.icon_atom() |> atom_to_class()

    assigns =
      assign(assigns, %{
        line_name: line_name,
        mode: mode
      })

    ~H"""
    <div data-test={"route_banner:#{@route.id}"} class={route_to_background_class(@route)}>
      <div class="font-heading p-md">
        <div class="max-w-xl mx-auto flex flex-col gap-sm">
          <.link
            class="block text-current hover:text-current focus:text-current hover:no-underline active:no-underline focus:no-underline"
            patch={~p"/schedules/#{@route.id}?schedule_direction[direction_id]=#{@direction_id}"}
          >
            <div class="flex items-center gap-xs font-bold">
              <SystemIcons.mode_icon
                aria-hidden
                line={@line_name}
                mode={@mode}
                class={"shrink-0 -ml-xs #{route_to_background_class(@route)}"}
              />
              <span class="grow notranslate">{@route.name}</span>
              <.icon
                name="arrow-up-right-from-square"
                aria-hidden
                class="size-4 fill-current justify-self-end"
              />
            </div>
            <div :if={!@duplex_stop} class="flex items-center gap-xs">
              <.icon name="arrow-right" aria-hidden class="size-4 mr-xs fill-current" />
              <span>
                {@route.direction_names[@direction_id]}
                <%= if @route.id != "Green" do %>
                  {~t"towards"}
                  <strong class="notranslate">{@route.direction_destinations[@direction_id]}</strong>
                <% end %>
              </span>
            </div>
          </.link>
          <form
            :if={@duplex_stop}
            style="background-color:rgb(0,0,0,0.4)"
            class="text-left rounded-lg relative  p-0.5 flex items-center gap-xs flex-row"
          >
            <label
              :for={{index, direction_name} <- @route.direction_names}
              for={"direction_radio_#{index}"}
              class={"has-[:focus-visible]:ring-2 has-[:focus-visible]:ring-brand-primary-light cursor-pointer w-1/2 p-2 rounded-md #{if index == @direction_id, do: route_to_background_class(@route)} mb-0  "}
            >
              <input
                phx-change="toggle_direction"
                name="direction_id"
                id={"direction_radio_#{index}"}
                value={direction_name}
                type="radio"
                class="w-0 absolute"
                aria-current={index == @direction_id}
                checked={index == @direction_id}
              />

              {direction_name}
              <%= if @route.id != "Green" do %>
                {~t"towards"}
                <div class="font-bold">{@route.direction_destinations[index]}</div>
              <% end %>
            </label>
          </form>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :today, Date, required: true
  attr :displayed_date, Date, required: true
  attr :valid_dates, :list, required: true
  attr :holiday_services, :list, required: true

  defp service_picker(assigns) do
    # assigns.today should always be the current service date, which at 1am should resolve to the prior day.
    assigns =
      assigns
      |> assign(:max_count, 3)
      |> assign(:form, to_form(%{"date" => assigns.displayed_date}))
      |> assign(:on_select, &select_service_date/1)

    ~H"""
    <.form
      for={@form}
      data-test="service-picker-form"
      phx-change="select_service"
      phx-submit="select_service"
      class="mb-lg p-md bg-gray-bordered-background rounded"
      id={@id <> "-form"}
    >
      <div class="flex gap-sm justify-between items-baseline">
        <.label id={@id <> "-label"} class="font-bold pt-0">
          {~t(Schedule for)}
        </.label>
        <div :if={@displayed_date !== @today} class="text-sm shrink-0">
          <.service_picker_link
            date={@today}
            on_select={@on_select}
            label={~t(Go to today)}
          />
        </div>
      </div>
      <Koyomi.Components.date_picker
        id={@id <> "-datepicker"}
        field={@form[:date]}
        label_id={@id <> "-label"}
        locale={Gettext.get_locale(Dotcom.Gettext)}
        min={@today}
        days
        required
      />
      <div :if={!Enum.empty?(@holiday_services)} class="text-sm mt-sm mb-0">
        <div id="upcoming-holidays" class="font-bold">{~t(Upcoming Holidays)}</div>
        <%= if Enum.count(@holiday_services) <= @max_count do %>
          <.holiday_list on_select={@on_select} holiday_services={@holiday_services} />
        <% else %>
          <% {shown, hidden} = Enum.split(@holiday_services, @max_count - 1) %>
          <.holiday_list on_select={@on_select} holiday_services={shown} />
          <details class="group">
            <summary class="cursor-pointer flex items-center gap-xs">
              <.icon
                name="angle-right"
                class="h-3 w-3 transition-transform group-open:rotate-90"
              />
              <span class="group-open:hidden">
                {gettext("Show %{n} more dates", n: Enum.count(hidden))}
              </span>
              <span class="hidden group-open:inline-block">{~t(Show fewer dates)}</span>
            </summary>
            <.holiday_list on_select={@on_select} holiday_services={hidden} />
          </details>
        <% end %>
      </div>
    </.form>
    """
  end

  defp holiday_list(assigns) do
    ~H"""
    <ul aria-labelledby="upcoming-holidays" class="list-unstyled p-0 m-0">
      <li :for={{holiday_date, holiday_name, has_service?} <- @holiday_services}>
        <span>{holiday_name}</span>
        <%= if has_service? do %>
          <.service_picker_link
            date={holiday_date}
            on_select={@on_select}
          />
        <% else %>
          {format!(holiday_date, :weekday_month_day_short)} ({~t(No service)})
        <% end %>
      </li>
    </ul>
    """
  end

  defp service_picker_link(assigns) do
    assigns =
      assign_new(assigns, :label, fn %{date: date} ->
        format!(date, :weekday_month_day_short)
      end)

    ~H"""
    <button
      type="button"
      class="underline font-medium text-brand-primary bg-transparent p-0 hover:text-brand-primary-darkest"
      phx-click={@on_select.(@date)}
    >
      {@label}
    </button>
    """
  end

  # the datepicker follows the re-rendered form value
  defp select_service_date(date) do
    JS.push("select_service", value: %{date: date})
  end

  # Day content for the datepicker: dates without service are muted, and
  # upcoming holidays are marked.
  defp service_days(range, %{served_dates: served_dates, holiday_services: holiday_services}) do
    served_dates = MapSet.new(served_dates)
    holidays = Map.new(holiday_services, fn {date, name, _} -> {date, name} end)

    range
    |> Enum.map(fn date ->
      tone = if MapSet.member?(served_dates, date), do: [], else: [tone: :muted]
      mark = if name = holidays[date], do: [marks: 1, title: name], else: []
      {date, tone ++ mark}
    end)
    |> Enum.reject(fn {_, day} -> day == [] end)
  end

  attr :stop, Stop

  def stop_banner(assigns) do
    ~H"""
    <div :if={@stop} data-test={"stop_banner:#{@stop.id}"} class="bg-gray-lightest">
      <.link
        class="block text-black hover:text-black focus:text-black hover:no-underline active:no-underline focus:no-underline"
        patch={~p"/stops/#{@stop}"}
      >
        <div class="font-heading p-md">
          <div class="max-w-xl mx-auto flex items-center gap-xs">
            <.icon
              type="icon-svg"
              aria-hidden
              data-test={["stop_banner_icon:", if(@stop.station?, do: "station", else: "stop")]}
              name={if(@stop.station?, do: "mbta-logo", else: "icon-stop-default")}
              class="size-5 fill-current"
            />
            <span class="notranslate grow font-bold">{@stop.name}</span>
            <.icon aria-hidden name="arrow-up-right-from-square" class="size-4 fill-current" />
          </div>
        </div>
      </.link>
    </div>
    """
  end

  attr :times, :list, required: true
  attr :vehicle_name, :string, required: true

  defp first_last(%{times: [first, _second | _] = times} = assigns) do
    assigns =
      assigns
      |> assign(:first, first)
      |> assign(:last, List.last(times))

    ~H"""
    <div class="bg-cobalt-90 p-3 flex justify-between">
      <div :if={@first}>
        {gettext("First %{vehicle}", vehicle: String.downcase(@vehicle_name))}:
        <strong>
          <Departures.formatted_time time={@first} />
        </strong>
      </div>
      <div :if={@last}>
        {gettext("Last %{vehicle}", vehicle: String.downcase(@vehicle_name))}:
        <strong class="no-wrap">
          <Departures.formatted_time time={@last} />
          <sup :if={next_day?(@first, @last)} aria-hidden="true">+1</sup>
          <span :if={next_day?(@first, @last)} class="sr-only">{~t(the next morning)}</span>
        </strong>
      </div>
    </div>
    """
  end

  defp first_last(assigns), do: ~H""

  defp next_day?(%DateTime{} = first, %DateTime{} = second) do
    Date.after?(second, first)
  end

  defp next_day?(_, _), do: false

  attr :departures, :list, required: true
  attr :loaded_trips, :map, required: true

  defp departures_table(assigns) do
    ~H"""
    <div
      class="divide-y-xs divide-gray-lightest border-xs border-gray-lightest"
      data-test="departures_table"
    >
      <Departures.departure_accordion
        :for={departure <- @departures}
        phx-click="open_trip"
        phx-value-schedule_id={departure.schedule_id}
        phx-value-stop_sequence={departure.stop_sequence}
        phx-value-trip={departure.trip_id}
      >
        <:heading>
          <Departures.departure_heading route={departure.route}>
            <:headsign>
              <div class="flex gap-x-sm gap-y-xs flex-wrap">
                {departure.headsign}
                <.badge
                  :if={departure.time_desc == "School days only"}
                  class="bg-charcoal-80 text-nowrap text-sm"
                >
                  {~t"School days only"}
                </.badge>
              </div>
            </:headsign>

            <:additional_info :if={departure.route.type == 2 && departure.trip_name}>
              {~t(Train)} {departure.trip_name}
            </:additional_info>

            <:time><Departures.formatted_time time={departure.time} /></:time>
          </Departures.departure_heading>
        </:heading>
        <:content>
          <.async_result
            :let={arrivals}
            assign={Map.get(@loaded_trips, departure.schedule_id, AsyncResult.loading())}
          >
            <:loading>
              <div class="p-lg text-gray">{~t"Loading arrivals..."}</div>
            </:loading>
            <:failed :let={_fail}>
              <.error_container>
                {~t"There was a problem loading arrivals"}
              </.error_container>
            </:failed>
            <.lined_list :if={arrivals}>
              <Departures.trip_stops highlight_first? route={departure.route} stops={arrivals} />
            </.lined_list>
          </.async_result>
        </:content>
      </Departures.departure_accordion>
    </div>
    """
  end

  attr :destination, :string, required: true
  attr :route, Route, required: true

  defp subway_destination(assigns) do
    ~H"""
    <h4 class="flex gap-sm mb-3 text-md items-center">
      <RouteComponents.route_icon route={@route} />
      {gettext("to %{destination}", destination: @destination)}
    </h4>
    """
  end

  defp no_service_message(%{name: "Foxboro Event Service"}, stop, date) do
    gettext("There is no scheduled Foxboro Event Service at %{stop} on %{date}.",
      stop: stop.name,
      date: format!(date, :date_full)
    )
  end

  defp no_service_message(route, stop, date) do
    route_name =
      if(route.type == 3 && not Route.silver_line?(route),
        do: gettext("Route %{route}", route: route.name),
        else: route.name
      )

    gettext("There is no scheduled %{route_name} service at %{stop} on %{date}.",
      route_name: route_name,
      stop: stop.name,
      date: format!(date, :date_full)
    )
  end

  defp future_trips_from_yesterdays_service?(%{
         direction_id: direction_id,
         now: now,
         route_id: route_id,
         stop_id: stop_id,
         yesterday: yesterday
       }) do
    [route_id]
    |> Schedules.Repo.by_route_ids(
      direction_id: direction_id,
      stop_ids: stop_id,
      date: yesterday
    )
    |> Enum.map(&(&1.departure_time || &1.arrival_time))
    |> case do
      [] ->
        false

      time_list ->
        time_list
        |> Enum.max_by(& &1, DateTime)
        |> DateTime.after?(now)
    end
  end
end
