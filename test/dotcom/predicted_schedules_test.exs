defmodule Dotcom.PredictedSchedulesTest do
  use ExUnit.Case

  import Mox

  alias Dotcom.PredictedSchedules
  alias Dotcom.PredictedSchedules.Server
  alias Dotcom.Utils.ServiceDateTime
  alias Test.Support.{PredictedScheduleHelper, PredictionsManager}

  setup [:verify_on_exit!, :set_mox_global]

  setup context do
    stub_with(Dotcom.Utils.DateTime.Mock, Dotcom.Utils.DateTime)

    data =
      PredictedScheduleHelper.predicted_schedule_trip_data(
        stop_count: context[:stop_count] || 1,
        vehicle_stop_index: 0
      )

    %{route: route, stops: [stop | _], schedules: [schedule | _], predictions: [prediction | _]} =
      data

    params =
      case context[:route_wide] do
        true -> %{route_id: route.id, direction_id: 0}
        _ -> %{route_id: route.id, direction_id: 0, stop_id: stop.id}
      end

    service_date = ServiceDateTime.service_date()

    stub(Schedules.Repo.Mock, :by_route_ids, fn [route_id], opts ->
      assert route_id == route.id
      assert opts[:direction_id] == 0

      case params do
        %{stop_id: stop_id} -> assert opts[:stop_ids] == [stop_id]
        _ -> refute Keyword.has_key?(opts, :stop_ids)
      end

      assert opts[:date] == service_date
      data.schedules
    end)

    start_supervised!({PredictionsManager, params})

    on_exit(fn ->
      case GenServer.whereis(Server.server_name(params)) do
        nil -> :ok
        pid -> GenServer.stop(pid)
      end
    end)

    %{
      params: params,
      schedule: schedule,
      prediction: prediction,
      schedules: data.schedules,
      predictions: data.predictions
    }
  end

  describe "subscriptions" do
    @tag route_wide: true, stop_count: 3
    test "route-wide subscriptions fetch every stop without a stop filter", %{
      params: params,
      predictions: predictions,
      schedules: schedules
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, predictions, [{"reset", predictions}])

      assert_receive {:predicted_schedules, ^params, {:ok, predicted_schedules}}

      expected =
        Enum.zip_with(schedules, predictions, fn schedule, prediction ->
          %PredictedSchedule{schedule: schedule, prediction: prediction}
        end)

      assert MapSet.new(predicted_schedules) == MapSet.new(expected)
    end

    test "route-wide and stop-specific subscriptions remain isolated", %{
      params: stop_params,
      schedule: schedule,
      prediction: prediction
    } do
      route_params = Map.delete(stop_params, :stop_id)

      start_supervised!(
        Supervisor.child_spec({PredictionsManager, route_params}, id: :route_source)
      )

      stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> [schedule] end)

      on_exit(fn ->
        case GenServer.whereis(Server.server_name(route_params)) do
          nil -> :ok
          pid -> GenServer.stop(pid)
        end
      end)

      :ok = PredictedSchedules.subscribe(stop_params)
      :ok = PredictedSchedules.subscribe(route_params)
      assert_receive {:predicted_schedules, ^stop_params, :loading}
      assert_receive {:predicted_schedules, ^route_params, :loading}

      PredictionsManager.publish(route_params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^route_params, {:ok, [%{prediction: ^prediction}]}}
      refute_receive {:predicted_schedules, ^stop_params, {:ok, _}}

      updated = %{prediction | status: "Arriving"}
      PredictionsManager.publish(stop_params, [updated], [{"reset", [updated]}])
      assert_receive {:predicted_schedules, ^stop_params, {:ok, [%{prediction: ^updated}]}}
      refute_receive {:predicted_schedules, ^route_params, {:ok, _}}
    end

    @tag route_wide: true
    test "string and integer directions share a worker and canonical snapshots", %{
      params: params,
      prediction: prediction
    } do
      string_params = %{params | direction_id: "0"}
      assert Server.server_name(params) == Server.server_name(string_params)

      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      pid = GenServer.whereis(Server.server_name(params))

      :ok = PredictedSchedules.subscribe(string_params)
      assert_receive {:predicted_schedules, ^params, :loading}
      assert GenServer.whereis(Server.server_name(string_params)) == pid

      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^params, {:ok, _}}
      refute_receive {:predicted_schedules, ^params, {:ok, _}}

      assert :ok = PredictedSchedules.unsubscribe(string_params)
      assert %{} = DotcomWeb.Presence.list(PredictedSchedules.topic_name(params))
    end

    test "publishes the combined list only after predictions load", %{
      params: params,
      schedule: schedule,
      prediction: prediction
    } do
      assert :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])

      assert_receive {:predicted_schedules, ^params,
                      {:ok, [%PredictedSchedule{schedule: ^schedule, prediction: ^prediction}]}}
    end

    test "an empty prediction reset is loaded, not loading", %{
      params: params,
      schedule: schedule
    } do
      assert :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, [], [{"reset", []}])

      assert_receive {:predicted_schedules, ^params,
                      {:ok, [%PredictedSchedule{schedule: ^schedule, prediction: nil}]}}
    end

    test "an empty schedules and predictions response is a loaded empty list", %{params: params} do
      stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> [] end)
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, [], [{"reset", []}])

      assert_receive {:predicted_schedules, ^params, {:ok, []}}
    end

    test "repeated subscriptions do not duplicate updates", %{
      params: params,
      prediction: prediction
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])

      assert_receive {:predicted_schedules, ^params, {:ok, _}}
      refute_receive {:predicted_schedules, ^params, {:ok, _}}
    end

    test "new subscribers get the cached snapshot without rebroadcasting it", %{
      params: params,
      prediction: prediction
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^params, {:ok, predicted_schedules}}

      task =
        Task.async(fn ->
          :ok = PredictedSchedules.subscribe(params)
          assert_receive {:predicted_schedules, ^params, {:ok, ^predicted_schedules}}
          :ok = PredictedSchedules.unsubscribe(params)
        end)

      assert :ok = Task.await(task)
      refute_receive {:predicted_schedules, ^params, _}
    end

    test "stops when unused and releases its upstream subscription", %{params: params} do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      pid = GenServer.whereis(Server.server_name(params))
      ref = Process.monitor(pid)
      upstream_topic = Dotcom.Predictions.Manager.topic_name(params)
      assert %{"predictions" => %{metas: [_]}} = DotcomWeb.Presence.list(upstream_topic)

      assert :ok = PredictedSchedules.unsubscribe(params)
      send(pid, :check_subscribers)

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      assert %{} = DotcomWeb.Presence.list(upstream_topic)
      refute_receive {:predicted_schedules, ^params, _}
    end
  end

  describe "updates" do
    test "applies add, update, remove and reset events", %{
      params: params,
      prediction: prediction,
      schedule: schedule
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}

      PredictionsManager.publish(params, [prediction], [{"add", prediction}])
      assert_receive {:predicted_schedules, ^params, {:ok, [%{prediction: ^prediction}]}}

      updated = %{prediction | status: "Arriving"}
      PredictionsManager.publish(params, [updated], [{"update", updated}])
      assert_receive {:predicted_schedules, ^params, {:ok, [%{prediction: ^updated}]}}

      PredictionsManager.publish(params, [], [{"remove", updated}])

      assert_receive {:predicted_schedules, ^params,
                      {:ok, [%PredictedSchedule{schedule: ^schedule, prediction: nil}]}}

      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^params, {:ok, [%{prediction: ^prediction}]}}
      PredictionsManager.publish(params, [], [{"reset", []}])
      assert_receive {:predicted_schedules, ^params, {:ok, [%{prediction: nil}]}}
    end

    test "reloads schedules on service-date rollover while preserving predictions", %{
      params: params,
      prediction: prediction,
      schedule: schedule
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^params, {:ok, _}}

      next_service_date = ServiceDateTime.service_date() |> Date.add(1)
      new_schedule = %{schedule | time: DateTime.add(schedule.time, 86_400)}

      expect(Schedules.Repo.Mock, :by_route_ids, fn [route_id], opts ->
        assert route_id == params.route_id
        assert opts[:date] == next_service_date
        [new_schedule]
      end)

      params
      |> Server.server_name()
      |> GenServer.whereis()
      |> send({:service_date_rollover, next_service_date})

      assert_receive {:predicted_schedules, ^params,
                      {:ok,
                       [%PredictedSchedule{schedule: ^new_schedule, prediction: ^prediction}]}}
    end

    test "a restarted worker republishes its cached upstream predictions", %{
      params: params,
      prediction: prediction
    } do
      :ok = PredictedSchedules.subscribe(params)
      assert_receive {:predicted_schedules, ^params, :loading}
      PredictionsManager.publish(params, [prediction], [{"reset", [prediction]}])
      assert_receive {:predicted_schedules, ^params, {:ok, _}}

      pid = GenServer.whereis(Server.server_name(params))
      Process.exit(pid, :kill)

      assert_receive {:predicted_schedules, ^params, {:ok, [%{prediction: ^prediction}]}}
    end
  end
end
