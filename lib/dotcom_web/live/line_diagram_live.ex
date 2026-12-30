defmodule DotcomWeb.LineDiagramLive do
  @moduledoc """
  The primary view for looking up stops, maps, and schedules for a particular line

  Predicted schedules use a shared route/direction subscription, independent of
  the selected variant. The `predicted_schedules` assign is an `AsyncResult`
  containing the full route/direction list, before any display-specific filtering.
  """

  use DotcomWeb, :live_view
  require Logger
  alias DotcomWeb.RouteComponents
  alias GTFSRouteBranching.Segment.{BranchStop, StickConnection}
  alias Phoenix.LiveView.AsyncResult
  alias Schedules.Trip
  alias Vehicles.Vehicle

  @date_time_module Application.compile_env!(:dotcom, :date_time_module)
  @map_config Application.compile_env(:mbta_metro, :map)
  @predicted_schedules_module Application.compile_env!(:dotcom, :predicted_schedules_module)
  @route_patterns_repo Application.compile_env!(:dotcom, :repo_modules)[:route_patterns]
  @routes_repo Application.compile_env!(:dotcom, :repo_modules)[:routes]
  @schedules_repo Application.compile_env!(:dotcom, :repo_modules)[:schedules]
  @stops_repo Application.compile_env!(:dotcom, :repo_modules)[:stops]
  @vehicles_repo Application.compile_env!(:dotcom, :repo_modules)[:vehicles]

  @fog_poly_data %{
    type: "FeatureCollection",
    features: [
      %{
        type: "Feature",
        geometry: %{
          type: "Polygon",
          coordinates: [
            # Fog
            [[-180, 0], [-180, 90], [0, 90], [0, 0], [-180, 0]],
            # Hole in the fog
            [
              # NE Corner in the sea off Portsmouth
              [-69.6, 43],
              # Mid NH Corner to drop south and then follow state boundary
              [-71.75, 43],
              # Mid NH Corner to align with state boundary
              [-71.75, 42.75],
              # NW Corner of MA area
              [-73.0, 42.75],
              # SW Corner of MA area
              [-73.0, 42.00],
              # MA CT RI Triple point
              [-71.8, 42.00],
              # SW Corner of RI
              [-71.8, 41.25],
              # SE Corner in the sea off Nantucket
              [-69.6, 41.25],
              # NE Corner in the sea off Portsmouth
              [-69.6, 43]
            ]
            |> Enum.reverse()
          ]
        }
      }
    ]
  }

  @guides [
    %{
      title: ~t(Subway Beginner's Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2018-12/Subway-Wordless-for-homepage-revised-2018-12-11.png",
      link: "/guides/subway-guide",
      modes: [0, 1]
    },
    %{
      title: ~t(Bus Beginner's Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2018-12/Guides-Bus-Singleword-revised-2018-12-11.png",
      link: "/guides/bus-guide",
      modes: [3]
    },
    %{
      title: ~t(Commuter Rail Beginner's Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2018-11/Guides-Commuter-HomepageWordless.png",
      link: "/guides/commuter-rail-guide",
      modes: [2]
    },
    %{
      title: ~t(Ferry Beginner's Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2019-09/ferry-v2-wordless-for-homepage.png",
      link: "/guides/ferry-guide",
      modes: [4]
    },
    %{
      title: ~t(Subway Access Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/Accessibility/govt-center-press-access-button.jpg",
      link: "/accessibility/subway-guide",
      modes: [0, 1]
    },
    %{
      title: ~t(Bus Access Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/projects/betterbus/bus-pulling-up-route-43.jpg",
      link: "/accessibility/bus-guide",
      modes: [3]
    },
    %{
      title: ~t(Commuter Rail Access Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2018-07/cr-level-boarding-platform.jpg",
      link: "/accessibility/commuter-rail-guide",
      modes: [2]
    },
    %{
      title: ~t(Ferry Access Guide),
      image:
        "/sites/default/files/styles/max_2600x2600/public/media/2018-07/mbta-ferry-boarding-with-wmd.jpg",
      link: "/accessibility/ferry-guide",
      modes: [4]
    }
  ]

  alias DotcomWeb.Hooks.SyncUrlParam
  alias DotcomWeb.PartialView.{HeaderTab, HeaderTabs}
  import DotcomWeb.Components.A11yParking, only: [a11y_and_parking: 1]
  import DotcomWeb.Components.FareCard, only: [fare_card: 1]

  import Dotcom.Alerts, only: [alerts_on_route: 1]
  import DotcomWeb.Components.VariantPicker, only: [variant_picker: 1, variant_picker?: 1]

  import DotcomWeb.Components.ScheduleHeaderComponents, only: [route_header: 1]

  import DotcomWeb.ModeView, only: [mode_fare_card: 1]

  import Routes.Route, only: [is_silver_line?: 1]

  import DotcomWeb.ScheduleView,
    only: [
      header_class: 1,
      route_feature_badge: 1,
      route_tab_class: 1,
      route_pdf_link: 3
    ]

  import DotcomWeb.Views.Helpers.AlertHelpers, only: [alert_badge: 1]
  import DotcomWeb.Schedule.Defaults, only: [default_direction_id: 1]

  import DotcomWeb.LineDiagramHelpers,
    only: [
      route_to_diagram_class: 1,
      get_segments: 6,
      stop_card_segment: 1,
      segment_indent: 2,
      interpolated_segment: 3,
      squiggle: 1
    ]

  on_mount DotcomWeb.Hooks.AssignRoute
  on_mount {DotcomWeb.Hooks.Alerts, :line_page}
  on_mount {DotcomWeb.Hooks.Breadcrumbs, :schedule_page}

  # Load direction-specific patterns before validating the variant URL parameter.
  on_mount {__MODULE__, :sync_direction}

  on_mount {SyncUrlParam,
            %{
              param: "variant",
              assign: :selected_variant,
              event: "set_variant",
              event_key: "option",
              validate: &__MODULE__.valid_variant?/2
            }}

  def on_mount(:sync_direction, _params, _session, socket) do
    {:cont, attach_hook(socket, :sync_direction, :handle_params, &sync_direction/3)}
  end

  defp sync_direction(params, _uri, socket) do
    previous_direction = socket.assigns.direction_id
    direction_id = direction_from_params(params, previous_direction)

    if direction_id == previous_direction do
      {:cont, socket}
    else
      {:cont,
       socket
       |> assign(:direction_id, direction_id)
       |> apply_direction_change()}
    end
  end

  @impl true
  def mount(params, _session, socket) do
    route = socket.assigns.route
    route_id = route.id

    direction_id =
      params
      |> Map.get("schedule_direction", %{
        "direction_id" =>
          default_direction_id(%{
            assigns: %{route: route, date_time: @date_time_module.now()}
          })
          |> Integer.to_string()
      })
      |> Map.get("direction_id")
      |> String.to_integer()

    direction_id =
      if route_id in ["Green", "Green-B", "Green-C", "Green-D", "Green-E"] do
        direction_from_params(params, direction_id)
      else
        direction_id
      end

    socket =
      socket
      |> assign(:direction_id, direction_id)
      |> assign_route_patterns()

    case green_branch_path(route_id, direction_id, params, socket.assigns.route_patterns) do
      nil -> mount_line(socket, route, direction_id)
      path -> {:ok, redirect(socket, to: path)}
    end
  end

  defp green_branch_path(route_id, direction_id, params, route_patterns)
       when route_id in ["Green-B", "Green-C", "Green-D", "Green-E"] do
    case Enum.find(route_patterns, &(&1.route_id == route_id)) do
      nil ->
        Logger.warning("No canonical route pattern found for #{route_id}")
        nil

      pattern ->
        query =
          params
          |> Map.delete("route_id")
          |> Map.put("direction_id", Integer.to_string(direction_id))
          |> Map.put("variant", pattern.id)
          |> Plug.Conn.Query.encode()

        ~p"/schedules/Green/line_new" <> "?" <> query
    end
  end

  defp green_branch_path(_route_id, _direction_id, _params, _route_patterns), do: nil

  defp mount_line(socket, route, direction_id) do
    route_id = route.id

    tab_params = %{"schedule_direction[direction_id]": direction_id}

    guides_for_this_route =
      @guides |> Enum.filter(fn guide -> route.type in guide.modes end)

    _ =
      if connected?(socket) do
        _ = Vehicles.Notifications.subscribe({:route, route_id, direction_id})
        _ = Alerts.Cache.Store.subscribe()
      end

    {:ok,
     socket
     |> assign(:priority_alerts, priority_alerts(socket.assigns.alerts))
     |> assign(:map_config, @map_config)
     |> assign(:route_id, route_id)
     |> assign(:route, route)
     |> assign(:predicted_schedules_subscription, nil)
     |> assign(:predicted_schedules, AsyncResult.loading())
     |> assign(:stop_type_label, Routes.Route.stop_type_label(route))
     |> assign(:stop_type_label_plural, Routes.Route.stop_type_label_plural(route))
     |> fetch_vehicle_icons()
     |> assign(:line_diagram_segments, [])
     |> assign(:stop_id_to_segment, %{})
     |> assign_route_stops()
     |> assign_route_data()
     |> assign(:tab, "new_line")
     |> assign(:tab_params, tab_params)
     |> assign_new(:date, &@date_time_module.now/0)
     |> assign_fare_card()
     |> assign_pdfs()
     |> assign(:guides, guides_for_this_route)
     |> assign(:search_phrase, "")
     |> assign_other_stops()
     |> assign(:fog_poly_data, @fog_poly_data)}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    {:noreply,
     socket
     |> then(fn socket ->
       if changed?(socket, :direction_id) or changed?(socket, :selected_variant) do
         socket
         |> apply_variant_change()
         |> fetch_vehicle_icons()
       else
         socket
       end
     end)
     |> assign_other_direction_path()
     |> assign_route_data()
     |> push_fit_bounds()
     |> assign_other_stops()
     |> sync_predicted_schedules_subscription()}
  end

  defp sync_predicted_schedules_subscription(socket) do
    if connected?(socket) do
      params = Map.take(socket.assigns, [:route_id, :direction_id])

      case socket.assigns.predicted_schedules_subscription do
        ^params ->
          socket

        previous ->
          :ok = unsubscribe_predicted_schedules(previous)

          socket
          |> assign(:predicted_schedules_subscription, nil)
          |> assign(:predicted_schedules, AsyncResult.loading())
          |> subscribe_predicted_schedules(params)
      end
    else
      socket
    end
  end

  defp unsubscribe_predicted_schedules(nil), do: :ok

  defp unsubscribe_predicted_schedules(params),
    do: @predicted_schedules_module.unsubscribe(params)

  defp subscribe_predicted_schedules(socket, params) do
    case @predicted_schedules_module.subscribe(params) do
      :ok ->
        assign(socket, :predicted_schedules_subscription, params)

      {:error, reason} ->
        Logger.error(%{
          event: :predicted_schedules_subscription_failed,
          params: params,
          reason: inspect(reason)
        })

        update(socket, :predicted_schedules, &AsyncResult.failed(&1, reason))
    end
  end

  defp direction_from_params(params, current_direction) do
    case Map.get(params, "direction_id") do
      "0" -> 0
      "1" -> 1
      _ -> current_direction
    end
  end

  @impl true
  def handle_info({:vehicles_changed, _}, socket) do
    {:noreply, socket |> fetch_vehicle_icons() |> assign(:move_map, false)}
  end

  def handle_info(%{event: "alerts_updated"}, socket) do
    {:noreply, assign_alerts(socket)}
  end

  def handle_info(
        {:predicted_schedules, params, :loading},
        %{assigns: %{predicted_schedules_subscription: params}} = socket
      ) do
    {:noreply,
     socket
     |> assign(:predicted_schedules, AsyncResult.loading())
     |> fetch_vehicle_icons()
     |> assign(:move_map, false)}
  end

  def handle_info(
        {:predicted_schedules, params, {:ok, predicted_schedules}},
        %{assigns: %{predicted_schedules_subscription: params}} = socket
      ) do
    {:noreply,
     socket
     |> update(:predicted_schedules, &AsyncResult.ok(&1, predicted_schedules))
     |> fetch_vehicle_icons()
     |> assign(:move_map, false)}
  end

  def handle_info({:predicted_schedules, _params, _result}, socket), do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket),
    do: {:noreply, socket}

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def handle_async("route_pdfs", {:ok, route_pdfs}, socket) do
    {:noreply, assign(socket, :route_pdfs, route_pdfs)}
  end

  def handle_async("route_pdfs", {:exit, reason}, socket) do
    Logger.warning(
      "module=#{__MODULE__} Error fetching schedule PDFs for route #{socket.assigns.route_id}: #{inspect(reason)}"
    )

    {:noreply, assign(socket, :route_pdfs, [])}
  end

  def handle_async("fare_card", {:ok, fare_card}, socket) when fare_card != [] do
    {:noreply, assign(socket, :fare_card, fare_card)}
  end

  def handle_async("fare_card", _, socket) do
    Logger.warning(
      "module=#{__MODULE__} Error fetching fare card for route #{socket.assigns.route_id}, using default []"
    )

    {:noreply, assign(socket, :fare_card, [])}
  end

  def valid_variant?(variant, %{assigns: %{route_patterns: route_patterns}}) do
    Enum.any?(route_patterns, &(&1.id == variant))
  end

  defp priority_alerts(alerts) do
    alerts
    |> Enum.filter(&Dotcom.Alerts.priority_alert?/1)
  end

  # if route===Green but selected variant, then we need fewer vehicles
  defp fetch_vehicle_icons(
         %{
           assigns: %{
             route: %Routes.Route{id: "Green"} = route,
             selected_variant: variant,
             selected_route_patterns: [%{route_id: branch_id}]
           }
         } = socket
       )
       when variant != nil do
    %{direction_id: direction_id, predicted_schedules: predicted_schedules} = socket.assigns

    @vehicles_repo.route(branch_id, direction_id: direction_id)
    |> Map.new(&{&1.id, to_vehicle_marker(&1, route, predicted_schedules)})
    |> then(&assign(socket, :vehicle_icons, &1))
  end

  defp fetch_vehicle_icons(socket) do
    %{route: route, direction_id: direction_id, predicted_schedules: predicted_schedules} =
      socket.assigns

    @vehicles_repo.route(route.id, direction_id: direction_id)
    |> Map.new(&{&1.id, to_vehicle_marker(&1, route, predicted_schedules)})
    |> then(&assign(socket, :vehicle_icons, &1))
  end

  defp apply_direction_change(socket) do
    %{route_id: route_id, direction_id: direction_id} = socket.assigns

    if connected?(socket) do
      :ok = Vehicles.Notifications.subscribe({:route, route_id, direction_id})
    end

    socket =
      socket
      |> assign_route_patterns()
      |> fetch_vehicle_icons()
      |> assign_route_stops()

    if connected?(socket) do
      :ok = Vehicles.Notifications.unsubscribe({:route, route_id, 1 - direction_id})
    end

    socket
  end

  defp apply_variant_change(socket) do
    socket
    |> update(:selected_route_patterns, fn _, assigns ->
      %{route_patterns: all_route_patterns, selected_variant: id} = assigns

      case Enum.find(all_route_patterns, &(&1.id == id)) do
        nil ->
          all_route_patterns

        selected ->
          [selected]
      end
    end)
  end

  defp to_vehicle_marker(vehicle, route, predicted_schedules) do
    ps =
      if predicted_schedules.ok? do
        predicted_schedules.result
        |> Enum.filter(&(PredictedSchedule.trip_id(&1) == vehicle.trip_id))
      else
        []
      end

    %{stops: _, vehicle_info: vehicle_info} =
      Dotcom.ScheduleFinder.TripDetails.trip_details(%{
        predicted_schedules: ps,
        trip_vehicle: vehicle
      })

    popup =
      vehicle_popup(%{
        route: route,
        headsign: vehicle |> vehicle_headsign(),
        trip_name: vehicle |> vehicle_trip_name(),
        vehicle_info: vehicle_info,
        vehicle: vehicle
      })

    {icon, icon_class} = icon_combo(route)

    %{
      id: vehicle.id,
      coordinates: [vehicle.longitude, vehicle.latitude],
      bearing: vehicle.bearing,
      offset: if(is_nil(vehicle.bearing), do: [0, 0], else: vehicle_puck_offset(vehicle.bearing)),
      rotation:
        if(is_nil(vehicle.bearing), do: nil, else: Integer.mod(vehicle.bearing + 45, 360)),
      icon: icon,
      icon_class: icon_class,
      popup: popup
    }
  end

  defp vehicle_headsign(vehicle) do
    vehicle
    |> vehicle_trip()
    |> trip_headsign()
  end

  defp vehicle_trip_name(vehicle) do
    vehicle
    |> vehicle_trip()
    |> trip_name()
  end

  defp vehicle_trip(%Vehicle{trip_id: trip_id}) when trip_id != nil,
    do: @schedules_repo.trip(trip_id)

  defp vehicle_trip(_), do: nil

  defp trip_headsign(%Trip{headsign: headsign}), do: headsign
  defp trip_headsign(_), do: nil

  defp trip_name(%Trip{name: name}), do: name
  defp trip_name(_), do: nil

  # I disagree that the following function is too complex, it simply mirrors the state of our complex system
  # credo:disable-for-next-line
  defp icon_combo(route) do
    cond do
      is_silver_line?(route) -> {"icon-subway", "bearing_silver"}
      route.type == 0 -> {"icon-subway", "bearing_green"}
      route.type == 2 -> {"icon-commuter-rail", "bearing_cr"}
      route.type == 3 -> {"icon-bus", "bearing_bus"}
      route.type == 4 -> {"icon-ferry", "bearing_ferry"}
      route.id == "Red" -> {"icon-subway", "bearing_red"}
      route.id == "Orange" -> {"icon-subway", "bearing_orange"}
      route.id == "Blue" -> {"icon-subway", "bearing_blue"}
      true -> {"icon-subway", "bearing_silver"}
    end
  end

  defp vehicle_puck_offset(bearing) do
    radians = bearing * :math.pi() / 180
    # Half the size-7 puck's diagonal, in rem, from its center to its tip.
    distance = 0.875 * :math.sqrt(2)
    [-:math.sin(radians) * distance, :math.cos(radians) * distance]
  end

  defp other_color(icon_class) do
    if icon_class != "bearing_bus" do
      " vehicle_white"
    else
      " vehicle_black"
    end
  end

  def vehicle_popup(assigns) do
    ~H"""
    <div class="bg-white text-black">
      <div class="p-2 pr-8 border-b-xs border-b-gray-lighter">
        <div class="flex gap-1 items-center">
          <RouteComponents.route_icon size="small" route={@route} class="shrink-0" />
          <span class="text-sm">{@headsign}</span>
        </div>
        <div :if={@route.type == 4} class="italic text-xs">{@vehicle_info.vehicle_name}</div>
        <div :if={@route.type == 2}>
          {gettext("Train %{train_no}", %{
            train_no: @trip_name
          })}
        </div>
      </div>

      <div class="p-2">
        <div class="text-xs text-charcoal-30">
          <%= if @route.type == 2 && @vehicle_info.prediction_status do %>
            {@vehicle_info.prediction_status}
          <% else %>
            <DotcomWeb.Live.UpcomingDeparturesLive.vehicle_status
              route={@route}
              vehicle_info={@vehicle_info}
            />
          <% end %>
        </div>
        <div class="text-sm leading-none">
          <DotcomWeb.Components.Departures.stop_label
            stop_name={@vehicle_info.stop_name}
            platform_name={@vehicle_info.platform_name}
          />
        </div>
        <DotcomWeb.Live.UpcomingDeparturesLive.vehicle_crowding
          crowding={@vehicle_info.crowding}
          classes="text-xs"
          show_label?
        />
      </div>
    </div>
    """
  end

  def make_link(assigns, page, add_params? \\ false) do
    path = "/schedules/#{assigns.route.id}/#{page}"
    params = URI.encode_query(assigns.tab_params)

    if add_params? do
      "#{path}?#{params}"
    else
      path
    end
  end

  def header_tabs(%{alerts: alerts, route: route} = assigns) do
    route = route
    info_link = make_link(assigns, "line")
    line_path = make_link(assigns, "line_new")
    timetable_link = make_link(assigns, "timetable", true)
    alerts_link = make_link(assigns, "alerts")
    alert_count = Enum.count(alerts)

    tabs = [
      %HeaderTab{
        id: "alerts",
        name: ~t"Alerts",
        href: alerts_link,
        badge: alert_count |> alert_badge()
      }
    ]

    tabs =
      if assigns |> Map.get(:line_diagram, false) do
        [
          %HeaderTab{
            id: "new_line",
            name: ~t"Schedules & Maps (new)",
            href: line_path
          }
          | tabs
        ]
      else
        tabs
      end

    tabs =
      case route.type do
        n when n in [2, 4] ->
          [
            %HeaderTab{id: "timetable", name: ~t"Timetable", href: timetable_link},
            %HeaderTab{id: "line", name: ~t"Schedule & Maps", href: info_link} | tabs
          ]

        _ ->
          [
            %HeaderTab{id: "line", name: ~t"Schedules & Maps", href: info_link} | tabs
          ]
      end

    HeaderTabs.render_tabs(tabs, selected: assigns.tab, tab_class: route_tab_class(route))
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:bus_route?, assigns.route.type == 3)
      |> assign(
        :show_variant_picker?,
        variant_picker?(assigns.route) and length(assigns.route_patterns) > 1
      )

    ~H"""
    <div class={"schedule__header #{ header_class(@route) }"}>
      <div class="schedule__header-container">
        <.route_header route={@route} />
        {route_feature_badge(@route)}
        <div class="schedule__header-tabs">{header_tabs(assigns)}</div>
      </div>
    </div>
    <div style="margin: 0; padding: .5rem; text-align: center; background-color: #00ffce; background-image: linear-gradient(45deg, #00ffce 25%, #FFFAE9 25%, #FFFAE9 50%, #00ffce 50%, #00ffce 75%, #fff 75%, #FFFAE9 100%); background-size: 56.57px 56.57px; font-weight: bold;">
      <span class="bg-white p-xs">&#x1F6A7; Under Construction &#x1F6A7;</span>
    </div>
    <div class="container grid grid-cols-12 gap-4 mt-lg">
      <div class="col-span-12 md:col-span-7">
        {DotcomWeb.AlertView.render(
          "group.html",
          alerts: @priority_alerts,
          date_time: @date
        )}
        <div class="m-schedule-direction mb-4">
          <div class="m-schedule-direction__direction">
            {Routes.Route.direction_name(@route, @direction_id)}
          </div>
          <div
            :if={@show_variant_picker?}
            class="-ml-[0.375rem]"
          >
            <.variant_picker
              route={@route}
              route_patterns={@route_patterns}
              selected_variant={@selected_variant}
            />
          </div>
          <div
            :if={!@show_variant_picker?}
            class="m-schedule-direction__route-pattern"
          >
            {Routes.Route.direction_destination(@route, @direction_id)}
          </div>
          <.link
            :if={Routes.Route.direction_name(@route, 1 - @direction_id)}
            id="direction-filter"
            patch={@other_direction_path}
            class="m-schedule-direction__button btn btn-primary"
            replace
          >
            <.icon
              type="icon-svg"
              aria-hidden
              name="icon-change-direction"
              class="size-4 mr-0.5 fill-current"
            />
            {~t(Change Direction)}
          </.link>
        </div>

        <div class="flex flex-col gap-2 isolate">
          <.map
            map_style={@map_config.style}
            map_route_shapes={@map_route_shapes}
            route_color={"##{@route.color}"}
            map_icons={@map_icons}
            fog_poly_data={@fog_poly_data}
            vehicle_icons={Map.values(@vehicle_icons)}
          />
        </div>
        <form id="stop_search_form">
          <div class="m-schedule-diagram__filter c-form__input-container">
            <input
              class="c-form__input"
              type="text"
              phx-change="search"
              phx-submit="search"
              name="search"
              placeholder={gettext("Search for a %{stop}", %{stop: @stop_type_label})}
              value={@search_phrase}
            />
            <button
              :if={String.length(@search_phrase) > 0}
              onclick="stop_search_form.reset()"
              class="c-form__reset-btn btn-link"
              aria-label="reset"
              type="button"
              phx-click="search"
              phx-value-search=""
            >
              <i
                aria-hidden="true"
                class="c-form__reset-icon fa fa-times-circle"
              ></i>
            </button>
          </div>
        </form>
        <div class={"m-schedule-diagram #{route_to_diagram_class(@route)} my-4"}>
          <ol>
            <div :for={{%{typical?: typical?, stops: stops} = segment, index} <- @stop_groups}>
              <.typical_stop_group
                :if={typical?}
                stop_id_to_segment={@stop_id_to_segment}
                route={@route}
                direction_id={@direction_id}
                bus_route?={@bus_route?}
                search_phrase={@search_phrase}
                stops={stops}
                stop_keys={segment.stop_keys}
                stops_by_id={@stops_by_id}
                stop_type_label={@stop_type_label}
                stop_type_label_plural={@stop_type_label_plural}
              />
              <.atypical_stop_group
                :if={!typical?}
                stop_id_to_segment={@stop_id_to_segment}
                route={@route}
                direction_id={@direction_id}
                bus_route?={@bus_route?}
                search_phrase={@search_phrase}
                stops={stops}
                stop_keys={segment.stop_keys}
                stops_by_id={@stops_by_id}
                stop_type_label={@stop_type_label}
                stop_type_label_plural={@stop_type_label_plural}
                segments={@stop_groups}
                index={index}
              />
            </div>
          </ol>
          <DotcomWeb.Components.unstyled_accordion
            :if={@other_stops |> Enum.count() > 0}
            open={true}
            class="group/other-stops"
            summary_class="flex justify-between w-full bg-charcoal-90 border-x-[1px] border-b-[1px] group-open/other-stops:border-b-0 border-charcoal-80 cursor-pointer p-3 font-medium"
          >
            <:heading>
              {gettext("%{count} %{stop} served by other trips on this route", %{
                count: @other_stops |> Enum.count(),
                stop:
                  if @other_stops |> Enum.count() > 1 do
                    @stop_type_label_plural
                  else
                    @stop_type_label
                  end
              })}
            </:heading>
            <:content>
              <ol>
                <li
                  :for={stop <- @other_stops}
                  class="m-schedule-diagram__stop border-xs border-gray-lightest"
                >
                  <.stop_card
                    stop={stop}
                    bus_route?={@bus_route?}
                    route={@route}
                    direction_id={@direction_id}
                  />
                </li>
              </ol>
            </:content>
          </DotcomWeb.Components.unstyled_accordion>
        </div>

        <h1>Segments</h1>
        <div>
          <.line_diagram_funs segments={@line_diagram_segments} stops_by_id={@stops_by_id} />
        </div>
      </div>
      <div class="col-span-12 md:col-span-5 lg:col-span-4 lg:col-start-9 gap-xl flex flex-col">
        <.route_pdf_sidebar_content route_pdfs={@route_pdfs} date={@date} route={@route} />
        <div class="w-full [&_.c-fare-card]:m-0 [&_.c-paragraph]:m-0">
          <.fare_card fare_card={@fare_card} route={@route} />
        </div>
        <.guides guides={@guides} />
      </div>
    </div>
    """
  end

  defp line_diagram_funs(assigns) do
    ~H"""
    <div class="border-b-xs border-gray-lighter">
      <.line_diagram_fun_segment
        :for={segment <- @segments |> consolidate_atypical_segments()}
        segment={segment}
        stops_by_id={@stops_by_id}
      />
    </div>
    """
  end

  defp consolidate_atypical_segments([segment1, segment2 | rest])
       when segment1.typical? == segment2.typical?,
       do:
         [segment1 |> Map.put(:stops, segment1.stops ++ segment2.stops) | rest]
         |> consolidate_atypical_segments()

  defp consolidate_atypical_segments([segment1 | rest]),
    do: [segment1 | consolidate_atypical_segments(rest)]

  defp consolidate_atypical_segments(segments), do: segments

  defp line_diagram_fun_segment(%{segment: %{typical?: false}} = assigns) do
    ~H"""
    <details class="group">
      <summary><.line_diagram_fun_segment_header segment={@segment} /></summary>
      <.line_diagram_fun_stop
        :for={branch_stop <- @segment.stops}
        atypical
        branch_stop={branch_stop}
        stop={@stops_by_id |> Map.get(branch_stop.stop_id)}
      />
    </details>
    """
  end

  defp line_diagram_fun_segment(assigns) do
    ~H"""
    <div>
      <.line_diagram_fun_stop
        :for={branch_stop <- @segment.stops}
        branch_stop={branch_stop}
        stop={@stops_by_id |> Map.get(branch_stop.stop_id)}
      />
    </div>
    """
  end

  defp line_diagram_fun_segment_header(assigns) do
    ~H"""
    <% shape_expanded = segment_to_header_shape_expanded(@segment) %>
    <% shape_collapsed = segment_to_header_shape_collapsed(@segment) %>
    <div class="border-xs border-b-0 border-gray-lighter p-2 flex gap-4 items-center">
      <div class="block group-open:hidden">
        <.line_diagram_segment_row_shape shape={shape_collapsed} />
      </div>
      <div class="hidden group-open:block">
        <.line_diagram_segment_row_shape shape={shape_expanded} />
      </div>

      <div class="text-gray-lighter">
        <div>
          <span class="text-sm">{(@segment.typical? && "Typical Segment") || "Atypical Segment"}</span>
          <span :if={@segment.name} class="text-xs">({@segment.name})</span>
        </div>

        <div :if={!valid_shape?(shape_expanded)}>
          <pre class="text-xs">{inspect shape_expanded, pretty: true}</pre>
        </div>
        <div :if={!valid_shape?(shape_collapsed)}>
          <pre class="text-xs">{inspect shape_collapsed, pretty: true}</pre>
        </div>
      </div>
    </div>
    """
  end

  defp line_diagram_segment_row_shape(assigns) do
    ~H"""
    <% coords = 0..2 |> Enum.flat_map(fn x -> 0..4 |> Enum.map(fn y -> {x, y} end) end) %>
    <div class="flex items-center gap-4">
      <div class="size-5">
        <.icon
          :if={valid_shape?(@shape)}
          type="solid"
          name="circle-check"
          class="opacity-50 fill-green-line"
        />
        <.icon
          :if={!valid_shape?(@shape)}
          type="solid"
          name="circle-exclamation"
          class="fill-red-line"
        />
      </div>

      <div class="grid grid-cols-5">
        <div :for={coord <- coords}>
          <pre class="text-xs m-0">{@shape |> Map.get(coord, " ")}</pre>
        </div>
      </div>
    </div>
    """
  end

  attr :atypical, :boolean, default: false
  attr :branch_stop, BranchStop, required: true
  attr :stop, Stops.Stop, required: true

  defp line_diagram_fun_stop(assigns) do
    ~H"""
    <% shape = sticks_to_shape(@branch_stop.connections) %>
    <div class={[
      "border-xs border-b-0 border-gray-lighter p-2 flex gap-4 items-center",
      @atypical && "bg-gray-lightest"
    ]}>
      <.line_diagram_row_shape shape={shape} />

      <details>
        <summary>{@stop.name}</summary>
        <pre class="text-xs">{inspect shape, pretty: true}</pre>
      </details>
    </div>
    """
  end

  defp line_diagram_row_shape(assigns) do
    ~H"""
    <% coords = 0..4 |> Enum.flat_map(fn x -> 0..4 |> Enum.map(fn y -> {x, y} end) end) %>
    <div class="size-5">
      <.icon
        :if={valid_shape?(@shape)}
        type="solid"
        name="circle-check"
        class="opacity-50 fill-green-line"
      />
      <.icon
        :if={!valid_shape?(@shape)}
        type="solid"
        name="circle-exclamation"
        class="fill-red-line"
      />
    </div>

    <div class="grid grid-cols-5">
      <div :for={coord <- coords}>
        <pre class="text-xs m-0">{@shape |> Map.get(coord, " ")}</pre>
      </div>
    </div>
    """
  end

  defp valid_shape?(shape) do
    shape
    |> Enum.reject(fn
      {{_x, _y}, _value} -> true
      _ -> false
    end)
    |> Enum.empty?()
  end

  defp segment_to_header_shape_expanded(segment) do
    segment.stops
    |> List.first()
    |> then(& &1.connections)
    |> Enum.flat_map(&stick_to_header_shape_expanded/1)
    |> Map.new()
  end

  defp stick_to_header_shape_expanded(%StickConnection{from_vpos: from_vpos})
       when from_vpos != :top,
       do: %{}

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "|"
    }

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "|"
    }

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "|"
    }

  defp segment_to_header_shape_collapsed(segment) do
    top_connections =
      segment.stops
      |> List.first()
      |> then(& &1.connections)
      |> Enum.flat_map(&stick_to_header_shape_collapsed_top/1)
      |> Map.new()

    bottom_connections =
      segment.stops
      |> List.last()
      |> then(& &1.connections)
      |> Enum.flat_map(&stick_to_header_shape_collapsed_bottom/1)
      |> Map.new()

    Map.merge(top_connections, bottom_connections)
  end

  def stick_to_header_shape_collapsed_top(%StickConnection{from_vpos: from_vpos})
      when from_vpos != :top, do: %{}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :left, to_vpos: :center}),
    do: %{{0, 0} => "|", {1, 0} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :center, to_vpos: :center}),
    do: %{{0, 2} => "|", {1, 2} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :right, to_vpos: :center}),
    do: %{{0, 4} => "|", {1, 4} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :left}),
    do: %{{0, 0} => "|", {1, 0} => "|"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :center}),
    do: %{{0, 2} => "|", {1, 2} => "|"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :right}),
    do: %{{0, 4} => "|", {1, 4} => "|"}

  def stick_to_header_shape_collapsed_top(stick), do: %{error_collapsed_top: stick}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_vpos: to_vpos})
      when to_vpos != :bottom, do: %{}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :left,
        from_vpos: :center
      }),
      do: %{{2, 0} => "|", {1, 0} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :center,
        from_vpos: :center
      }),
      do: %{{2, 2} => "|", {1, 2} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :right,
        from_vpos: :center
      }),
      do: %{{2, 4} => "|", {1, 4} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :left}),
    do: %{{2, 0} => "|", {1, 0} => "|"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :center}),
    do: %{{2, 2} => "|", {1, 2} => "|"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :right}),
    do: %{{2, 4} => "|", {1, 4} => "|"}

  def stick_to_header_shape_collapsed_bottom(stick), do: %{error_collapsed_bottom: stick}

  defp sticks_to_shape(connections),
    do: connections |> Enum.flat_map(&stick_to_shape/1) |> Map.new()

  defp stick_to_shape(%StickConnection{from_vpos: :top, to_vpos: :center} = stick),
    do: stick_to_shape_top(stick)

  defp stick_to_shape(%StickConnection{from_vpos: :center, to_vpos: :bottom} = stick),
    do: stick_to_shape_bottom(stick)

  defp stick_to_shape(%StickConnection{from_vpos: :top, to_vpos: :bottom} = stick),
    do: stick_to_shape_thru(stick)

  defp stick_to_shape(stick), do: %{:error => stick}

  defp stick_to_shape_top(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :left, to_lane: :center}),
    do: %{
      {0, 0} => "|",
      {1, 1} => "\\",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :center, to_lane: :left}),
    do: %{
      {0, 2} => "|",
      {1, 1} => "/",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :left}),
    do: %{
      {0, 4} => "/",
      {1, 2} => "/",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :center}),
    do: %{
      {0, 4} => "|",
      {1, 3} => "/",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "o"
    }

  defp stick_to_shape_top(stick), do: %{:error_top => stick}

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {2, 0} => "o",
      {3, 0} => "|",
      {4, 0} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :center}),
    do: %{
      {2, 0} => "o",
      {3, 1} => "\\",
      {4, 2} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :left}),
    do: %{
      {2, 2} => "o",
      {3, 1} => "/",
      {4, 0} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {2, 2} => "o",
      {3, 2} => "|",
      {4, 2} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :right}),
    do: %{
      {2, 2} => "o",
      {3, 3} => "\\",
      {4, 4} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {2, 4} => "o",
      {3, 4} => "|",
      {4, 4} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :right}),
    do: %{
      {2, 0} => "o",
      {3, 2} => "\\",
      {4, 4} => "\\"
    }

  defp stick_to_shape_bottom(stick), do: %{:error_bottom => stick}

  defp stick_to_shape_thru(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "|",
      {3, 0} => "|",
      {4, 0} => "|"
    }

  defp stick_to_shape_thru(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "|",
      {3, 2} => "|",
      {4, 2} => "|"
    }

  defp stick_to_shape_thru(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "|",
      {3, 4} => "|",
      {4, 4} => "|"
    }

  defp stick_to_shape_thru(stick), do: %{:error_thru => stick}

  # try to match selected branch, in the Green Line case
  defp assign_other_direction_path(socket) do
    %{route: route, direction_id: direction_id, selected_variant: variant} = socket.assigns
    opposite_direction = 1 - direction_id
    query = %{direction_id: opposite_direction}

    query =
      with "Green" <- route.id,
           variant when is_binary(variant) <- variant,
           %{route_id: branch_id} <-
             Enum.find(socket.assigns.route_patterns, &(&1.id == variant)),
           %{id: opposite_variant} <-
             Enum.find(route_patterns(route, opposite_direction), &(&1.route_id == branch_id)) do
        Map.put(query, :variant, opposite_variant)
      else
        _ -> query
      end

    assign(socket, :other_direction_path, ~p"/schedules/#{route.id}/line_new?#{query}")
  end

  defp search_class(stop, search_phrase) when search_phrase != "" do
    if stop_name_match?(stop.name, search_phrase) do
      "result"
    else
      "hidden"
    end
  end

  defp search_class(_stop, _search_phrase), do: ""

  @impl true
  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, socket |> assign(search_phrase: search |> String.trim()) |> assign_other_stops()}
  end

  def handle_event(_event, _params, socket) do
    {:noreply, socket}
  end

  defp assign_alerts(socket) do
    alerts =
      socket.assigns.route.id
      |> alerts_on_route()

    socket = assign(socket, :alerts, alerts)

    if changed?(socket, :alerts) do
      socket
      |> assign(:priority_alerts, priority_alerts(alerts))
      |> assign_line_diagram()
    else
      socket
    end
  end

  defp assign_route_data(socket) do
    socket
    |> assign_line_diagram()
    |> assign_map_attributes()
  end

  # re-fit the map to the newly selected variant or direction
  defp push_fit_bounds(%{assigns: %{map_icons: [_ | _] = map_icons}} = socket) do
    push_event(socket, "map:fit_bounds", %{
      id: "new-map",
      bounds: icons_to_bounds(map_icons),
      padding: 50,
      maxZoom: 16
    })
  end

  defp push_fit_bounds(socket), do: socket

  defp assign_route_patterns(%{assigns: %{route: route, direction_id: direction_id}} = socket) do
    route_patterns = route_patterns(route, direction_id)

    socket
    |> assign(:route_patterns, route_patterns)
    |> assign(:selected_route_patterns, route_patterns)
  end

  defp route_patterns(route, direction_id) do
    route.id
    |> maybe_use_green_line_id()
    |> @route_patterns_repo.by_route_id(
      direction_id: direction_id,
      include: "representative_trip.shape,representative_trip.stops"
    )
    |> filter_unwanted_route_patterns(route)
  end

  defp maybe_use_green_line_id("Green-" <> _), do: "Green"
  defp maybe_use_green_line_id(route_id), do: route_id

  defp filter_unwanted_route_patterns(route_patterns, route)
       when route.id in ["Boat-F6", "Boat-F7"] do
    route_patterns
    |> Enum.reject(&(&1.route_id == "Boat-F8"))
  end

  # Use canonical route patterns where available!
  defp filter_unwanted_route_patterns(route_patterns, %{type: type}) when type in [0, 1, 2] do
    Enum.reject(route_patterns, &(!&1.canonical))
  end

  # avoid showing route patterns from multi-route trips that are primarily
  # assigned to another route
  defp filter_unwanted_route_patterns(route_patterns, %{type: 3} = route) do
    Enum.reject(route_patterns, &(&1.route_id != route.id))
  end

  defp filter_unwanted_route_patterns(route_patterns, _route), do: route_patterns

  defp assign_route_stops(%{assigns: %{route: route, direction_id: direction_id}} = socket) do
    # this will include parent stops
    route_stops = @stops_repo.by_route(route.id, direction_id)

    # this will get platforms and less-commonly visited stops too
    route_pattern_stops =
      socket.assigns.route_patterns
      |> Enum.flat_map(& &1.stop_ids)
      |> Enum.uniq()
      |> Enum.map(&@stops_repo.get/1)
      |> Enum.reject(&is_nil/1)

    # route stops come last so they take precedence on duplicate ids
    by_id = Map.new(route_pattern_stops ++ route_stops, &{&1.id, &1})

    stops_by_id =
      Map.new(by_id, fn {id, stop} -> {id, inherit_parent_parking(stop, by_id)} end)

    socket
    |> assign(:stops_by_id, stops_by_id)
    |> assign(:canon_stop_ids, Enum.map(route_stops, & &1.id))
  end

  defp inherit_parent_parking(stop, by_id) do
    with false <- Stops.Stop.has_parking?(stop),
         %{parking_lots: parking_lots} <- by_id[stop.parent_id] do
      %{stop | parking_lots: parking_lots}
    else
      _ -> stop
    end
  end

  defp assign_line_diagram(
         %{
           assigns: %{
             priority_alerts: priority_alerts,
             direction_id: direction_id,
             route: route,
             canon_stop_ids: canon_stop_ids,
             selected_route_patterns: selected_route_patterns,
             stops_by_id: stops_by_id
           }
         } = socket
       ) do
    segments =
      get_segments(
        route,
        direction_id,
        canon_stop_ids,
        stops_by_id,
        selected_route_patterns,
        priority_alerts
      )

    branch_stops = Enum.flat_map(segments, & &1.stops)

    ordered_stop_ids =
      if Enum.empty?(segments) do
        selected_route_patterns |> Stream.flat_map(& &1.stop_ids)
      else
        Stream.map(branch_stops, & &1.stop_id)
      end

    {ordered_stop_keys, _counts} =
      Enum.map_reduce(ordered_stop_ids, %{}, fn stop_id, counts ->
        occurrence = Map.get(counts, stop_id, 0) + 1
        {{stop_id, occurrence}, Map.put(counts, stop_id, occurrence)}
      end)

    stop_id_to_segment = ordered_stop_keys |> Enum.zip(branch_stops) |> Map.new()

    ordered_stops =
      Enum.map(ordered_stop_keys, fn {stop_id, _occurrence} ->
        Map.fetch!(stops_by_id, stop_id)
      end)

    socket
    |> assign(:stops, ordered_stops)
    |> assign(:stops_with_keys, Enum.zip(ordered_stops, ordered_stop_keys))
    |> assign(:line_diagram_segments, segments)
    |> assign(:stop_id_to_segment, stop_id_to_segment)
    |> then(&assign(&1, :stop_groups, stop_groups(&1.assigns)))
  end

  defp assign_other_stops(%{assigns: %{search_phrase: ""}} = socket) do
    assign(socket, :other_stops, [])
  end

  defp assign_other_stops(
         %{
           assigns: %{stops: stops, stops_by_id: stops_by_id, search_phrase: search_phrase}
         } = socket
       ) do
    displayed_stop_names = Enum.map(stops, & &1.name)

    socket
    |> assign(
      :other_stops,
      stops_by_id
      |> Map.values()
      |> Enum.uniq_by(& &1.name)
      |> Enum.filter(fn %{name: stop_name} ->
        stop_name not in displayed_stop_names and stop_name_match?(stop_name, search_phrase)
      end)
    )
  end

  defp stop_name_match?(stop_name, search_phrase) do
    stop_name
    |> String.downcase()
    |> String.contains?(search_phrase |> String.downcase())
  end

  defp assign_map_attributes(socket) do
    socket
    |> assign_map_lines()
    |> assign_map_icons()
  end

  defp assign_map_lines(%{assigns: %{selected_route_patterns: selected_route_patterns}} = socket) do
    map_route_shapes =
      selected_route_patterns
      |> Enum.map(fn route_pattern ->
        %{
          coordinates:
            route_pattern.representative_trip_polyline
            |> Polyline.decode()
            |> Enum.map(fn {lng, lat} -> [lng, lat] end)
        }
      end)

    assign(socket, :map_route_shapes, map_route_shapes)
  end

  defp assign_map_icons(%{assigns: %{stops: stops}} = socket) do
    map_icons =
      stops
      |> Enum.uniq_by(& &1.id)
      |> Enum.map(
        &%{
          id: &1.id,
          coordinates: [&1.longitude, &1.latitude],
          type: "icon-svg",
          name: "icon-stop-circle-bordered-expanded",
          class: "size-3 cursor-pointer",
          popup:
            socket.assigns
            |> assign(:stop, &1)
            |> stop_popup()
        }
      )

    socket
    |> assign(:map_icons, map_icons)
  end

  defp stop_popup(assigns) do
    stop_id = assigns.stop.parent_id || assigns.stop.id

    assigns =
      assigns
      |> assign(:connections, stop_connections(stop_id, assigns.route.id))
      |> assign(:bus_route?, assigns.route.type == 3)

    ~H"""
    <div class="bg-white text-black">
      <div class="p-2 pr-8 border-b-xs border-b-gray-lighter flex gap-2 items-start">
        <.stop_icon route={@route} />
        <strong class="notranslate text-sm leading-5" data-test="stop-name">{@stop.name}</strong>
        <div class="h-5 flex items-center shrink-0">
          <.a11y_and_parking stop={@stop} bus_route?={@bus_route?} rounded?={true} tooltip?={false} />
        </div>
      </div>

      <div :if={@connections != []} class="p-2 flex flex-wrap gap-1 items-center">
        <span class="text-xs text-charcoal-30">{~t"Connections"}</span>
        <RouteComponents.route_icon :for={route <- @connections} size="small" route={route} />
      </div>

      <div class="p-2 text-sm">
        <a href={
          ~p"/departures/?route_id=#{@route.id}&direction_id=#{@direction_id}&stop_id=#{@stop.id}"
        }>
          {~t(View Schedule)}
        </a>
      </div>
    </div>
    """
  end

  defp branch_stop_to_stop(%Stops.Stop{} = stop, _) do
    stop
  end

  defp branch_stop_to_stop(branch_stop, stops_by_id) do
    stops_by_id |> Map.get(branch_stop.stop_id)
  end

  defp typical_stop_group(assigns) do
    ~H"""
    <li
      :for={{branch_stop, {_stop_id, occurrence}} <- Enum.zip(@stops, @stop_keys)}
      class={search_class(branch_stop_to_stop(branch_stop, @stops_by_id), @search_phrase) <> " m-schedule-diagram__stop border-xs border-gray-lightest stop_list_main_result relative"}
    >
      <.stop_card_segment
        :if={!Enum.empty?(@stop_id_to_segment)}
        segment_data={branch_stop}
        occurrence={occurrence}
        route={@route}
      />
      <.stop_card
        stop={branch_stop_to_stop(branch_stop, @stops_by_id)}
        occurrence={occurrence}
        bus_route?={@bus_route?}
        route={@route}
        direction_id={@direction_id}
        search_phrase={@search_phrase}
        stop_x={segment_indent(branch_stop, @route)}
      />
    </li>
    """
  end

  defp atypical_stop_group(%{stops: [single_stop]} = assigns) do
    {_stop_id, occurrence} = List.first(assigns.stop_keys)

    assigns =
      assigns
      |> assign(:branch_stop, single_stop)
      |> assign(:occurrence, occurrence)

    ~H"""
    <li class={search_class(branch_stop_to_stop(@branch_stop, @stops_by_id), @search_phrase) <> " m-schedule-diagram__stop stop_list_main_result relative"}>
      <.stop_card_segment
        :if={@branch_stop && !Enum.empty?(@stop_id_to_segment)}
        segment_data={@branch_stop}
        occurrence={@occurrence}
      />
      <.stop_card
        stop={branch_stop_to_stop(@branch_stop, @stops_by_id)}
        bus_route?={@bus_route?}
        route={@route}
        direction_id={@direction_id}
        search_phrase={@search_phrase}
        stop_x={segment_indent(@branch_stop, @route)}
        occurrence={@occurrence}
        annotation={~t(Less common stop)}
      />
    </li>
    """
  end

  defp atypical_stop_group(assigns) do
    last_stop_key =
      if assigns.index > 0 do
        assigns.segments
        |> Enum.at(assigns.index - 1)
        |> elem(0)
        |> Map.fetch!(:stop_keys)
        |> List.last()
      else
        nil
      end

    next_stop_key =
      if assigns.index + 1 < assigns.segments |> Enum.count() do
        assigns.segments
        |> Enum.at(assigns.index + 1)
        |> elem(0)
        |> Map.fetch!(:stop_keys)
        |> List.first()
      else
        nil
      end

    this_stop_key = List.first(assigns.stop_keys)

    segment_data = interpolated_segment(assigns.stop_id_to_segment, last_stop_key, this_stop_key)

    next_segment_data =
      if next_stop_key do
        assigns.stop_id_to_segment |> Map.fetch!(next_stop_key)
      else
        nil
      end

    last_segment_data =
      if last_stop_key do
        assigns.stop_id_to_segment |> Map.fetch!(last_stop_key)
      else
        nil
      end

    assigns =
      assigns
      |> assign(:segment_data, segment_data)
      |> assign(:next_segment_data, next_segment_data)
      |> assign(:last_segment_data, last_segment_data)

    ~H"""
    <li class="w-full m-schedule-diagram__stop border-xs border-gray-lightest stop_list_main_result relative pl-0 pb-0 pr-0 pt-0">
      <DotcomWeb.Components.unstyled_accordion
        class="w-full"
        summary_class="ml-2 block"
        chevron_class="absolute right-[1rem] top-[0.5rem]"
      >
        <:heading>
          <div class="overflow-clip h-[3rem] hidden relative group-open:flex">
            <.stop_card_segment
              :if={assigns.index > 0 and is_nil(@segment_data |> Map.get(:id, nil))}
              segment_data={@segment_data}
              show_marker?={false}
              id_suffix={"-group-#{@index}"}
              route={@route}
            />
            <span style={"margin-left: calc( #{segment_indent(@segment_data, @route)}px + 1rem )"}>
              {gettext(
                "Hide %{count} %{stop_label}",
                %{
                  count: Enum.count(@stops),
                  stop_label: @stop_type_label_plural
                }
              )}
            </span>
          </div>
          <div class="overflow-visible h-[3rem] relative group-open:hidden flex items-center">
            <span class="h-full w-0"><.squiggle
              route={@route}
              next_segment_data={@next_segment_data}
              last_segment_data={@last_segment_data}
              collapsed_stops={if @route.id == "Green", do: @stops, else: []}
            /></span>
            <span
              class="relative t-0"
              style={"margin-left: calc( #{segment_indent(%{stop_lane: :right}, @route)}px + #{if @route.id == "Green", do: "1.5rem", else: "0.5rem"} )"}
            >
              {gettext(
                "Show %{count} %{stop_label}",
                %{
                  count: Enum.count(@stops),
                  stop_label: @stop_type_label_plural
                }
              )}
            </span>
          </div>
        </:heading>
        <:content>
          <div class="ml-[-1px]">
            <.typical_stop_group {assigns} />
          </div>
        </:content>
      </DotcomWeb.Components.unstyled_accordion>
    </li>
    """
  end

  defp stop_icon(%{route: %{type: 3}} = assigns) do
    ~H"""
    <.icon
      type="icon-svg"
      aria-label={~t"bus stop"}
      class="shrink-0 h-5 w-5"
      name="icon-stop-default"
    />
    """
  end

  defp stop_icon(assigns) do
    ~H"""
    <.icon
      type="icon-svg"
      aria-label={~t"station"}
      class="shrink-0 h-5 w-5"
      name="icon-circle-t-default"
    />
    """
  end

  attr :stop, Stops.Stop, required: true
  attr :bus_route?, :boolean, required: true
  attr :route, Routes.Route, required: true
  attr :direction_id, :any, required: true
  attr :search_phrase, :string, default: ""
  attr :stop_x, :integer, default: 50
  attr :occurrence, :integer, default: 1
  attr :annotation, :string, default: nil

  defp stop_card(assigns) do
    stop_id = assigns.stop.parent_id || assigns.stop.id
    assigns = assign(assigns, :connections, stop_connections(stop_id, assigns.route.id))

    ~H"""
    <DotcomWeb.Components.LineDiagram.StopCard.stop_card
      stop={@stop}
      bus_route?={@bus_route?}
      route={@route}
      direction_id={@direction_id}
      connections={@connections}
      search_phrase={@search_phrase}
      stop_x={@stop_x}
      occurrence={@occurrence}
      annotation={@annotation}
    />
    """
  end

  defp stop_connections(stop_id, route_id) do
    @routes_repo.by_stop(stop_id, include: "stop.connecting_stops")
    |> Enum.reject(fn route -> route.id == route_id end)
    |> consolidate_type(2)
    |> consolidate_type(4)
  end

  defp consolidate_type(connections, type) do
    # Only keep the first #{type} connection
    first_found = connections |> Enum.find(fn route -> route.type == type end)

    if first_found do
      connections |> Enum.reject(fn route -> route.type == type and route != first_found end)
    else
      connections
    end
  end

  defp assign_fare_card(%{assigns: %{route: route}} = socket) do
    socket
    |> assign(:fare_card, [])
    |> start_async("fare_card", fn ->
      route
      |> Routes.Route.type_atom()
      |> mode_fare_card()
      |> DotcomWeb.PartialView.paragraph(%Plug.Conn{query_params: %{}})
    end)
  end

  defp assign_pdfs(%{assigns: %{route_id: route_id, date: date}} = socket) do
    socket
    |> assign(:route_pdfs, [])
    |> start_async("route_pdfs", fn ->
      Dotcom.RoutePdfs.fetch_and_choose_pdfs(route_id, date)
    end)
  end

  defp map(assigns) do
    ~H"""
    <MaplibreX.Components.map
      id="new-map"
      center={[-71.0589, 42.3601]}
      style={@map_style}
      zoom={10}
      min_zoom={7}
      class="h-96 w-full"
    />

    <MaplibreX.Components.fullscreen_control
      id="new-map-fullscreen"
      map_id="new-map"
      position="top-right"
    />

    <MaplibreX.Components.navigation_control
      id="new-map-navigation"
      map_id="new-map"
      position="top-left"
    />

    <MaplibreX.Components.geojson_layer
      id="new-map-lines-outline"
      map_id="new-map"
      data={map_shapes_to_feature_collection(@map_route_shapes)}
      type="line"
      paint={%{"line-color" => "#000000", "line-width" => 6}}
      layout={%{"line-cap" => "round", "line-join" => "round"}}
    />

    <%!-- Shares the source created by the outline layer above; added after it so it draws on top --%>
    <MaplibreX.Components.line_layer
      id="new-map-lines"
      map_id="new-map"
      source_id="new-map-lines-outline-source"
      paint={%{"line-color" => @route_color, "line-width" => 4}}
      layout={%{"line-cap" => "round", "line-join" => "round"}}
    />

    <div id="new-map-stops">
      <MaplibreX.Components.marker
        :for={icon <- @map_icons}
        id={"new-map-stop-#{icon.id}"}
        map_id="new-map"
        lng_lat={icon.coordinates}
        popup_html={render_popup(icon.popup)}
        popup_focus_after_open={false}
        popup_offset={10}
      >
        <span class="m-line-map__stop">
          <.icon type={icon.type} name={icon.name} class={icon.class} />
        </span>
      </MaplibreX.Components.marker>
    </div>

    <div id="new-map-vehicles">
      <MaplibreX.Components.marker
        :for={vehicle <- @vehicle_icons}
        id={"new-map-vehicle-#{vehicle.id}"}
        map_id="new-map"
        lng_lat={vehicle.coordinates}
        transition={1000}
        popup_html={render_popup(vehicle.popup)}
        popup_focus_after_open={false}
        popup_offset={if is_nil(vehicle.bearing), do: 15, else: 5}
      >
        <div
          class="m-line-map__vehicle"
          style={"transform: translate(#{Enum.at(vehicle.offset, 0)}rem, #{Enum.at(vehicle.offset, 1)}rem)"}
        >
          <div
            class="m-line-map__vehicle-layer"
            style={if vehicle.rotation, do: "transform: rotate(#{vehicle.rotation}deg)"}
          >
            <.icon
              type="icon-svg"
              name={if is_nil(vehicle.bearing), do: "icon-circle-solid", else: "vehicle-puck"}
              class={"size-7 cursor-pointer m-line-map__puck #{vehicle.icon_class}"}
            />
          </div>
          <div class="m-line-map__vehicle-layer">
            <.icon
              type="icon-svg"
              name={vehicle.icon}
              class={"size-6 cursor-pointer #{other_color(vehicle.icon_class)}"}
            />
          </div>
        </div>
      </MaplibreX.Components.marker>
    </div>

    <MaplibreX.Components.geojson_layer
      id="new-map-fog"
      map_id="new-map"
      data={@fog_poly_data}
      type="fill"
      paint={
        %{
          "fill-color" => "#f4f4f4",
          "fill-opacity" => 1,
          "fill-outline-color" => "rgba(0,0,0,0)"
        }
      }
    />
    """
  end

  defp icons_to_bounds(icons) do
    {lngs, lats} = icons |> Enum.map(&List.to_tuple(&1.coordinates)) |> Enum.unzip()

    [[Enum.min(lngs), Enum.min(lats)], [Enum.max(lngs), Enum.max(lats)]]
  end

  defp render_popup(%Phoenix.LiveView.Rendered{} = heex) do
    heex
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  defp map_shapes_to_feature_collection(shapes) do
    %{
      "type" => "FeatureCollection",
      "features" =>
        Enum.map(shapes, fn %{coordinates: coordinates} ->
          %{
            "type" => "Feature",
            "properties" => %{},
            "geometry" => %{"type" => "LineString", "coordinates" => coordinates}
          }
        end)
    }
  end

  defp route_pdf_sidebar_content(assigns) do
    ~H"""
    <div :if={!Enum.empty?(@route_pdfs)}>
      <h2 class="text-xl mt-0">{~t(Printable Schedules)}</h2>
      <div class="flex items-center pb-1">
        {route_pdf_link(@route_pdfs, @route, @date)}
      </div>
    </div>
    """
  end

  def guides(assigns) do
    ~H"""
    <a
      :for={guide <- @guides}
      href={guide.link}
      class="text-black text-lg font-bold font-heading"
    >
      <img
        src={Util.site_path(:static_url, [guide.image])}
        class="w-full mb-sm"
        loading="lazy"
        alt=""
      />
      <div>{guide.title}</div>
    </a>
    """
  end

  def stop_groups(%{
        line_diagram_segments: [],
        stops_with_keys: stops_with_keys
      }) do
    [
      %{
        typical?: true,
        stops:
          stops_with_keys
          |> Enum.map(fn {stop, _key} ->
            %BranchStop{stop_id: stop.id, connections: []}
          end)
      }
    ]
    |> with_stop_keys()
  end

  def stop_groups(%{
        route: %{id: "Green"},
        line_diagram_segments: segments,
        selected_route_patterns: patterns,
        stops_by_id: stops_by_id
      }) do
    group_by_stop = green_group_by_stop(patterns, stops_by_id)

    segments
    |> Enum.flat_map(& &1.stops)
    |> Enum.map(fn stop ->
      stop_station_id = station_id(stop.stop_id, stops_by_id)
      {Map.get(group_by_stop, stop_station_id), stop}
    end)
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.map(fn [{group, _} | _] = stops ->
      %{typical?: is_nil(group), stops: Enum.map(stops, &elem(&1, 1))}
    end)
    |> with_stop_keys()
  end

  def stop_groups(%{
        line_diagram_segments: line_diagram_segments,
        route: route
      }) do
    collapse? =
      route.type == 3 and
        Enum.any?(line_diagram_segments, &(&1.typical? and &1.stops != []))

    line_diagram_segments
    |> Enum.reject(&(&1.stops == []))
    |> Enum.chunk_by(&(collapse? and &1.typical? == false))
    |> Enum.map(fn [first | _] = group ->
      %{
        typical?: not collapse? or first.typical?,
        stops: Enum.flat_map(group, & &1.stops)
      }
    end)
    |> with_stop_keys()
  end

  defp with_stop_keys(groups) do
    {groups, _counts} =
      Enum.map_reduce(groups, %{}, fn group, counts ->
        {keys, counts} =
          Enum.map_reduce(group.stops, counts, fn stop, acc ->
            occurrence = Map.get(acc, stop.stop_id, 0) + 1
            {{stop.stop_id, occurrence}, Map.put(acc, stop.stop_id, occurrence)}
          end)

        {Map.put(group, :stop_keys, keys), counts}
      end)

    Enum.with_index(groups)
  end

  # Collapse only the interior of each range; keep junctions and termini visible.
  @green_collapse_ranges [
    {"Green-B", "place-kencl", "place-lake"},
    {"Green-C", "place-kencl", "place-clmnl"},
    {"Green-D", "place-kencl", "place-river"},
    {"Green-E", "place-coecl", "place-hsmnl"},
    {"Green-E", "place-lech", "place-mdftf"}
  ]
  @green_collapse_boundaries @green_collapse_ranges
                             |> Enum.flat_map(fn {_, first, last} -> [first, last] end)
                             |> MapSet.new()

  defp green_group_by_stop(patterns, stops_by_id) do
    groups_by_station =
      Enum.reduce(patterns, %{}, fn pattern, groups_by_station ->
        Enum.reduce(
          @green_collapse_ranges,
          groups_by_station,
          &add_green_range_group(&1, pattern.route_id, pattern.stop_ids, stops_by_id, &2)
        )
      end)

    # Leave stations assigned to multiple ranges visible rather than choosing a branch.
    Enum.reduce(groups_by_station, %{}, fn {stop_id, groups}, acc ->
      case MapSet.to_list(groups) do
        [group] -> Map.put(acc, stop_id, group)
        _ -> acc
      end
    end)
  end

  defp add_green_range_group(
         {route_id, first, last} = range,
         route_id,
         pattern_stop_ids,
         stops_by_id,
         groups_by_station
       ) do
    stop_ids = Enum.map(pattern_stop_ids, &station_id(&1, stops_by_id))

    case {Enum.find_index(stop_ids, &(&1 == first)), Enum.find_index(stop_ids, &(&1 == last))} do
      {nil, _} ->
        groups_by_station

      {_, nil} ->
        groups_by_station

      {first_index, last_index} ->
        stop_ids
        |> Enum.slice(min(first_index, last_index) + 1, abs(last_index - first_index) - 1)
        |> Enum.reject(&MapSet.member?(@green_collapse_boundaries, &1))
        |> Enum.reduce(groups_by_station, fn stop_id, station_groups ->
          Map.update(station_groups, stop_id, MapSet.new([range]), &MapSet.put(&1, range))
        end)
    end
  end

  defp add_green_range_group(
         _range,
         _route_id,
         _pattern_stop_ids,
         _stops_by_id,
         groups_by_station
       ),
       do: groups_by_station

  defp station_id(stop_id, stops_by_id) do
    case Map.fetch!(stops_by_id, stop_id) do
      %{parent_id: parent_id} when not is_nil(parent_id) -> parent_id
      _ -> stop_id
    end
  end
end
