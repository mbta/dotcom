defmodule DotcomWeb.LineDiagramLiveTest do
  use DotcomWeb.ConnCase, async: true

  import Mox
  import Phoenix.LiveViewTest

  alias Dotcom.PredictedSchedules
  alias Dotcom.PredictedSchedules.Server, as: PredictedSchedulesServer
  alias DotcomWeb.LineDiagramLive
  alias Phoenix.LiveView.AsyncResult
  alias Test.Support.{Factories, PredictedScheduleHelper, PredictionsManager}

  defp element_classes(html, selector) do
    html |> Floki.attribute(selector, "class") |> hd() |> String.split()
  end

  setup_all do
    _ = start_supervised({Phoenix.PubSub, name: Vehicles.PubSub})

    :ok
  end

  setup :verify_on_exit!

  setup do
    vehicle_repo = Module.concat(__MODULE__, "VehiclesRepo#{System.unique_integer([:positive])}")
    start_supervised!({Vehicles.Repo, name: vehicle_repo})

    route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})
    polyline = Polyline.encode([{-71.06, 42.35}, {-71.07, 42.36}])

    pattern_a_stops = Faker.Util.sample_uniq(14, fn -> Faker.String.base64(8) end)
    pattern_b_stops = Faker.Util.sample_uniq(14, fn -> Faker.String.base64(8) end)

    pattern_a =
      Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
        route_id: route.id,
        representative_trip_polyline: polyline,
        typicality: 1,
        stop_ids: pattern_a_stops,
        sort_order: 0,
        headsign: "Headsign A",
        direction_id: 1
      })

    pattern_b =
      Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
        route_id: route.id,
        representative_trip_polyline: polyline,
        typicality: 1,
        stop_ids: pattern_b_stops,
        sort_order: 1,
        headsign: "Headsign B",
        direction_id: 1
      })

    stub_with(Dotcom.Utils.DateTime.Mock, Dotcom.Utils.DateTime)
    stub(Dotcom.PredictedSchedules.Mock, :subscribe, fn _ -> :ok end)
    stub(Dotcom.PredictedSchedules.Mock, :unsubscribe, fn _ -> :ok end)
    stub(Routes.Repo.Mock, :get, fn _ -> route end)
    stub(Routes.Repo.Mock, :by_stop, fn _, _ -> [route] end)

    stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ -> [pattern_a, pattern_b] end)

    stub(Stops.Repo.Mock, :get, fn id ->
      Factories.Stops.Stop.build(:stop, %{id: id, name: stop_name_for_id(id)})
    end)

    stub(Stops.Repo.Mock, :by_route, fn _, _ ->
      Factories.Stops.Stop.build_list(15, :stop)
    end)

    stub(Vehicles.Repo.Mock, :route, fn route_id, opts ->
      Vehicles.Repo.route(route_id, Keyword.put(opts, :name, vehicle_repo))
    end)

    stub(Alerts.Repo.Mock, :by_route_ids, fn _, _ -> [] end)

    stub(
      GTFSRouteBranching.Mock,
      :calculate,
      fn _route, _direction_id, _canon_stop_ids, _system_data ->
        {nil, nil, []}
      end
    )

    stub(Schedules.Repo.Mock, :trip, fn _ -> Factories.Schedules.Trip.build(:trip) end)

    %{route: route, pattern_a: pattern_a, pattern_b: pattern_b, vehicle_repo: vehicle_repo}
  end

  defp label(view) do
    view
    |> render()
    |> Floki.parse_document!()
    |> Floki.find("#variant-menu-button")
    |> Floki.text()
    |> String.trim()
  end

  defp stop_names(view) do
    view
    |> render()
    |> Floki.parse_document!()
    |> Floki.find(".stop_list_main_result .m-schedule-diagram__stop-link")
    |> Enum.map(&(Floki.text(&1) |> String.trim()))
  end

  defp marker_config(marker) do
    [config] = Floki.attribute(marker, "data-config")
    Jason.decode!(config)
  end

  defp vehicle_popup(view, vehicle_id) do
    %{"popup" => %{"html" => popup}} =
      view
      |> element(
        ~s|#new-map-vehicles [id="new-map-vehicle-#{vehicle_id}"][phx-hook="MarkerHook"]|
      )
      |> render()
      |> Floki.parse_fragment!()
      |> marker_config()

    popup
  end

  def stop_name_for_id(stop_id), do: "Stop #{stop_id}"

  describe "predicted-schedules subscriptions" do
    setup do
      %{schedules: schedules, predictions: predictions} =
        PredictedScheduleHelper.predicted_schedule_trip_data()

      predicted_schedules =
        Enum.zip_with(schedules, predictions, fn schedule, prediction ->
          %PredictedSchedule{schedule: schedule, prediction: prediction}
        end)

      %{predicted_schedules: predicted_schedules}
    end

    test "does not subscribe during the disconnected render", %{conn: conn, route: route} do
      expect(Dotcom.PredictedSchedules.Mock, :subscribe, 0, fn _ -> :ok end)
      conn = get(conn, "/schedules/#{route.id}/line_new")
      assert html_response(conn, 200)
    end

    test "variant changes reuse the feed and retain the full snapshot", %{
      conn: conn,
      route: route,
      pattern_a: pattern,
      predicted_schedules: predicted_schedules
    } do
      scope = %{route_id: route.id, direction_id: 0}

      predicted_schedules =
        predicted_schedules
        |> Enum.with_index()
        |> Enum.map(fn {%{schedule: schedule, prediction: prediction}, index} ->
          trip = %{prediction.trip | id: "trip-#{index}"}

          %PredictedSchedule{
            schedule: %{schedule | trip: trip},
            prediction: %{prediction | trip: trip, trip_id: trip.id, arrival_time: nil}
          }
        end)

      vehicles =
        predicted_schedules
        |> Enum.with_index()
        |> Enum.map(fn {%{prediction: prediction}, index} ->
          Factories.Vehicles.Vehicle.build(:vehicle, %{
            id: "vehicle-#{index}",
            route_id: route.id,
            trip_id: prediction.trip_id,
            stop_id: prediction.platform_stop_id,
            stop_sequence: prediction.stop_sequence,
            status: :stopped,
            bearing: 90
          })
        end)

      stub(Vehicles.Repo.Mock, :route, fn _, _ -> vehicles end)

      expect(Dotcom.PredictedSchedules.Mock, :subscribe, fn ^scope ->
        send(self(), {:predicted_schedules, scope, {:ok, predicted_schedules}})
        :ok
      end)

      expect(Dotcom.PredictedSchedules.Mock, :unsubscribe, 0, fn _ -> :ok end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      for vehicle <- vehicles do
        assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"
      end

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="#{pattern.id}"]|)
      |> render_click()

      assert stop_names(view) == Enum.map(pattern.stop_ids, &"Stop #{&1}")

      for vehicle <- vehicles do
        assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"
      end
    end

    test "stores full snapshots and distinguishes loading from a loaded empty list", %{
      route: route,
      predicted_schedules: predicted_schedules
    } do
      scope = %{route_id: route.id, direction_id: 0}

      socket = %Phoenix.LiveView.Socket{
        assigns: %{
          __changed__: %{},
          route: route,
          direction_id: 0,
          predicted_schedules_subscription: scope,
          predicted_schedules: AsyncResult.loading()
        }
      }

      assert {:noreply, socket} =
               LineDiagramLive.handle_info(
                 {:predicted_schedules, scope, {:ok, predicted_schedules}},
                 socket
               )

      assert %AsyncResult{ok?: true, result: ^predicted_schedules} =
               socket.assigns.predicted_schedules

      assert {:noreply, socket} =
               LineDiagramLive.handle_info({:predicted_schedules, scope, :loading}, socket)

      assert %AsyncResult{ok?: false, loading: loading, result: nil} =
               socket.assigns.predicted_schedules

      assert loading

      assert {:noreply, socket} =
               LineDiagramLive.handle_info({:predicted_schedules, scope, {:ok, []}}, socket)

      assert %AsyncResult{ok?: true, result: []} = socket.assigns.predicted_schedules
    end

    test "rebuilds vehicle popups when predictions change without refitting the map", %{
      conn: conn,
      route: route,
      vehicle_repo: vehicle_repo,
      predicted_schedules: [predicted_schedule | _]
    } do
      prediction = predicted_schedule.prediction
      scope = %{route_id: route.id, direction_id: 0}

      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          direction_id: 0,
          trip_id: prediction.trip_id,
          stop_id: prediction.platform_stop_id,
          stop_sequence: prediction.stop_sequence,
          status: :stopped,
          bearing: 90
        })

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [vehicle]})

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert vehicle_popup(view, vehicle.id) =~ "Now at"
      assert_push_event(view, "map:fit_bounds", %{})

      send(view.pid, {:predicted_schedules, scope, {:ok, [predicted_schedule]}})
      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

      arrived = %{
        predicted_schedule
        | prediction: %{prediction | arrival_time: prediction.departure_time}
      }

      send(view.pid, {:predicted_schedules, scope, {:ok, [arrived]}})
      assert vehicle_popup(view, vehicle.id) =~ "Now at"

      for reset <- [{:ok, []}, :loading] do
        send(view.pid, {:predicted_schedules, scope, {:ok, [predicted_schedule]}})
        assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

        send(view.pid, {:predicted_schedules, scope, reset})
        assert vehicle_popup(view, vehicle.id) =~ "Now at"
      end

      refute_push_event(view, "map:fit_bounds", %{}, 50)
    end

    test "clears old-direction data and ignores stale snapshots", %{
      conn: conn,
      route: route,
      predicted_schedules: [predicted_schedule | _]
    } do
      outbound = %{route_id: route.id, direction_id: 0}
      inbound = %{outbound | direction_id: 1}
      prediction = predicted_schedule.prediction
      snapshot = [predicted_schedule]

      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          trip_id: prediction.trip_id,
          stop_id: prediction.platform_stop_id,
          stop_sequence: prediction.stop_sequence,
          status: :stopped,
          bearing: 90
        })

      stub(Vehicles.Repo.Mock, :route, fn _, _ -> [vehicle] end)

      stub(Dotcom.PredictedSchedules.Mock, :subscribe, fn
        ^outbound ->
          send(self(), {:predicted_schedules, outbound, {:ok, snapshot}})
          :ok

        ^inbound ->
          :ok
      end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

      view |> element("#direction-filter") |> render_click()
      # Refresh the marker to observe the cleared prediction state.
      send(view.pid, {:vehicles_changed, []})
      assert vehicle_popup(view, vehicle.id) =~ "Now at"

      send(view.pid, {:predicted_schedules, outbound, {:ok, snapshot}})
      assert vehicle_popup(view, vehicle.id) =~ "Now at"

      send(view.pid, {:predicted_schedules, inbound, {:ok, snapshot}})
      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

      send(view.pid, {:predicted_schedules, outbound, :loading})
      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

      send(view.pid, {:predicted_schedules, %{inbound | route_id: "another-route"}, {:ok, []}})
      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"
    end

    test "records and logs subscription failures", %{conn: conn, route: route} do
      expect(Dotcom.PredictedSchedules.Mock, :subscribe, fn _ -> {:error, :unavailable} end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")
          assigns = :sys.get_state(view.pid).socket.assigns

          assert %AsyncResult{ok?: false, failed: :unavailable} = assigns.predicted_schedules
          assert assigns.predicted_schedules_subscription == nil
        end)

      assert log =~ "predicted_schedules_subscription_failed"
      assert log =~ "unavailable"
    end

    test "subscribes to the route and direction after connecting", %{conn: conn, route: route} do
      test_pid = self()
      scope = %{route_id: route.id, direction_id: 0}

      expect(Dotcom.PredictedSchedules.Mock, :subscribe, fn params ->
        send(test_pid, {:subscribed, params})
        :ok
      end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert_receive {:subscribed, ^scope}

      send(view.pid, %Phoenix.Socket.Broadcast{
        topic: Dotcom.PredictedSchedules.topic_name(scope),
        event: "presence_diff",
        payload: %{}
      })

      assert has_element?(view, "#direction-filter")
    end

    test "replaces the subscription when direction changes", %{conn: conn, route: route} do
      test_pid = self()
      outbound = %{route_id: route.id, direction_id: 0}
      inbound = %{outbound | direction_id: 1}

      stub(Dotcom.PredictedSchedules.Mock, :subscribe, fn params ->
        send(test_pid, {:subscribed, params})
        :ok
      end)

      expect(Dotcom.PredictedSchedules.Mock, :unsubscribe, fn params ->
        send(test_pid, {:unsubscribed, params})
        :ok
      end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert_receive {:subscribed, ^outbound}
      view |> element("#direction-filter") |> render_click()
      assert_receive {:unsubscribed, ^outbound}
      assert_receive {:subscribed, ^inbound}
    end
  end

  describe "predicted-schedules feed integration" do
    test "receives every stop from the shared feed and releases it on disconnect", %{
      conn: conn,
      pattern_a: pattern,
      vehicle_repo: vehicle_repo
    } do
      %{route: route, stops: stops, schedules: schedules, predictions: predictions} =
        PredictedScheduleHelper.predicted_schedule_trip_data(route_factory_types: [:bus_route])

      scope = %{route_id: route.id, direction_id: 0}
      pattern = %{pattern | route_id: route.id, stop_ids: Enum.map(stops, & &1.id)}
      [first_prediction | _] = predictions

      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          direction_id: 0,
          trip_id: first_prediction.trip_id,
          stop_id: first_prediction.platform_stop_id,
          stop_sequence: first_prediction.stop_sequence,
          status: :stopped,
          bearing: 90
        })

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [vehicle]})

      stub(Routes.Repo.Mock, :get, fn _ -> route end)
      stub(Routes.Repo.Mock, :by_stop, fn _, _ -> [route] end)
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ -> [pattern] end)
      stub(Stops.Repo.Mock, :by_route, fn _, _ -> stops end)

      expect(Schedules.Repo.Mock, :by_route_ids, fn [route_id], opts ->
        assert route_id == route.id
        assert opts[:direction_id] == 0
        refute Keyword.has_key?(opts, :stop_ids)
        schedules
      end)

      feed_pid = fn -> GenServer.whereis(PredictedSchedulesServer.server_name(scope)) end
      allow(Schedules.Repo.Mock, self(), feed_pid)
      allow(Dotcom.Utils.DateTime.Mock, self(), feed_pid)
      start_supervised!({PredictionsManager, scope})

      expect(Dotcom.PredictedSchedules.Mock, :subscribe, fn ^scope ->
        PredictedSchedules.subscribe(scope)
      end)

      on_exit(fn ->
        case feed_pid.() do
          nil -> :ok
          pid -> GenServer.stop(pid)
        end
      end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert vehicle_popup(view, vehicle.id) =~ "Now at"
      assert 1 = :erlang.trace(view.pid, true, [:receive])

      PredictionsManager.publish(scope, predictions, [{"reset", predictions}])

      expected =
        Enum.zip_with(schedules, predictions, fn schedule, prediction ->
          %PredictedSchedule{schedule: schedule, prediction: prediction}
        end)

      view_pid = view.pid

      assert_receive {:trace, ^view_pid, :receive,
                      {:predicted_schedules, ^scope, {:ok, predicted_schedules}}},
                     1_000

      assert 1 = :erlang.trace(view.pid, false, [:receive])
      assert MapSet.new(predicted_schedules) == MapSet.new(expected)
      assert vehicle_popup(view, vehicle.id) =~ "Waiting to depart"

      assert has_element?(view, "#direction-filter")
      pid = feed_pid.()
      ref = Process.monitor(pid)
      GenServer.stop(view.pid)

      Dotcom.Assertions.wait_until(fn ->
        assert DotcomWeb.Presence.list(PredictedSchedules.topic_name(scope)) == %{}
      end)

      send(pid, :check_subscribers)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end
  end

  describe "stop groups" do
    test "describes less common bus stops", %{conn: conn, route: route, pattern_a: pattern} do
      [common, uncommon_a, uncommon_b | _] = pattern.stop_ids

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops: [
            %GTFSRouteBranching.Segment.BranchStop{
              stop_id: common,
              stop_lane: :left,
              connections: []
            }
          ]
        },
        %GTFSRouteBranching.Segment{
          typical?: false,
          stops:
            Enum.map([uncommon_a, uncommon_b], fn id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, segments} end)

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(view, "[data-test='collapsed-stop-label']", "2 less common stops")

      assert has_element?(
               view,
               "[data-test='collapsed-stop-label']",
               "Only served at certain times of day"
             )

      assert has_element?(
               view,
               "[data-test='collapsed-stop-squiggle'] [data-test='squiggle-connection']"
             )

      assert has_element?(
               view,
               "[data-test='collapsed-stop-label'][style='margin-left: calc(15px + 1.25rem)']"
             )

      summary =
        view
        |> element("[data-test='collapsed-stop-group'] summary")
        |> render()
        |> Floki.parse_fragment!()

      summary_classes = element_classes(summary, "summary")
      assert "flex" in summary_classes
      assert "min-h-[48px]" in summary_classes

      label_classes = element_classes(summary, "[data-test='collapsed-stop-label']")
      refute "self-center" in label_classes

      squiggle_classes = element_classes(summary, "[data-test='collapsed-stop-squiggle']")
      assert "self-stretch" in squiggle_classes
      assert "w-0" in squiggle_classes

      container_classes = element_classes(summary, "[data-test='squiggle']")
      assert Enum.all?(["relative", "flex", "h-full"], &(&1 in container_classes))

      segments =
        put_in(
          segments,
          [Access.at(1), Access.key!(:stops), Access.at(1), Access.key!(:stop_lane)],
          :right
        )

      stub(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, segments} end)

      {:ok, view, _html} =
        live(recycle(conn), "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(
               view,
               "[data-test='collapsed-stop-label'][style='margin-left: calc(35px + 1.25rem)']"
             )
    end

    test "only collapses less-common bus stops when other stops remain visible", %{route: route} do
      common = %GTFSRouteBranching.Segment.BranchStop{stop_id: "common"}
      uncommon = %GTFSRouteBranching.Segment.BranchStop{stop_id: "uncommon"}

      segments = [
        %GTFSRouteBranching.Segment{typical?: true, stops: [common]},
        %GTFSRouteBranching.Segment{typical?: false, stops: [uncommon]}
      ]

      assert [
               {%{typical?: true, stops: [^common]}, 0},
               {%{typical?: false, stops: [^uncommon]}, 1}
             ] =
               DotcomWeb.LineDiagramLive.stop_groups(%{
                 route: route,
                 line_diagram_segments: segments
               })

      assert [{%{typical?: true, stops: [^common, ^uncommon]}, 0}] =
               DotcomWeb.LineDiagramLive.stop_groups(%{
                 route: %{route | id: "CR-Newburyport", type: 2},
                 line_diagram_segments: segments
               })

      assert [{%{typical?: true, stops: [^uncommon]}, 0}] =
               DotcomWeb.LineDiagramLive.stop_groups(%{
                 route: route,
                 line_diagram_segments: [List.last(segments)]
               })

      assert [{%{typical?: true, stops: [^uncommon]}, 0}] =
               DotcomWeb.LineDiagramLive.stop_groups(%{
                 route: %{route | id: "CR-Newburyport", type: 2},
                 line_diagram_segments: [List.last(segments)]
               })
    end
  end

  describe "consolidated Green Line stop groups" do
    setup %{route: route} do
      green = %{route | id: "Green", type: 0}

      patterns =
        for direction <- [0, 1], do: Test.Support.LineDiagramFixtures.green_patterns(direction)

      stops = Test.Support.LineDiagramFixtures.green_stops()
      by_id = Map.new(stops, &{&1.id, &1})

      stop_order =
        ~w(place-mdftf place-balsq place-gilmn place-unsqu place-lech place-gover place-coecl place-prmnl place-symcl place-hsmnl place-kencl place-fenwy place-longw place-river place-smary place-hwsst place-clmnl place-bland place-buest place-lake)

      stub(Routes.Repo.Mock, :get, fn _ -> green end)

      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", opts ->
        Enum.at(patterns, Keyword.fetch!(opts, :direction_id))
      end)

      stub(Stops.Repo.Mock, :get, &Map.get(by_id, &1))

      stub(Stops.Repo.Mock, :by_route, fn _, direction ->
        ids = if direction == 0, do: stop_order, else: Enum.reverse(stop_order)
        Enum.map(ids, &Map.fetch!(by_id, &1))
      end)

      stub(GTFSRouteBranching.Mock, :calculate, &GTFSRouteBranching.calculate/4)

      %{patterns: patterns, stops_by_id: by_id}
    end

    test "keeps five separate branch groups in both directions", %{conn: conn} do
      expected =
        MapSet.new(
          [
            ~w(place-bland place-buest),
            ~w(place-smary place-hwsst),
            ~w(place-fenwy place-longw),
            ~w(place-prmnl place-symcl),
            ~w(place-balsq place-gilmn)
          ],
          &MapSet.new/1
        )

      for direction <- [0, 1] do
        {:ok, view, _html} =
          live(recycle(conn), "/schedules/Green/line_new?direction_id=#{direction}")

        assigns = :sys.get_state(view.pid).socket.assigns
        groups = DotcomWeb.LineDiagramLive.stop_groups(assigns)

        collapsed =
          for {%{typical?: false, stops: stops}, _} <- groups, into: MapSet.new() do
            MapSet.new(stops, & &1.stop_id)
          end

        assert collapsed == expected
      end
    end

    test "keeps branch boundaries visible in both directions", %{conn: conn} do
      boundaries =
        ~w(place-kencl place-coecl place-lech place-lake place-clmnl place-river place-hsmnl place-mdftf)

      for direction <- [0, 1] do
        {:ok, view, _html} =
          live(recycle(conn), "/schedules/Green/line_new?direction_id=#{direction}")

        assigns = :sys.get_state(view.pid).socket.assigns
        groups = DotcomWeb.LineDiagramLive.stop_groups(assigns)

        visible_ids =
          for {%{typical?: true, stops: stops}, _} <- groups,
              stop <- stops,
              into: MapSet.new(),
              do: stop.stop_id

        assert Enum.all?(boundaries, &MapSet.member?(visible_ids, &1))
      end
    end

    test "renders one detail per collapsed branch in both directions", %{conn: conn} do
      for direction <- [0, 1] do
        {:ok, view, _html} =
          live(recycle(conn), "/schedules/Green/line_new?direction_id=#{direction}")

        assigns = :sys.get_state(view.pid).socket.assigns
        groups = DotcomWeb.LineDiagramLive.stop_groups(assigns)

        assert length(groups |> Enum.flat_map(fn {group, _} -> group.stops end)) ==
                 length(Enum.flat_map(assigns.line_diagram_segments, & &1.stops))

        details =
          view
          |> element(".m-schedule-diagram ol")
          |> render()
          |> Floki.parse_fragment!()
          |> Floki.find("details")

        assert length(details) == 5
      end
    end

    test "renders collapsed branch summaries in their branch lanes", %{conn: conn} do
      for direction <- [0, 1] do
        {:ok, view, _html} =
          live(recycle(conn), "/schedules/Green/line_new?direction_id=#{direction}")

        assigns = :sys.get_state(view.pid).socket.assigns
        groups = DotcomWeb.LineDiagramLive.stop_groups(assigns)
        collapsed_groups = for {%{typical?: false, stops: stops}, _} <- groups, do: stops

        details =
          view
          |> render()
          |> Floki.parse_fragment!()
          |> Floki.find("[data-test='collapsed-stop-group']")

        assert length(details) == length(collapsed_groups)
        assert details != []

        for {detail, [first | _] = stops} <- Enum.zip(details, collapsed_groups) do
          assert [_] = Floki.find(detail, "[data-test='squiggle-lines']")

          line_classes = element_classes(detail, "[data-test='squiggle-lines']")
          assert Enum.all?(["line-diagram-svg", "left-0"], &(&1 in line_classes))

          summary_classes = element_classes(detail, "summary")
          assert "flex" in summary_classes

          label_classes = element_classes(detail, "[data-test='collapsed-stop-label']")
          assert "self-center" in label_classes

          expanded_classes = element_classes(detail, "[data-test='expanded-stop-connections']")
          assert "relative" in expanded_classes
          assert "group-open:block" in expanded_classes

          squiggle_classes = element_classes(detail, "[data-test='collapsed-stop-squiggle']")
          assert "self-stretch" in squiggle_classes

          container_classes = element_classes(detail, "[data-test='squiggle']")
          assert Enum.all?(["relative", "flex", "h-full"], &(&1 in container_classes))

          lane_xs = %{left: 15, center: 35, right: 55}

          rightmost_x =
            stops
            |> Enum.flat_map(fn stop ->
              [stop.stop_lane | Enum.flat_map(stop.connections, &[&1.from_lane, &1.to_lane])]
            end)
            |> Enum.map(&Map.fetch!(lane_xs, &1))
            |> Enum.max()

          assert ["margin-left: calc(#{rightmost_x}px + 1.25rem)"] ==
                   Floki.attribute(detail, "[data-test='collapsed-stop-label']", "style")

          lane_x = %{left: "15", center: "35", right: "55"}[first.stop_lane]
          assert [^lane_x] = Floki.attribute(detail, "[data-test='squiggle-connection']", "x1")

          assert detail |> Floki.find("summary") |> Floki.text() |> String.trim() ==
                   "#{length(stops)} stops"
        end
      end
    end

    test "renders passing lanes for collapsed branches", %{conn: conn} do
      for direction <- [0, 1] do
        {:ok, view, _html} =
          live(recycle(conn), "/schedules/Green/line_new?direction_id=#{direction}")

        assigns = :sys.get_state(view.pid).socket.assigns
        groups = DotcomWeb.LineDiagramLive.stop_groups(assigns)
        collapsed_groups = for {%{typical?: false, stops: stops}, _} <- groups, do: stops

        details =
          view
          |> element(".m-schedule-diagram ol")
          |> render()
          |> Floki.parse_fragment!()
          |> Floki.find("details")

        for {detail, [first | _] = stops} <- Enum.zip(details, collapsed_groups) do
          expected_passing_lanes =
            for {lane, x} <- [left: 15, center: 35, right: 55],
                lane != first.stop_lane,
                Enum.any?(first.connections, &(&1.from_lane == lane and &1.from_vpos == :top)),
                Enum.any?(
                  List.last(stops).connections,
                  &(&1.to_lane == lane and &1.to_vpos == :bottom)
                ),
                do: Integer.to_string(x)

          actual_passing_lanes =
            Floki.attribute(detail, "summary line[data-test='extra-connection-left']", "x1")

          assert Enum.sort(actual_passing_lanes) == Enum.sort(expected_passing_lanes)
        end
      end
    end

    test "shows all stops for a selected branch and restores groups for all branches", %{
      conn: conn,
      patterns: patterns
    } do
      [_, _, _, e_pattern] = Enum.at(patterns, 0)

      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=0&variant=#{e_pattern.id}")

      assigns = :sys.get_state(view.pid).socket.assigns
      assert Enum.map(assigns.selected_route_patterns, & &1.id) == [e_pattern.id]

      assert Enum.all?(assigns.stop_groups, fn {group, _} -> group.typical? end)
      refute has_element?(view, ".m-schedule-diagram ol details")
      assert has_element?(view, ~s|#stop_card-place-balsq|)
      assert has_element?(view, ~s|#stop_card-place-prmnl|)

      same_branch_patterns = [e_pattern, %{e_pattern | id: "another-e-pattern"}]

      assert Enum.all?(
               DotcomWeb.LineDiagramLive.stop_groups(%{
                 assigns
                 | selected_route_patterns: same_branch_patterns
               }),
               fn {group, _} -> group.typical? end
             )

      refute has_element?(view, ~s|circle[data-stop-id="place-lake"]|)
      assert has_element?(view, ~s|circle[data-stop-id="place-hsmnl"]|)
      assert has_element?(view, ~s|circle[data-stop-id="place-mdftf"]|)

      [b_pattern | _] = Enum.at(patterns, 0)

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="#{b_pattern.id}"]|)
      |> render_click()

      assert has_element?(view, ~s|circle[data-stop-id="place-lake"]|)
      refute has_element?(view, ~s|circle[data-stop-id="place-hsmnl"]|)

      refute has_element?(view, ".m-schedule-diagram ol details")
      assert has_element?(view, ~s|#stop_card-place-bland|)

      view |> element("#variant-menu-menu li:not([phx-value-option])") |> render_click()

      assert length(
               Floki.find(Floki.parse_document!(render(view)), ".m-schedule-diagram ol details")
             ) == 5
    end

    test "does not collapse a partial branch without both boundaries", %{
      conn: conn,
      patterns: patterns
    } do
      [b_pattern, _, _, e_pattern] = Enum.at(patterns, 0)

      partial = %{
        e_pattern
        | stop_ids: Enum.reject(e_pattern.stop_ids, &(&1 == "platform-place-hsmnl"))
      }

      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", _ -> [b_pattern, partial] end)

      {:ok, view, _html} = live(conn, "/schedules/Green/line_new?direction_id=0")
      groups = :sys.get_state(view.pid).socket.assigns.stop_groups

      collapsed =
        for {%{typical?: false, stops: stops}, _} <- groups, into: MapSet.new() do
          MapSet.new(stops, & &1.stop_id)
        end

      assert collapsed ==
               MapSet.new([
                 MapSet.new(~w(place-balsq place-gilmn)),
                 MapSet.new(~w(place-bland place-buest))
               ])

      assert has_element?(
               view,
               ~s|.m-schedule-diagram ol > div > li circle[data-stop-id="place-prmnl"]|
             )
    end

    test "preserves repeated stop occurrences inside a branch", %{
      conn: conn,
      patterns: patterns,
      stops_by_id: stops_by_id
    } do
      [b_pattern, c_pattern | _] = Enum.at(patterns, 0)

      repeated_stops =
        ~w(place-gover place-coecl place-kencl place-bland place-buest place-bland place-lake)

      b_pattern = %{b_pattern | stop_ids: Enum.map(repeated_stops, &"platform-#{&1}")}
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", _ -> [b_pattern, c_pattern] end)

      stub(Stops.Repo.Mock, :by_route, fn _, _ ->
        (repeated_stops ++ ~w(place-smary place-hwsst place-clmnl))
        |> Enum.uniq()
        |> Enum.map(&Map.fetch!(stops_by_id, &1))
      end)

      {:ok, view, _html} = live(conn, "/schedules/Green/line_new?direction_id=0")
      assigns = :sys.get_state(view.pid).socket.assigns
      assert Map.has_key?(assigns.stop_id_to_segment, {"place-bland", 1})
      assert Map.has_key?(assigns.stop_id_to_segment, {"place-bland", 2})
      assert has_element?(view, ~s|#diagonalHatch-place-bland|)
      assert has_element?(view, ~s|#diagonalHatch-place-bland-occurrence-2|)

      assert Enum.any?(assigns.stop_groups, fn {group, _} ->
               not group.typical? and
                 Enum.map(group.stops, & &1.stop_id) == ~w(place-bland place-buest place-bland)
             end)
    end

    test "keeps named boundaries visible even if a pattern visits one inside another range", %{
      conn: conn,
      patterns: patterns,
      stops_by_id: stops_by_id
    } do
      [b_pattern, c_pattern | _] = Enum.at(patterns, 0)

      stop_ids =
        ~w(place-gover place-coecl place-kencl place-bland place-mdftf place-buest place-lake)

      b_pattern = %{b_pattern | stop_ids: Enum.map(stop_ids, &"platform-#{&1}")}
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", _ -> [b_pattern, c_pattern] end)

      stub(Stops.Repo.Mock, :by_route, fn _, _ ->
        (stop_ids ++ ~w(place-smary place-hwsst place-clmnl))
        |> Enum.uniq()
        |> Enum.map(&Map.fetch!(stops_by_id, &1))
      end)

      {:ok, view, _html} = live(conn, "/schedules/Green/line_new?direction_id=0")
      groups = :sys.get_state(view.pid).socket.assigns.stop_groups

      assert Enum.any?(groups, fn {group, _} ->
               group.typical? and Enum.any?(group.stops, &(&1.stop_id == "place-mdftf"))
             end)

      for stop_id <- ~w(place-bland place-buest) do
        assert Enum.any?(groups, fn {group, _} ->
                 not group.typical? and Enum.any?(group.stops, &(&1.stop_id == stop_id))
               end)
      end
    end

    test "keeps fallback stops visible when branching data is unavailable", %{
      conn: conn,
      patterns: patterns
    } do
      [_, _, _, e_pattern] = Enum.at(patterns, 0)
      stub(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, []} end)

      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=0&variant=#{e_pattern.id}")

      refute has_element?(view, ".m-schedule-diagram ol details")
      assert has_element?(view, ~s|#stop_card-platform-place-balsq|)
      assert has_element?(view, ~s|#stop_card-platform-place-hsmnl|)
    end
  end

  describe "Green Line branch URLs" do
    setup %{route: route, pattern_a: pattern_a, pattern_b: pattern_b} do
      branch = %{route | id: "Green-C", type: 0}
      green = %{branch | id: "Green"}
      inbound = %{pattern_a | id: "current-inbound", route_id: branch.id, canonical: true}
      outbound = %{pattern_b | id: "current-outbound", route_id: branch.id, canonical: true}

      other = %{
        pattern_a
        | id: "other-branch",
          route_id: "Green-B",
          canonical: true,
          headsign: "Other branch"
      }

      stub(Routes.Repo.Mock, :get, fn
        "Green-B" -> %{branch | id: "Green-B"}
        "Green-C" -> branch
        "Green" -> green
      end)

      stub(Routes.Repo.Mock, :green_line, fn -> [branch] end)

      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", opts ->
        case Keyword.fetch!(opts, :direction_id) do
          0 -> [other, outbound]
          1 -> [other, inbound]
        end
      end)

      segments_a = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern_a.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      segments_b = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern_b.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, direction_id, _canon_stop_ids, _system_data ->
          {nil, nil,
           if direction_id == 1 do
             segments_a
           else
             segments_b
           end}
        end
      )

      %{inbound: inbound, outbound: outbound}
    end

    test "redirects to the current branch variant for the requested direction", %{
      conn: conn,
      inbound: inbound
    } do
      conn = get(conn, "/schedules/Green-C/line_new?direction_id=1&variant=old&foo=bar")
      uri = URI.parse(redirected_to(conn))

      assert uri.path == "/schedules/Green/line_new"

      assert URI.decode_query(uri.query) == %{
               "direction_id" => "1",
               "variant" => inbound.id,
               "foo" => "bar"
             }

      {:ok, view, _html} = live(recycle(conn), redirected_to(conn))
      assert label(view) =~ inbound.headsign
      assert stop_names(view) == Enum.map(inbound.stop_ids, &"Stop #{&1}")
    end

    test "uses the other direction's pattern and preserves nested parameters", %{
      conn: conn,
      outbound: outbound
    } do
      conn =
        get(conn, "/schedules/Green-C/line_new?direction_id=0&schedule_direction[direction_id]=1")

      uri = URI.parse(redirected_to(conn))

      assert uri.path == "/schedules/Green/line_new"

      assert Plug.Conn.Query.decode(uri.query) == %{
               "direction_id" => "0",
               "schedule_direction" => %{"direction_id" => "1"},
               "variant" => outbound.id
             }

      {:ok, view, _html} = live(recycle(conn), redirected_to(conn))
      assert label(view) =~ outbound.headsign
      assert stop_names(view) == Enum.map(outbound.stop_ids, &"Stop #{&1}")
    end

    test "includes the resolved direction when none was provided", %{conn: conn} do
      conn = get(conn, "/schedules/Green-C/line_new")
      uri = URI.parse(redirected_to(conn))
      query = URI.decode_query(uri.query)

      assert {query["direction_id"], query["variant"]} in [
               {"0", "current-outbound"},
               {"1", "current-inbound"}
             ]

      assert {:ok, _view, _html} = live(recycle(conn), redirected_to(conn))
    end

    test "keeps the branch page when no canonical pattern is available", %{
      conn: conn,
      inbound: inbound
    } do
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ ->
        [%{inbound | canonical: false}, %{inbound | route_id: "Green-B"}]
      end)

      assert {:ok, _view, _html} = live(conn, "/schedules/Green-C/line_new?direction_id=1")
    end

    test "keeps the same branch selected when changing direction", %{
      conn: conn,
      inbound: inbound,
      outbound: outbound
    } do
      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")

      target = "/schedules/Green/line_new?direction_id=0&variant=#{outbound.id}"
      assert has_element?(view, ~s|#direction-filter[href="#{target}"]|)

      {:ok, direct_view, _html} = live(conn, target)
      assert label(direct_view) =~ outbound.headsign

      view |> element("#direction-filter") |> render_click()
      assert_patch(view, target)
      assert label(view) =~ outbound.headsign
      assert stop_names(view) == Enum.map(outbound.stop_ids, &"Stop #{&1}")

      view |> element("#direction-filter") |> render_click()
      assert_patch(view, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")
      assert label(view) =~ inbound.headsign
      assert stop_names(view) == Enum.map(inbound.stop_ids, &"Stop #{&1}")
    end

    test "shows all branches when the selected branch has no opposite direction pattern", %{
      conn: conn,
      inbound: inbound
    } do
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", opts ->
        other = %{inbound | id: "other", route_id: "Green-B", headsign: "Other branch"}

        case Keyword.fetch!(opts, :direction_id) do
          0 -> [other, %{other | id: "another", route_id: "Green-D"}]
          1 -> [other, inbound]
        end
      end)

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            inbound.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")

      view |> element("#direction-filter") |> render_click()
      assert_patch(view, "/schedules/Green/line_new?direction_id=0")
      assert label(view) =~ "All branches"
    end

    test "keeps all branches selected when changing direction", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/schedules/Green/line_new?direction_id=1")

      view |> element("#direction-filter") |> render_click()
      assert_patch(view, "/schedules/Green/line_new?direction_id=0")
      assert label(view) =~ "All branches"
    end

    test "keeps the branch selected when both directions share a pattern ID", %{
      conn: conn,
      inbound: inbound
    } do
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn "Green", opts ->
        other = %{inbound | id: "other", route_id: "Green-B", headsign: "Other branch"}

        pattern =
          case Keyword.fetch!(opts, :direction_id) do
            0 -> %{inbound | headsign: "Opposite direction"}
            1 -> inbound
          end

        [other, pattern]
      end)

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            inbound.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")

      view |> element("#direction-filter") |> render_click()
      assert_patch(view, "/schedules/Green/line_new?direction_id=0&variant=#{inbound.id}")
      assert label(view) =~ "Opposite direction"
      assert stop_names(view) == Enum.map(inbound.stop_ids, &"Stop #{&1}")
    end

    test "accepts a matching variant when navigating directly to another direction", %{
      conn: conn,
      inbound: inbound,
      outbound: outbound
    } do
      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")

      render_patch(view, "/schedules/Green/line_new?direction_id=0&variant=#{outbound.id}")
      assert label(view) =~ outbound.headsign
      assert stop_names(view) == Enum.map(outbound.stop_ids, &"Stop #{&1}")
    end

    test "updates branch vehicles immediately and keeps receiving updates", %{
      conn: conn,
      inbound: inbound,
      vehicle_repo: vehicle_repo
    } do
      branch_c =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          id: "branch-c-vehicle",
          route_id: "Green-C",
          direction_id: 1,
          latitude: 42.35,
          longitude: -71.06,
          bearing: 90
        })

      branch_b = %{branch_c | id: "branch-b-vehicle", route_id: "Green-B"}
      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [branch_c]})
      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [branch_b]})

      {:ok, view, _html} =
        live(conn, "/schedules/Green/line_new?direction_id=1&variant=#{inbound.id}")

      assert has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-c-vehicle"][phx-hook="MarkerHook"]|
             )

      refute has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-b-vehicle"][phx-hook="MarkerHook"]|
             )

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="other-branch"]|)
      |> render_click()

      assert has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-b-vehicle"][phx-hook="MarkerHook"]|
             )

      refute has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-c-vehicle"][phx-hook="MarkerHook"]|
             )

      assert :ok =
               Vehicles.Repo.sync_send(vehicle_repo, {:update, [%{branch_b | latitude: 42.4}]})

      [config] =
        view
        |> render()
        |> Floki.parse_document!()
        |> Floki.attribute("#new-map-vehicle-branch-b-vehicle", "data-config")

      assert Jason.decode!(config)["lngLat"] == [-71.06, 42.4]

      view |> element("#variant-menu-menu li:not([phx-value-option])") |> render_click()

      assert has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-c-vehicle"][phx-hook="MarkerHook"]|
             )

      assert has_element?(
               view,
               ~s|#new-map-vehicles [id="new-map-vehicle-branch-b-vehicle"][phx-hook="MarkerHook"]|
             )
    end
  end

  describe "repeated stops" do
    test "renders each occurrence with its own segment data", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      [stop_a, stop_b | _] = pattern.stop_ids

      first_a = %GTFSRouteBranching.Segment.BranchStop{
        stop_id: stop_a,
        stop_lane: :left,
        connections: []
      }

      first_b = %GTFSRouteBranching.Segment.BranchStop{
        stop_id: stop_b,
        stop_lane: :center,
        connections: []
      }

      second_a = %GTFSRouteBranching.Segment.BranchStop{
        stop_id: stop_a,
        stop_lane: :right,
        connections: []
      }

      segments = [
        %GTFSRouteBranching.Segment{typical?: true, stops: [first_a, first_b]},
        %GTFSRouteBranching.Segment{typical?: true, stops: [second_a]}
      ]

      stub(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, segments} end)

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(
               view,
               ~s|.stop_list_main_result:nth-child(1) circle[data-stop-id="#{stop_a}"][cx="15"]|
             )

      assert has_element?(
               view,
               ~s|.stop_list_main_result:nth-child(2) circle[data-stop-id="#{stop_b}"][cx="15"]|
             )

      assert has_element?(
               view,
               ~s|.stop_list_main_result:nth-child(3) circle[data-stop-id="#{stop_a}"][cx="35"]|
             )

      stop_id_to_segment = :sys.get_state(view.pid).socket.assigns.stop_id_to_segment
      assert stop_id_to_segment[{stop_a, 1}] == %{first_a | closure_status: :open}
      assert stop_id_to_segment[{stop_b, 1}] == %{first_b | closure_status: :open}
      assert stop_id_to_segment[{stop_a, 2}] == %{second_a | closure_status: :open}
    end

    test "renders repeated stops when there are no segments", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      [stop_a, stop_b | _] = pattern.stop_ids
      pattern = %{pattern | stop_ids: [stop_a, stop_b, stop_a]}
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ -> [pattern] end)

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, []}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert stop_names(view) == ["Stop #{stop_a}", "Stop #{stop_b}", "Stop #{stop_a}"]

      assert view
             |> render()
             |> Floki.parse_document!()
             |> Floki.find(~s|#new-map-stops [phx-hook="MarkerHook"]|)
             |> length() == 2

      refute has_element?(view, ".stop_list_main_result .line-diagram-svg")
    end
  end

  describe "alert updates" do
    test "redraws the diagram when alerts change, but not when they are unchanged", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      [from_stop, to_stop | _] = pattern.stop_ids

      connection = %GTFSRouteBranching.Segment.StickConnection{
        from_stop: from_stop,
        to_stop: to_stop,
        from_lane: :center,
        to_lane: :center,
        from_vpos: :center,
        to_vpos: :bottom
      }

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops: [
            %GTFSRouteBranching.Segment.BranchStop{
              stop_id: from_stop,
              stop_lane: :center,
              connections: [connection]
            },
            %GTFSRouteBranching.Segment.BranchStop{
              stop_id: to_stop,
              stop_lane: :center,
              connections: []
            }
          ]
        }
      ]

      alert =
        Factories.Alerts.Alert.build(:alert, %{
          effect: :shuttle,
          informed_entity:
            Alerts.InformedEntitySet.new([
              %Alerts.InformedEntity{route: route.id, stop: from_stop},
              %Alerts.InformedEntity{route: route.id, stop: to_stop}
            ])
        })
        |> Factories.Alerts.Alert.active_now()

      stub(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ ->
        {nil, nil, segments}
      end)

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")
      marker = fn stop_id, type -> ~s|[data-stop-id="#{stop_id}"][data-marker="#{type}"]| end

      update = fn ->
        send(view.pid, %Phoenix.Socket.Broadcast{
          topic: "alerts",
          event: "alerts_updated",
          payload: []
        })

        render(view)
      end

      assert has_element?(view, marker.(from_stop, "normal"))
      assert has_element?(view, marker.(to_stop, "normal"))

      deny(GTFSRouteBranching.Mock, :calculate, 4)
      update.()

      stub(Alerts.Repo.Mock, :by_route_ids, fn _, _ -> [alert] end)
      expect(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, segments} end)
      update.()
      assert has_element?(view, marker.(from_stop, "shuttle"))
      assert has_element?(view, marker.(to_stop, "normal"))
      assert has_element?(view, ~s|[data-test="segment-connection"][stroke^="url("]|)

      deny(GTFSRouteBranching.Mock, :calculate, 4)
      update.()

      stub(Alerts.Repo.Mock, :by_route_ids, fn _, _ -> [] end)
      expect(GTFSRouteBranching.Mock, :calculate, fn _, _, _, _ -> {nil, nil, segments} end)
      update.()
      assert has_element?(view, marker.(from_stop, "normal"))
      refute has_element?(view, marker.(from_stop, "shuttle"))
      refute has_element?(view, ~s|[data-test="segment-connection"][stroke^="url("]|)
    end
  end

  describe "ferry fare card" do
    test "does not advertise cash on the Hingham–Rowes Wharf route", %{conn: conn, route: route} do
      route = %{route | id: "Boat-F1", type: 4, fare_class: :ferry_fare}
      stub(Routes.Repo.Mock, :get, fn _ -> route end)

      {:ok, view, _html} = live(conn, "/schedules/Boat-F1/line_new")

      assert has_element?(view, ".c-fare-card--ferry", "contactless payment")
      refute has_element?(view, ".c-fare-card--ferry", "cash")
      refute has_element?(view, ".c-fare-card--ferry", "Cash")
    end

    test "qualifies cash acceptance on the combined Hingham and Hull route", %{
      conn: conn,
      route: route
    } do
      route = %{route | id: "Boat-F2H", type: 4, fare_class: :ferry_fare}
      stub(Routes.Repo.Mock, :get, fn _ -> route end)

      {:ok, view, _html} = live(conn, "/schedules/Boat-F2H/line_new")

      assert has_element?(view, ".c-fare-card--ferry .border-b-2", "or cash")

      assert has_element?(
               view,
               ".c-fare-card__note",
               "Cash is not accepted on Hingham–Rowes Wharf boats."
             )
    end
  end

  describe "accessibility and parking icons" do
    test "shows parking when the parent station has parking and child does not", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      stop_id = hd(pattern.stop_ids)

      parent = Factories.Stops.Stop.build(:stop, %{parking_lots: [%Stops.Stop.ParkingLot{}]})

      stub(Stops.Repo.Mock, :by_route, fn _, _ ->
        [parent]
      end)

      stub(Stops.Repo.Mock, :get, fn
        ^stop_id -> Factories.Stops.Stop.build(:stop, %{id: stop_id, parent_id: parent.id})
        id -> Factories.Stops.Stop.build(:stop, %{id: id, name: "Stop #{id}", parking_lots: []})
      end)

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            [parent.id]
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(view, ~s|[data-original-title="Parking available"]|)
    end

    test "shows accessibility for accessible stops", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      stop_id = hd(pattern.stop_ids)

      stub(Stops.Repo.Mock, :get, fn
        ^stop_id ->
          Factories.Stops.Stop.build(:stop, %{id: stop_id, accessibility: ["accessible"]})

        id ->
          Factories.Stops.Stop.build(:stop, %{id: id, name: "Stop #{id}"})
      end)

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            [stop_id]
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(view, ~s|[data-original-title="Accessible"]|)
    end

    test "shows accessibility for bus stops by default", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(view, ~s|[data-original-title="Accessible"]|)
    end

    test "does not assume non-bus stops are accessible", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      stub(Routes.Repo.Mock, :get, fn _ -> %{route | type: 2} end)
      canonical_pattern = %{pattern | canonical: true}
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ -> [canonical_pattern] end)

      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{pattern.id}")

      assert has_element?(view, ".stop_card")
      refute has_element?(view, ~s|[data-original-title="Accessible"]|)
    end
  end

  describe "variant picker interaction" do
    test "uses route stops for the current direction", %{conn: conn, route: route} do
      route_id = route.id
      test_pid = self()

      stub(Stops.Repo.Mock, :by_route, fn ^route_id, direction_id ->
        [Factories.Stops.Stop.build(:stop, %{id: "direction_#{direction_id}"})]
      end)

      stub(GTFSRouteBranching.Mock, :calculate, fn _, direction_id, canon_stop_ids, _ ->
        send(test_pid, {:canonical_stops, direction_id, canon_stop_ids})
        {nil, nil, []}
      end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert_receive {:canonical_stops, 0, ["direction_0"]}

      view |> element("#direction-filter") |> render_click()
      assert_receive {:canonical_stops, 1, ["direction_1"]}
    end

    test "defaults to all variants without a variant param", %{
      conn: conn,
      route: route,
      pattern_a: a,
      pattern_b: b
    } do
      segments = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            a.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        },
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            b.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")

      assert label(view) =~ "All variants"
      expected_stop_names = Enum.uniq(a.stop_ids ++ b.stop_ids) |> Enum.map(&"Stop #{&1}")
      assert stop_names(view) == expected_stop_names
    end

    test "hides the variant picker when there is only one variant", %{
      conn: conn,
      route: route,
      pattern_a: pattern
    } do
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, _ -> [pattern] end)

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      refute has_element?(view, "#variant-menu-button")

      assert has_element?(
               view,
               "[data-test=\"variant-label\"]",
               Routes.Route.direction_destination(route, 0)
             )

      refute has_element?(
               view,
               "[data-test=\"variant-picker\"]",
               Routes.Route.direction_destination(route, 0)
             )
    end

    test "updates variant picker visibility when changing direction", %{
      conn: conn,
      route: route,
      pattern_a: pattern_a,
      pattern_b: pattern_b
    } do
      stub(RoutePatterns.Repo.Mock, :by_route_id, fn _, opts ->
        case Keyword.fetch!(opts, :direction_id) do
          0 -> [pattern_a, pattern_b]
          1 -> [pattern_a]
        end
      end)

      segments_a = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern_a.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      segments_b = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            pattern_b.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, direction_id, _canon_stop_ids, _system_data ->
          {nil, nil,
           if direction_id do
             segments_a
           else
             segments_a ++ segments_b
           end}
        end
      )

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      assert has_element?(view, "#variant-menu-button")

      view |> element("#direction-filter") |> render_click()
      refute has_element?(view, "#variant-menu-button")

      view |> element("#direction-filter") |> render_click()
      assert has_element?(view, "#variant-menu-button")
    end

    test "updates stop list when variant is changed", %{
      conn: conn,
      route: route,
      pattern_a: a,
      pattern_b: b
    } do
      segments_a = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            a.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      segments_all = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            (a.stop_ids ++ b.stop_ids)
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments_all}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")

      initial_stop_names = stop_names(view)

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments_a}
        end
      )

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="#{a.id}"]|)
      |> render_click()

      updated_stop_names = stop_names(view)
      expected_stop_names = Enum.map(a.stop_ids, &"Stop #{&1}")

      assert updated_stop_names != initial_stop_names
      assert updated_stop_names == expected_stop_names
    end
  end

  describe "variant from URL" do
    test "selects the variant from the URL param", %{conn: conn, route: route, pattern_b: b} do
      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{b.id}")

      assert label(view) =~ b.headsign
    end

    test "removes an unknown variant param from the URL", %{conn: conn, route: route} do
      path = "/schedules/#{route.id}/line_new"

      assert {:error, {:live_redirect, %{to: ^path}}} = live(conn, "#{path}?variant=nope")

      {:ok, view, _html} = live(conn, path)

      assert label(view) =~ "All variants"
    end

    test "selecting a variant updates the URL, preserving other params", %{
      conn: conn,
      route: route,
      pattern_a: a
    } do
      path = "/schedules/#{route.id}/line_new"
      {:ok, view, _html} = live(conn, "#{path}?schedule_direction[direction_id]=0")

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="#{a.id}"]|)
      |> render_click()

      query =
        URI.encode_query(%{"schedule_direction[direction_id]" => "0", "variant" => a.id})

      assert_patch(view, "#{path}?#{query}")
      assert label(view) =~ a.headsign

      view
      |> element("#variant-menu-menu li:not([phx-value-option])")
      |> render_click()

      assert_patch(
        view,
        "#{path}?#{URI.encode_query(%{"schedule_direction[direction_id]" => "0"})}"
      )

      assert label(view) =~ "All variants"
    end
  end

  describe "new map" do
    defp new_map_html(view) do
      view |> render() |> Floki.parse_document!()
    end

    defp vehicle_offset(marker) do
      [style] = Floki.attribute(marker, ".m-line-map__vehicle", "style")
      [_, x, y] = Regex.run(~r/translate\(([^ ]+)rem, ([^ ]+)rem\)/, style)
      {String.to_float(x), String.to_float(y)}
    end

    test "renders a marker for each stop with a popup, and fits to them", %{
      conn: conn,
      route: route,
      pattern_a: a
    } do
      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{a.id}")

      stops = view |> new_map_html() |> Floki.find(~s|#new-map-stops [phx-hook="MarkerHook"]|)

      assert length(stops) == length(Enum.uniq(a.stop_ids))

      stop_names_in_popups =
        stops
        |> Enum.map(fn stop ->
          assert %{
                   "mapId" => "new-map",
                   "lngLat" => [_, _],
                   "popup" => %{"html" => popup, "focusAfterOpen" => false, "offset" => 10}
                 } = marker_config(stop)

          popup
          |> Floki.parse_document!()
          |> Floki.find("[data-test=\"stop-name\"]")
          |> Floki.text()
        end)

      assert MapSet.new(stop_names_in_popups) ==
               a.stop_ids
               |> Enum.map(&stop_name_for_id/1)
               |> MapSet.new()

      assert_push_event(view, "map:fit_bounds", %{
        id: "new-map",
        bounds: [[_, _], [_, _]],
        padding: 50,
        maxZoom: 16
      })
    end

    test "re-fits on variant change but not on vehicle updates", %{
      conn: conn,
      route: route,
      pattern_a: a,
      pattern_b: b,
      vehicle_repo: vehicle_repo
    } do
      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          direction_id: 0,
          latitude: 42.35,
          longitude: -71.06,
          bearing: 90
        })

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [vehicle]})

      {:ok, view, _html} =
        live(
          conn,
          "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0&variant=#{a.id}"
        )

      assert_push_event(view, "map:fit_bounds", %{})

      assert :ok =
               Vehicles.Repo.sync_send(vehicle_repo, {
                 :update,
                 [%{vehicle | latitude: 42.4}]
               })

      render(view)
      refute_push_event(view, "map:fit_bounds", %{}, 50)

      view
      |> element(~s|#variant-menu-menu li[phx-value-option="#{b.id}"]|)
      |> render_click()

      assert_push_event(view, "map:fit_bounds", %{id: "new-map"})
    end

    test "renders an outline layer and a route layer sharing one source", %{
      conn: conn,
      route: route
    } do
      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")
      html = new_map_html(view)

      assert [outline] = Floki.attribute(html, "#new-map-lines-outline", "data-geojson")

      assert %{"type" => "FeatureCollection", "features" => features} = Jason.decode!(outline)

      assert Enum.all?(features, &(&1["geometry"]["type"] == "LineString"))

      assert [line] = Floki.attribute(html, "#new-map-lines", "data-config")

      assert %{
               "sourceId" => "new-map-lines-outline-source",
               "paint" => %{"line-color" => line_color}
             } = Jason.decode!(line)

      assert line_color == "##{route.color}"
    end

    test "renders vehicle markers with their bearing", %{conn: conn, route: route} do
      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          latitude: 42.35,
          longitude: -71.06,
          bearing: 90
        })

      stub(Vehicles.Repo.Mock, :route, fn _, _ -> [vehicle] end)

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")

      assert [marker] =
               view |> new_map_html() |> Floki.find(~s|[id="new-map-vehicle-#{vehicle.id}"]|)

      assert %{
               "lngLat" => [-71.06, 42.35],
               "transition" => 1000,
               "popup" => %{"html" => popup, "focusAfterOpen" => false, "offset" => 5}
             } = marker_config(marker)

      assert popup != ""
      assert length(Floki.find(marker, ".m-line-map__vehicle-layer")) == 2
      assert length(Floki.find(marker, ~s|[style="transform: rotate(135deg)"]|)) == 1
      assert length(Floki.find(marker, ".m-line-map__puck path")) == 1
      assert length(Floki.find(marker, ".m-line-map__vehicle-layer svg")) == 2
      {x, y} = vehicle_offset(marker)
      assert_in_delta x, -0.875 * :math.sqrt(2), 0.000001
      assert_in_delta y, 0, 0.000001
    end

    test "updates vehicle markers when a vehicle moves", %{
      conn: conn,
      route: route,
      vehicle_repo: vehicle_repo
    } do
      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          direction_id: 0,
          latitude: 42.35,
          longitude: -71.06,
          bearing: 90
        })

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [vehicle]})

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      updated = %{vehicle | latitude: 42.4, longitude: -71.1, bearing: 180}
      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:update, [updated]})

      render(view)

      assert [marker] =
               view |> new_map_html() |> Floki.find(~s|[id="new-map-vehicle-#{vehicle.id}"]|)

      assert marker_config(marker)["lngLat"] == [-71.1, 42.4]
      assert length(Floki.find(marker, ~s|[style="transform: rotate(225deg)"]|)) == 1
      {x, y} = vehicle_offset(marker)
      assert_in_delta x, 0, 0.000001
      assert_in_delta y, -0.875 * :math.sqrt(2), 0.000001
      [bearing_icon | _] = Floki.find(marker, ".m-line-map__vehicle-layer svg")

      updated = %{updated | bearing: nil}
      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:update, [updated]})

      assert [marker] =
               view |> new_map_html() |> Floki.find(~s|[id="new-map-vehicle-#{vehicle.id}"]|)

      assert marker_config(marker)["lngLat"] == [-71.1, 42.4]
      assert marker_config(marker)["popup"]["offset"] == 15
      [no_bearing_icon | _] = Floki.find(marker, ".m-line-map__vehicle-layer svg")
      refute no_bearing_icon == bearing_icon
      assert length(Floki.find(marker, ".m-line-map__puck circle")) == 1

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:update, [%{updated | bearing: 0}]})

      assert [marker] =
               view |> new_map_html() |> Floki.find(~s|[id="new-map-vehicle-#{vehicle.id}"]|)

      assert length(Floki.find(marker, ~s|[style="transform: rotate(45deg)"]|)) == 1
      assert marker_config(marker)["popup"]["offset"] == 5
    end

    test "switches vehicle subscriptions when the direction changes", %{
      conn: conn,
      route: route,
      vehicle_repo: vehicle_repo
    } do
      route = %{route | id: "direction-test-#{System.unique_integer([:positive])}"}
      stub(Routes.Repo.Mock, :get, fn _ -> route end)

      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          direction_id: 1,
          latitude: 42.35,
          longitude: -71.06,
          bearing: 90
        })

      {:ok, view, _html} =
        live(conn, "/schedules/#{route.id}/line_new?schedule_direction[direction_id]=0")

      view |> element("#direction-filter") |> render_click()
      test_pid = self()

      stub(Vehicles.Repo.Mock, :route, fn route_id, opts ->
        send(test_pid, {:vehicle_snapshot, route_id, opts[:direction_id]})
        Vehicles.Repo.route(route_id, Keyword.put(opts, :name, vehicle_repo))
      end)

      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [vehicle]})
      assert has_element?(view, ~s|[id="new-map-vehicle-#{vehicle.id}"][phx-hook="MarkerHook"]|)
      assert_receive {:vehicle_snapshot, _, 1}

      old_direction_vehicle = %{vehicle | id: "old-direction", direction_id: 0}
      assert :ok = Vehicles.Repo.sync_send(vehicle_repo, {:add, [old_direction_vehicle]})
      _ = render(view)
      refute_receive {:vehicle_snapshot, _, _}, 100
    end

    test "shows a different icon when a vehicle has no bearing", %{
      conn: conn,
      route: route
    } do
      vehicle =
        Factories.Vehicles.Vehicle.build(:vehicle, %{
          route_id: route.id,
          latitude: 42.35,
          longitude: -71.06,
          bearing: nil
        })

      stub(Vehicles.Repo.Mock, :route, fn _, _ -> [vehicle] end)

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new")

      assert [marker] =
               view |> new_map_html() |> Floki.find(~s|[id="new-map-vehicle-#{vehicle.id}"]|)

      assert length(Floki.find(marker, ".m-line-map__vehicle-layer svg")) == 2
      assert length(Floki.find(marker, ".m-line-map__puck circle")) == 1
      assert Floki.find(marker, ~s|[style^="transform: rotate"]|) == []

      assert Floki.attribute(marker, ".m-line-map__vehicle", "style") == [
               "transform: translate(0rem, 0rem)"
             ]
    end
  end

  describe "variant map updates" do
    defp outline_features(html) do
      [data] = Floki.attribute(html, "#new-map-lines-outline", "data-geojson")
      Jason.decode!(data)["features"]
    end

    test "reuses loaded stops when switching variants", %{
      conn: conn,
      route: route,
      pattern_a: a,
      pattern_b: b
    } do
      segments_a = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            a.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      segments_b = [
        %GTFSRouteBranching.Segment{
          typical?: true,
          stops:
            b.stop_ids
            |> Enum.map(fn stop_id ->
              %GTFSRouteBranching.Segment.BranchStop{
                stop_id: stop_id,
                stop_lane: :left,
                connections: []
              }
            end)
        }
      ]

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments_a ++ segments_b}
        end
      )

      {:ok, view, _html} = live(conn, "/schedules/#{route.id}/line_new?variant=#{b.id}")

      expect(Stops.Repo.Mock, :get, 0, fn _ -> flunk("stops should already be loaded") end)

      for pattern <- [a, b, a] do
        segments = [
          %GTFSRouteBranching.Segment{
            typical?: true,
            stops:
              pattern.stop_ids
              |> Enum.map(fn stop_id ->
                %GTFSRouteBranching.Segment.BranchStop{
                  stop_id: stop_id,
                  stop_lane: :left,
                  connections: []
                }
              end)
          }
        ]

        stub(
          GTFSRouteBranching.Mock,
          :calculate,
          fn _route, _direction_id, _canon_stop_ids, _system_data ->
            {nil, nil, segments}
          end
        )

        view
        |> element(~s|#variant-menu-menu li[phx-value-option="#{pattern.id}"]|)
        |> render_click()

        assert has_element?(view, "#variant-menu-button", pattern.headsign)
        expected_stop_names = Enum.uniq(pattern.stop_ids) |> Enum.map(&"Stop #{&1}")
        assert stop_names(view) == expected_stop_names

        html = view |> render() |> Floki.parse_document!()

        assert length(outline_features(html)) == 1

        assert length(Floki.find(html, ~s|#new-map-stops [phx-hook="MarkerHook"]|)) ==
                 length(Enum.uniq(pattern.stop_ids))
      end

      stub(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, segments_a ++ segments_b}
        end
      )

      view
      |> element("#variant-menu-menu li:not([phx-value-option])")
      |> render_click()

      assert has_element?(view, "#variant-menu-button", "All variants")
      assert view |> render() |> Floki.parse_document!() |> outline_features() |> length() == 2
      expected_stop_names = Enum.uniq(a.stop_ids ++ b.stop_ids) |> Enum.map(&"Stop #{&1}")
      assert stop_names(view) == expected_stop_names
    end
  end
end
