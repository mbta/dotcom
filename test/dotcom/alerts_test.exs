defmodule Dotcom.AlertsTest do
  use ExUnit.Case

  import Dotcom.Alerts
  import Mox

  import Test.Support.Generators.DateTime,
    only: [random_date_time: 0, random_time_range_date_time: 1]

  alias Test.Support.Factories
  alias Dotcom.Utils.ServiceDateTime

  @service_impacting_effects service_impacting_effects() |> Enum.map(fn {effect, _} -> effect end)
  @non_service_effects Alerts.Alert.all_types() -- @service_impacting_effects

  setup :verify_on_exit!

  setup do
    stub(Dotcom.Utils.DateTime.Mock, :now, fn ->
      Dotcom.Utils.DateTime.now()
    end)

    Mox.stub(Dotcom.Alerts.AffectedStops.Mock, :affected_stops, fn _, _ -> [] end)
    Mox.stub(Dotcom.Alerts.EndpointStops.Mock, :endpoint_stops, fn _, _ -> [] end)

    :ok
  end

  describe "affected_stations/1" do
    test "returns a list of stations that are affected by the alert" do
      # Setup
      station = Factories.Stops.Stop.build(:stop, station?: true)
      not_a_station = Factories.Stops.Stop.build(:stop, station?: false)

      expect(Stops.Repo.Mock, :get, fn _ -> station end)
      expect(Stops.Repo.Mock, :get, fn _ -> not_a_station end)

      stops = MapSet.new([station.id, not_a_station.id])

      informed_entity =
        Factories.Alerts.InformedEntitySet.build(:informed_entity_set, stop: stops)

      alert = Factories.Alerts.Alert.build(:alert, informed_entity: informed_entity)

      # Exercise
      result = affected_stations(alert)

      # Verify
      assert [station] == result
    end
  end

  describe "service_impacting_alert?/1" do
    test "returns true if the alert has an effect that is considered service-impacting" do
      # Setup
      {effect, severity} = service_impacting_effects() |> Faker.Util.pick()
      alert = Factories.Alerts.Alert.build(:alert, effect: effect, severity: severity)

      # Exercise/Verify
      assert service_impacting_alert?(alert)
    end

    test "returns false if the alert does not have an effect that is considered service-impacting" do
      # Setup
      alert = Factories.Alerts.Alert.build(:alert, effect: :not_service_impacting)

      # Exercise/Verify
      refute service_impacting_alert?(alert)
    end
  end

  describe "service_impacting_effects/0" do
    test "returns a list of the alert effects as keywords" do
      # Exercise/Verify
      assert Keyword.keyword?(service_impacting_effects())
    end
  end

  describe "in_effect_today?/1" do
    test "returns true when the alert is active now" do
      now = set_current_service_time()

      alert =
        Factories.Alerts.Alert.build(:alert,
          active_period: [{DateTime.add(now, -1, :hour), DateTime.add(now, 1, :hour)}]
        )

      assert in_effect_today?(alert)
    end

    test "returns true when the alert will become active later today" do
      now = set_current_service_time()
      start = DateTime.add(now, 1, :hour)
      stop = ServiceDateTime.end_of_service_day(now)
      alert = Factories.Alerts.Alert.build(:alert, active_period: [{start, stop}])

      refute Dotcom.Alerts.in_effect_now?(alert)
      assert in_effect_today?(alert)
    end

    test "returns false when the alert is only active on another service date" do
      now = set_current_service_time()

      yesterday = DateTime.add(now, -30, :hour)
      tomorrow = DateTime.add(now, 30, :hour)

      yesterday_alert =
        Factories.Alerts.Alert.build(:alert,
          active_period: [{DateTime.add(yesterday, -1, :hour), DateTime.add(yesterday, 1, :hour)}]
        )

      tomorrow_alert =
        Factories.Alerts.Alert.build(:alert,
          active_period: [{DateTime.add(tomorrow, -1, :hour), DateTime.add(tomorrow, 1, :hour)}]
        )

      refute in_effect_today?(yesterday_alert)
      refute in_effect_today?(tomorrow_alert)
    end

    test "returns false when the alert has no active periods" do
      alert = Factories.Alerts.Alert.build(:alert, active_period: [])

      refute in_effect_today?(alert)
    end
  end

  describe "sort_by_start_time_sorter/2" do
    test "sorts the alerts by the start time of the first active period" do
      # Setup
      earlier = random_date_time()
      later = random_time_range_date_time({earlier, nil})

      earlier_alert = Factories.Alerts.Alert.build(:alert, active_period: [{earlier, nil}])
      later_alert = Factories.Alerts.Alert.build(:alert, active_period: [{later, nil}])

      alerts = [later_alert, earlier_alert]

      # Exercise
      sorted_alerts = Enum.sort(alerts, &sort_by_start_time_sorter/2)

      # Verify
      assert [earlier_alert, later_alert] == sorted_alerts
    end

    test "works with an empty active period" do
      # Setup
      alert = Factories.Alerts.Alert.build(:alert, active_period: [])
      other_alert = Factories.Alerts.Alert.build(:alert)

      alerts = [alert, other_alert]

      # Exercise
      sorted_alerts = Enum.sort(alerts, &sort_by_start_time_sorter/2)

      # Verify
      assert [other_alert, alert] == sorted_alerts
    end
  end

  describe "sort_by_station_sorter/2" do
    test "sorts by any stations" do
      # Setup
      a_station = Factories.Stops.Stop.build(:stop, station?: true, name: "A")
      b_station = Factories.Stops.Stop.build(:stop, station?: true, name: "B")

      stub(Stops.Repo.Mock, :get, fn id ->
        case id do
          "A" -> a_station
          "B" -> b_station
        end
      end)

      a_stop = MapSet.new(["A"])
      b_stop = MapSet.new(["B"])
      a_b_stops = MapSet.new(["A", "B"])

      a_informed_entity =
        Factories.Alerts.InformedEntitySet.build(:informed_entity_set, stop: a_stop)

      b_informed_entity =
        Factories.Alerts.InformedEntitySet.build(:informed_entity_set, stop: b_stop)

      c_informed_entity =
        Factories.Alerts.InformedEntitySet.build(:informed_entity_set, stop: a_b_stops)

      a_alert = Factories.Alerts.Alert.build(:alert, informed_entity: a_informed_entity)
      b_alert = Factories.Alerts.Alert.build(:alert, informed_entity: b_informed_entity)
      c_alert = Factories.Alerts.Alert.build(:alert, informed_entity: c_informed_entity)

      alerts = [c_alert, b_alert, a_alert]

      # Exercise
      sorted_alerts = Enum.sort(alerts, &sort_by_station_sorter/2)

      # Verify
      assert [a_alert, b_alert, c_alert] == sorted_alerts
    end
  end

  describe "subway_alert_groups/0" do
    setup do
      stub(Alerts.Repo.Mock, :banner, fn -> nil end)

      :ok
    end

    test "groups alerts under their routes" do
      [route_1, route_2] = Factories.Routes.Route.build_list(2, :route)

      alerts_1 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_1.id, route_type: route_1.type}
        )

      alerts_2 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_2.id, route_type: route_2.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ ->
        (alerts_1 ++ alerts_2) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] -> [route_1, route_2] end)

      groups = subway_alert_groups()

      {^route_1, alert_group_1} = groups |> Enum.find(fn {route, _} -> route == route_1 end)
      assert MapSet.new(alert_group_1) == MapSet.new(alerts_1)

      {^route_2, alert_group_2} = groups |> Enum.find(fn {route, _} -> route == route_2 end)
      assert MapSet.new(alert_group_2) == MapSet.new(alerts_2)
    end

    test "does not include alerts of non-subway types" do
      [subway_route, non_subway_route] = Factories.Routes.Route.build_list(2, :route)

      alerts_1 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: subway_route.id, route_type: subway_route.type}
        )

      alerts_2 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: non_subway_route.id, route_type: non_subway_route.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ ->
        (alerts_1 ++ alerts_2) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] -> [subway_route] end)

      refute subway_alert_groups() |> Enum.any?(fn {route, _} -> route == non_subway_route end)
    end

    test "does not include empty alert groups" do
      [route_with_alerts, route_without_alerts] = Factories.Routes.Route.build_list(2, :route)

      alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_with_alerts.id, route_type: route_with_alerts.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ -> alerts end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] ->
        [route_with_alerts, route_without_alerts]
      end)

      refute subway_alert_groups()
             |> Enum.any?(fn {route, _} -> route == route_without_alerts end)
    end

    test "does not include an alert if that alert is also the banner alert" do
      route = Factories.Routes.Route.build(:route)

      [banner_alert | non_banner_alerts] =
        alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ -> alerts end)

      expect(Alerts.Repo.Mock, :banner, fn ->
        Factories.Alerts.Banner.build(:banner, id: banner_alert.id)
      end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] ->
        [route]
      end)

      {^route, alert_group} =
        subway_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(non_banner_alerts)
    end

    test "does not include service-impacting alerts" do
      route = Factories.Routes.Route.build(:route)

      non_service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@service_impacting_effects),
          severity: 3,
          informed_entity: %{route: route.id, route_type: route.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ ->
        (service_alerts ++ non_service_alerts) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] -> [route] end)

      {^route, alert_group} =
        subway_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(non_service_alerts)
    end

    test "does not include service-impacting alerts even if they're in the future" do
      route = Factories.Routes.Route.build(:route)

      non_service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@service_impacting_effects),
          severity: 3,
          informed_entity: %{route: route.id, route_type: route.type}
        )
        |> Enum.map(&Factories.Alerts.Alert.active_upcoming/1)

      expect(Alerts.Repo.Mock, :by_route_types, fn [0, 1], _ ->
        (service_alerts ++ non_service_alerts) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn [0, 1] -> [route] end)

      {^route, alert_group} =
        subway_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(non_service_alerts)
    end
  end

  describe "subheading_data" do
    test "returns affected_stops subheading data for station closure" do
      # Setup
      alerts = [Factories.Alerts.Alert.build(:alert_for_route)]
      route_ids = [Faker.App.name()]

      # Exercise
      result =
        subheading_data(status: :station_closure, alerts: alerts, route_ids: route_ids)

      # Verify
      assert match?({:affected_stops, _}, result)
    end

    test "returns delay subheading data for delay status" do
      # Setup
      alerts = [Factories.Alerts.Alert.build(:alert_for_route)]

      # Exercise
      result = subheading_data(status: :delay, alerts: alerts, route_ids: [])

      # Verify
      assert result == {:delay}
    end

    test "returns endpoint_stops subheading data for service_change, shuttle, single_tracking, and suspension with route_ids" do
      # Setup
      alerts = [Factories.Alerts.Alert.build(:alert_for_route)]
      endpoint_statuses = [:service_change, :shuttle, :single_tracking, :suspension]
      route_ids = [Faker.App.name()]
      status = Faker.Util.pick(endpoint_statuses)

      # Exercise
      result = subheading_data(status: status, alerts: alerts, route_ids: route_ids)

      # Verify
      assert match?({:endpoint_stops, _}, result)
    end

    test "returns nil for statuses that don't have associated subheading text" do
      # Setup
      non_subheading_statuses =
        @service_impacting_effects --
          [:station_closure, :delay, :service_change, :shuttle, :single_tracking, :suspension]

      status = Faker.Util.pick(non_subheading_statuses)
      alerts = [Factories.Alerts.Alert.build(:alert_for_route)]
      route_ids = [Faker.App.name()]

      # Exercise
      result = subheading_data(status: status, alerts: alerts, route_ids: route_ids)

      # Verify
      assert result == nil
    end
  end

  describe "commuter_rail_alert_groups/0" do
    setup do
      stub(Alerts.Repo.Mock, :banner, fn -> nil end)

      :ok
    end

    test "groups alerts under their routes" do
      [route_1, route_2] = Factories.Routes.Route.build_list(2, :route)

      alerts_1 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_1.id, route_type: route_1.type}
        )

      alerts_2 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_2.id, route_type: route_2.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ ->
        (alerts_1 ++ alerts_2) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn 2 -> [route_1, route_2] end)

      groups = commuter_rail_alert_groups()

      {^route_1, alert_group_1} = groups |> Enum.find(fn {route, _} -> route == route_1 end)
      assert MapSet.new(alert_group_1) == MapSet.new(alerts_1)

      {^route_2, alert_group_2} = groups |> Enum.find(fn {route, _} -> route == route_2 end)
      assert MapSet.new(alert_group_2) == MapSet.new(alerts_2)
    end

    test "does not include alerts of non-commuter-rail types" do
      [commuter_rail_route, non_commuter_rail_route] =
        Factories.Routes.Route.build_list(2, :route)

      alerts_1 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: commuter_rail_route.id, route_type: commuter_rail_route.type}
        )

      alerts_2 =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{
            route: non_commuter_rail_route.id,
            route_type: non_commuter_rail_route.type
          }
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ ->
        (alerts_1 ++ alerts_2) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn 2 -> [commuter_rail_route] end)

      refute commuter_rail_alert_groups()
             |> Enum.any?(fn {route, _} -> route == non_commuter_rail_route end)
    end

    test "does not include empty alert groups" do
      [route_with_alerts, route_without_alerts] = Factories.Routes.Route.build_list(2, :route)

      alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route_with_alerts.id, route_type: route_with_alerts.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ -> alerts end)

      expect(Routes.Repo.Mock, :by_type, fn 2 ->
        [route_with_alerts, route_without_alerts]
      end)

      refute commuter_rail_alert_groups()
             |> Enum.any?(fn {route, _} -> route == route_without_alerts end)
    end

    test "does not include an alert if that alert is also the banner alert" do
      route = Factories.Routes.Route.build(:route)

      [banner_alert | non_banner_alerts] =
        alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ -> alerts end)

      expect(Alerts.Repo.Mock, :banner, fn ->
        Factories.Alerts.Banner.build(:banner, id: banner_alert.id)
      end)

      expect(Routes.Repo.Mock, :by_type, fn 2 ->
        [route]
      end)

      {^route, alert_group} =
        commuter_rail_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(non_banner_alerts),
             "lists of alerts do not match, do we have an id collision?\n #{alerts |> Enum.map(& &1.id) |> List.to_string()}"
    end

    test "does not include currently-active service-impacting alerts" do
      route = Factories.Routes.Route.build(:route)

      non_service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@service_impacting_effects),
          severity: 3,
          informed_entity: %{route: route.id, route_type: route.type}
        )
        |> Enum.map(&Factories.Alerts.Alert.active_now/1)

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ ->
        (service_alerts ++ non_service_alerts) |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn 2 -> [route] end)

      {^route, alert_group} =
        commuter_rail_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(non_service_alerts)
    end

    test "includes service-impacting alerts if they're in the future" do
      route = Factories.Routes.Route.build(:route)

      non_service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@non_service_effects),
          informed_entity: %{route: route.id, route_type: route.type}
        )

      service_alerts =
        Factories.Alerts.Alert.build_list(5, :alert_for_informed_entity,
          effect: Faker.Util.pick(@service_impacting_effects),
          severity: 3,
          informed_entity: %{route: route.id, route_type: route.type}
        )
        |> Enum.map(&Factories.Alerts.Alert.active_upcoming/1)

      all_alerts = service_alerts ++ non_service_alerts

      expect(Alerts.Repo.Mock, :by_route_types, fn [2], _ ->
        all_alerts |> Enum.shuffle()
      end)

      expect(Routes.Repo.Mock, :by_type, fn 2 -> [route] end)

      {^route, alert_group} =
        commuter_rail_alert_groups() |> Enum.find(fn {r, _} -> r == route end)

      assert MapSet.new(alert_group) == MapSet.new(all_alerts)
    end
  end

  test "systemwide_mode_alert?/2" do
    mode = Faker.Util.pick(~w(subway commuter_rail bus ferry)a)
    route_type = Routes.Route.types_for_mode(mode) |> Faker.Util.pick()

    alert_with_route =
      Factories.Alerts.Alert.build(:alert_for_informed_entity,
        informed_entity: %{route_type: route_type}
      )

    refute systemwide_mode_alert?(alert_with_route, mode)

    alert_without_route =
      Factories.Alerts.Alert.build(:alert_for_informed_entity,
        informed_entity: %{route: nil, route_type: route_type}
      )

    assert systemwide_mode_alert?(alert_without_route, mode)
  end

  describe "routes_with_high_priority_alerts_by_mode/1" do
    setup do
      {:ok, %{alerts: Factories.Alerts.Alert.build_list(50, :alert)}}
    end

    test "builds list of routes by mode", %{alerts: alerts} do
      stub(Routes.Repo.Mock, :get, fn _ -> Factories.Routes.Route.build(:route) end)

      for {mode, routes} <- routes_with_high_priority_alerts_by_mode(alerts) do
        # valid mode
        assert Routes.Route.types_for_mode(mode)

        if routes != [] do
          assert [%Routes.Route{} | _] = routes
        end
      end
    end

    test "doesn't error if nil routes", %{alerts: alerts} do
      stub(Routes.Repo.Mock, :get, fn _ -> nil end)

      assert routes_with_high_priority_alerts_by_mode(alerts) == [
               subway: [],
               bus: [],
               commuter_rail: [],
               ferry: []
             ]
    end
  end

  describe "stops_with_access_alerts_by_effect/1" do
    setup do
      {:ok, %{alerts: Factories.Alerts.Alert.build_list(50, :alert)}}
    end

    test "builds list of stops by accessibility effect", %{alerts: alerts} do
      stub(Stops.Repo.Mock, :get_parent, fn _ -> Factories.Stops.Stop.build(:stop) end)

      stops_by_effect = stops_with_access_alerts_by_effect(alerts)

      for {effect, stops} <- stops_by_effect do
        assert effect in Alerts.Accessibility.effect_types()

        if stops != [] do
          assert [%Stops.Stop{} | _] = stops
        end
      end
    end

    test "doesn't error if nil stops", %{alerts: alerts} do
      stub(Stops.Repo.Mock, :get_parent, fn _ -> nil end)

      stops_by_effect = stops_with_access_alerts_by_effect(alerts)
      assert stops_by_effect == [elevator_closure: [], escalator_closure: [], access_issue: []]
    end
  end

  defp set_current_service_time do
    now =
      ServiceDateTime.beginning_of_service_day()
      |> DateTime.add(9, :hour)

    stub(Dotcom.Utils.DateTime.Mock, :now, fn -> now end)
    now
  end
end
