defmodule DotcomWeb.Live.UpcomingDeparturesLiveTest do
  use DotcomWeb.ConnCase

  import Mox
  import Phoenix.LiveViewTest

  alias Dotcom.InSeatTransfers.TripHeading
  alias Dotcom.ScheduleFinder.TripDetails.{TripStop, VehicleInfo}
  alias Dotcom.UpcomingDepartures.UpcomingTripDetails
  alias DotcomWeb.Live.UpcomingDeparturesLive
  alias Phoenix.LiveView.AsyncResult
  alias Test.Support.{Factories, FactoryHelpers}

  @date_time_module Application.compile_env!(:dotcom, :date_time_module)

  @moduletag capture_log: false

  setup [:verify_on_exit!, :set_mox_global]

  setup _ do
    stub_with(Dotcom.Utils.DateTime.Mock, Dotcom.Utils.DateTime)

    stub(Routes.Repo.Mock, :get, fn id ->
      Factories.Routes.Route.build(:route, %{id: id})
    end)

    stub(Stops.Repo.Mock, :get, fn id ->
      Factories.Stops.Stop.build(:stop, %{id: id})
    end)

    stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> [] end)
    stub(Predictions.Repo.Mock, :all, fn _ -> [] end)

    stub(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
      :no_service
    end)

    :ok
  end

  defp allow_mocks(route_id, stop_id, direction_id) do
    upcoming_departure_params = %{
      route_id: route_id,
      direction_id: direction_id,
      stop_id: stop_id
    }

    allow(Routes.Repo.Mock, self(), fn ->
      GenServer.whereis({:global, upcoming_departure_params})
    end)

    allow(Schedules.Repo.Mock, self(), fn ->
      GenServer.whereis({:global, upcoming_departure_params})
    end)

    allow(Dotcom.Utils.DateTime.Mock, self(), fn ->
      GenServer.whereis({:global, upcoming_departure_params})
    end)
  end

  @tag :flaky
  test "loads, fetching route, stop info & subscribing to upcoming departures", %{conn: conn} do
    route_id_param = FactoryHelpers.build(:id)
    stop_id_param = FactoryHelpers.build(:id)
    direction_id = FactoryHelpers.build(:direction_id)

    expect(Routes.Repo.Mock, :get, 3, fn route_id ->
      assert route_id == route_id_param
      Factories.Routes.Route.build(:route)
    end)

    expect(Stops.Repo.Mock, :get, 2, fn stop_id ->
      assert stop_id == stop_id_param
      Factories.Stops.Stop.build(:stop, %{id: stop_id})
    end)

    {:ok, view, _} = start_live_view(conn, route_id_param, direction_id, stop_id_param)
    pid = view.pid
    :erlang.trace(pid, true, [:receive])

    assert_receive {:trace, ^pid, :receive,
                    %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

    assert view
           |> element("[data-test=\"u_d:async_success\"]")
           |> has_element?()
  end

  @tag :flaky
  test "shows last scheduled trip for subway", %{conn: conn} do
    route = Factories.Routes.Route.build(:subway_route)
    stop = Factories.Stops.Stop.build(:stop)
    route_id = route.id
    stop_id = stop.id
    direction_id = FactoryHelpers.build(:direction_id)

    stub(Routes.Repo.Mock, :get, fn _ -> route end)
    stub(Stops.Repo.Mock, :get, fn _ -> stop end)

    schedules = Factories.Schedules.Schedule.build_list(3, :schedule)

    # Last scheduled time is in the future
    last_schedule =
      Factories.Schedules.Schedule.build(:schedule,
        time: @date_time_module.now() |> DateTime.shift(minute: 40)
      )

    expect(Schedules.Repo.Mock, :by_route_ids, 3, fn _, _ ->
      schedules ++ [last_schedule]
    end)

    # Available upcoming departures are earlier than the last scheduled time
    expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, 1, fn _, _ ->
      Factories.UpcomingDepartures.build_list(15, :upcoming_departure,
        time: @date_time_module.now() |> DateTime.shift(minute: 20)
      )
    end)

    {:ok, view, _} = start_live_view(conn, route_id, direction_id, stop_id)
    pid = view.pid
    :erlang.trace(pid, true, [:receive])

    assert_receive {:trace, ^pid, :receive,
                    %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

    {:ok, rendered_time} = Dotcom.Utils.Time.format(last_schedule.time, :hour_12_minutes)

    assert view
           |> element("[data-test=\"u_d:async_success\"]")
           |> has_element?()

    assert render(view) =~ "Scheduled service continues until #{rendered_time}"
  end

  @tag :flaky
  test "receives and shows service ended message", %{conn: conn} do
    # Setup
    expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
      :service_ended
    end)

    {:ok, view, _} = start_live_view(conn)
    pid = view.pid
    :erlang.trace(pid, true, [:receive])

    assert_receive {:trace, ^pid, :receive,
                    %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

    assert view
           |> element("[data-test=\"u_d:async_success\"]")
           |> has_element?()

    assert render(view) =~ "Service ended"
  end

  describe "shows no realtime message" do
    setup do
      stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ ->
        Factories.Schedules.Schedule.build_list(1, :schedule,
          time: @date_time_module.now() |> DateTime.shift(minute: 40)
        )
      end)

      :ok
    end

    @tag :flaky
    test "with scheduled departures", %{conn: conn} do
      upcoming_departures =
        Factories.UpcomingDepartures.build_list(15, :upcoming_departure,
          time: @date_time_module.now() |> DateTime.shift(minute: 20)
        )

      expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
        {:no_realtime, upcoming_departures}
      end)

      {:ok, view, _} = start_live_view(conn)
      pid = view.pid
      :erlang.trace(pid, true, [:receive])

      assert_receive {:trace, ^pid, :receive,
                      %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

      assert view
             |> element("[data-test=\"u_d:async_success\"]")
             |> has_element?()

      assert render(view) =~
               "There are currently no realtime departures available. Scheduled departures are shown below."
    end

    @tag :flaky
    test "without scheduled departures", %{conn: conn} do
      expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
        :no_realtime
      end)

      {:ok, view, _} = start_live_view(conn)
      pid = view.pid
      :erlang.trace(pid, true, [:receive])

      assert_receive {:trace, ^pid, :receive,
                      %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

      assert view
             |> element("[data-test=\"u_d:async_success\"]")
             |> has_element?()

      assert render(view) =~ "There are currently no realtime departures available."
    end
  end

  @tag :flaky
  test "shows error when server error occurs", %{conn: conn} do
    stub(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
      :no_realtime
    end)

    route_id = FactoryHelpers.build(:id)
    direction_id = FactoryHelpers.build(:direction_id)
    stop_id = FactoryHelpers.build(:id)
    params = %{route_id: route_id, direction_id: direction_id, stop_id: stop_id}

    {:ok, view, _} = start_live_view(conn, route_id, direction_id, stop_id)
    pid = view.pid
    :erlang.trace(pid, true, [:receive])

    assert_receive {:trace, ^pid, :receive,
                    %Phoenix.Socket.Broadcast{event: "upcoming_departures"}}

    assert view
           |> element("[data-test=\"u_d:async_success\"]")
           |> has_element?()

    # trigger the correct server's terminate/2
    :ok =
      GenServer.whereis({:global, {Dotcom.UpcomingDepartures.Server, params}})
      |> GenServer.stop(:normal)

    assert_receive {:trace, ^pid, :receive,
                    %Phoenix.Socket.Broadcast{event: "upcoming_departures", payload: :terminated}}

    refute view
           |> element("[data-test=\"u_d:async_success\"]")
           |> has_element?()

    assert view
           |> element("[data-test=\"u_d:async_failed\"]")
           |> has_element?()

    assert render(view) =~ "Connection lost"
  end

  test "doesn't crash if schedules are nil", %{conn: conn} do
    stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> nil end)

    route_id_param = FactoryHelpers.build(:id)
    stop_id_param = FactoryHelpers.build(:id)
    direction_id = FactoryHelpers.build(:direction_id)

    params = %{route_id: route_id_param, direction_id: direction_id, stop_id: stop_id_param}
    start_supervised!({Test.Support.PredictionsManager, params})

    expect(Routes.Repo.Mock, :get, 3, fn route_id ->
      assert route_id == route_id_param
      Factories.Routes.Route.build(:route)
    end)

    expect(Stops.Repo.Mock, :get, 2, fn stop_id ->
      assert stop_id == stop_id_param
      Factories.Stops.Stop.build(:stop, %{id: stop_id})
    end)

    {:ok, view, _} = start_live_view(conn, route_id_param, direction_id, stop_id_param)

    departures_pid = GenServer.whereis(Dotcom.UpcomingDepartures.Server.server_name(params))
    _ = :sys.get_state(departures_pid)
    feed_pid = GenServer.whereis(Dotcom.PredictedSchedules.Server.server_name(params))
    _ = :sys.get_state(feed_pid)

    on_exit(fn ->
      for pid <- [departures_pid, feed_pid], Process.alive?(pid) do
        GenServer.stop(pid)
      end
    end)

    assert render(view) =~ "Connection lost"
  end

  test "renders a delayed scheduled time with realtime indicator and Delayed substatus" do
    route = Factories.Routes.Route.build(:commuter_rail_route)
    scheduled_time = ~U[2026-10-07 16:30:00Z]

    departure =
      Factories.UpcomingDepartures.build(:upcoming_departure,
        route: route,
        arrival_status: {:delayed_without_prediction, scheduled_time},
        arrival_substatus: {:status, "Delayed"},
        time: scheduled_time
      )

    html =
      render_component(&UpcomingDeparturesLive.upcoming_departures_section/1,
        upcoming_departures: [departure],
        loaded_upcoming_trips: %{},
        route: route,
        stop: Factories.Stops.Stop.build(:stop),
        last_trip_time: nil
      )

    document = Floki.parse_document!(html)
    struck_time = Floki.find(document, ".text-nowrap .line-through")
    assert Floki.text(struck_time) =~ "4:30"
    assert Floki.find(document, "span.text-xs") |> Floki.text() =~ "Delayed"
  end

  test "renders in-seat transfer trips in trip details" do
    route = Factories.Routes.Route.build(:bus_route)
    continuing_route = Factories.Routes.Route.build(:bus_route)
    departure = Factories.UpcomingDepartures.build(:upcoming_departure, route: route)
    time = {:time, ~U[2026-10-07 16:30:00Z]}

    trip_stop = fn name ->
      %TripStop{
        cancelled?: false,
        stop_id: FactoryHelpers.build(:id),
        stop_name: name,
        stop_sequence: 1,
        time: time
      }
    end

    trip_details = %UpcomingTripDetails{
      stops_before: [],
      stop: trip_stop.("Selected stop"),
      stops_after: [
        trip_stop.("Last stop on trip"),
        %TripHeading{headsign: "Continuing destination", route: continuing_route},
        trip_stop.("Stop on continuing trip")
      ],
      vehicle_info: %VehicleInfo{status: :location_unavailable}
    }

    html =
      render_component(&UpcomingDeparturesLive.upcoming_departures_section/1,
        upcoming_departures: [departure],
        loaded_upcoming_trips: %{
          {departure.trip_id, departure.stop_sequence} => AsyncResult.ok(trip_details)
        },
        route: route,
        stop: Factories.Stops.Stop.build(:stop),
        last_trip_time: nil
      )

    text = html |> Floki.parse_document!() |> Floki.text()

    assert text =~
             ~r/Last stop on trip.*Trip continues as.*Continuing destination.*Stop on continuing trip/s
  end

  test "trims trip details when the vehicle returns to the viewed stop" do
    route = Factories.Routes.Route.build(:bus_route)
    continuing_route = Factories.Routes.Route.build(:bus_route)
    viewed_stop_id = FactoryHelpers.build(:id)

    departure = Factories.UpcomingDepartures.build(:upcoming_departure, route: route)

    time = {:time, ~U[2026-10-07 16:30:00Z]}

    trip_stop = fn id, name ->
      %TripStop{
        cancelled?: false,
        stop_id: id,
        stop_name: name,
        stop_sequence: 1,
        time: time
      }
    end

    trip_details = %UpcomingTripDetails{
      stops_before: [],
      stop: nil,
      stops_after: [
        trip_stop.(viewed_stop_id, "Viewed stop"),
        trip_stop.(FactoryHelpers.build(:id), "Last stop on trip"),
        %TripHeading{headsign: "Continuing destination", route: continuing_route},
        trip_stop.(viewed_stop_id, "Return to viewed stop"),
        trip_stop.(FactoryHelpers.build(:id), "Stop after return")
      ],
      vehicle_info: %VehicleInfo{status: :location_unavailable}
    }

    html =
      render_component(&UpcomingDeparturesLive.upcoming_departures_section/1,
        upcoming_departures: [departure],
        loaded_upcoming_trips: %{
          {departure.trip_id, departure.stop_sequence} => AsyncResult.ok(trip_details)
        },
        route: route,
        stop: Factories.Stops.Stop.build(:stop, id: viewed_stop_id),
        last_trip_time: nil
      )

    text = html |> Floki.parse_document!() |> Floki.text()

    assert text =~ "Return to viewed stop"
    refute text =~ "Stop after return"
  end

  test "adds '(current stop)' to the selected trip stop" do
    route = Factories.Routes.Route.build(:bus_route)
    viewed_stop_id = FactoryHelpers.build(:id)

    departure =
      Factories.UpcomingDepartures.build(:upcoming_departure,
        route: route,
        stop_sequence: 2
      )

    trip_details = %UpcomingTripDetails{
      stops_before: [trip_stop(viewed_stop_id, "Earlier occurrence", 1)],
      stop: trip_stop(viewed_stop_id, "Selected stop", departure.stop_sequence),
      stops_after: [trip_stop(FactoryHelpers.build(:id), "Next stop", 3)],
      vehicle_info: %VehicleInfo{status: :location_unavailable}
    }

    document = render_trip_details(route, departure, trip_details, viewed_stop_id)
    labels = Floki.find(document, ".notranslate") |> Enum.map(&Floki.text/1)

    assert Enum.any?(labels, &(&1 =~ "Selected stop" and &1 =~ "(current stop)"))
    refute Enum.any?(labels, &(&1 =~ "Earlier occurrence" and &1 =~ "(current stop)"))
    refute Enum.any?(labels, &(&1 =~ "Next stop" and &1 =~ "(current stop)"))
  end

  test "does not add '(current stop)' to other stops" do
    route = Factories.Routes.Route.build(:bus_route)
    viewed_stop_id = FactoryHelpers.build(:id)
    departure = Factories.UpcomingDepartures.build(:upcoming_departure, route: route)

    trip_details = %UpcomingTripDetails{
      stops_before: [
        trip_stop(viewed_stop_id, "Different occurrence", departure.stop_sequence + 1)
      ],
      stop: nil,
      stops_after: [],
      vehicle_info: %VehicleInfo{status: :location_unavailable}
    }

    document = render_trip_details(route, departure, trip_details, viewed_stop_id)
    refute Floki.find(document, ".notranslate .sr-only") |> Floki.text() =~ "(current stop)"
  end

  defp start_live_view(conn, route_id \\ nil, direction_id \\ nil, stop_id \\ nil) do
    route_id = route_id || FactoryHelpers.build(:id)
    direction_id = direction_id || FactoryHelpers.build(:direction_id)
    stop_id = stop_id || FactoryHelpers.build(:id)
    allow_mocks(route_id, stop_id, direction_id)

    live_isolated(conn, UpcomingDeparturesLive,
      session: %{
        "route_id" => route_id,
        "direction_id" => direction_id,
        "stop_id" => stop_id
      },
      on_error: :warn
    )
  end

  defp trip_stop(stop_id, name, sequence) do
    %TripStop{
      cancelled?: false,
      stop_id: stop_id,
      stop_name: name,
      stop_sequence: sequence,
      time: {:time, ~U[2026-10-07 16:30:00Z]}
    }
  end

  defp render_trip_details(route, departure, trip_details, viewed_stop_id) do
    render_component(&UpcomingDeparturesLive.upcoming_departures_section/1,
      upcoming_departures: [departure],
      loaded_upcoming_trips: %{
        {departure.trip_id, departure.stop_sequence} => AsyncResult.ok(trip_details)
      },
      route: route,
      stop: Factories.Stops.Stop.build(:stop, id: viewed_stop_id),
      last_trip_time: nil
    )
    |> Floki.parse_document!()
  end
end
