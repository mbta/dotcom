defmodule Dotcom.UpcomingDepartures.ServerTest do
  use ExUnit.Case

  import Mox

  alias Dotcom.UpcomingDepartures.Server
  alias Test.Support.{Factories, PredictionsManager}

  setup [:verify_on_exit!, :set_mox_global]

  setup do
    stub_with(Dotcom.Utils.DateTime.Mock, Dotcom.Utils.DateTime)
    stub(Routes.Repo.Mock, :get, fn id -> Factories.Routes.Route.build(:route, id: id) end)
    stub(Stops.Repo.Mock, :get, fn id -> Factories.Stops.Stop.build(:stop, id: id) end)
    stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> [] end)
    stub(Predictions.Repo.Mock, :all, fn _ -> [] end)
    stub(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ -> :service_ended end)

    n = System.unique_integer([:positive])
    topic = "departures:route-#{n}:0:stop-#{n}"

    params = %{
      route_id: "route-#{n}",
      direction_id: 0,
      stop_id: "stop-#{n}"
    }

    start_supervised!({PredictionsManager, params})

    {:ok, state, {:continue, :subscribe}} = Server.init(params)
    {:noreply, state} = Server.handle_continue(:subscribe, state)
    assert_receive {:predicted_schedules, ^params, :loading}

    on_exit(fn ->
      case GenServer.whereis(Dotcom.PredictedSchedules.Server.server_name(params)) do
        nil -> :ok
        pid -> GenServer.stop(pid)
      end
    end)

    %{params: params, topic: topic, state: state}
  end

  describe "start_link/1" do
    @tag :flaky
    test "starts the server process successfully", %{params: params} do
      {:ok, pid} = Server.start_link(params)
      assert Process.alive?(pid)
    end

    @tag :flaky
    test "registers the server globally under the topic name", %{params: params} do
      {:ok, pid} = Server.start_link(params)
      assert GenServer.whereis({:global, {Server, params}}) == pid
    end

    @tag :flaky
    test "returns {:error, {:already_started, pid}} when started twice with the same topic",
         %{params: params} do
      {:ok, pid} = Server.start_link(params)
      assert {:error, {:already_started, ^pid}} = Server.start_link(params)
    end
  end

  describe "init/1" do
    test "returns :ok tuple", %{params: params} do
      assert {:ok, _state, {:continue, :subscribe}} = Server.init(params)
    end

    test "stores the topic in state", %{params: params} do
      {:ok, state, {:continue, :subscribe}} = Server.init(params)
      assert state.topic == Dotcom.UpcomingDepartures.topic_name(params)
    end

    test "queues a :refresh message to trigger the initial broadcast", %{params: params} do
      _ = Server.init(params)
      assert_receive :refresh
    end
  end

  defp subscribe_and_track(topic) do
    DotcomWeb.Endpoint.subscribe(topic)
    DotcomWeb.Presence.track(self(), topic, "upcoming_departures", %{})

    on_exit(fn ->
      for pid <- DotcomWeb.Presence.fetchers_pids() do
        ref = Process.monitor(pid)
        assert_receive {:DOWN, ^ref, _, _, _}, 1000
      end
    end)
  end

  describe "handle_info/2 - :refresh" do
    test "broadcasts upcoming departures to the PubSub topic only after predictions have been updated",
         %{state: state, params: params} do
      topic = state.topic
      subscribe_and_track(topic)

      fake_departures = [:departure_a, :departure_b]

      stub(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn _, _ ->
        fake_departures
      end)

      assert_receive :refresh
      assert {:noreply, ^state} = Server.handle_info(:refresh, state)

      refute_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: ^fake_departures,
        topic: ^topic
      }

      assert {:noreply, _} =
               Server.handle_info({:predicted_schedules, params, {:ok, []}}, state)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: ^fake_departures,
        topic: ^topic
      }
    end

    test "broadcasts again each time :refresh is sent to the live process", %{
      params: params,
      topic: topic
    } do
      subscribe_and_track(topic)
      {:ok, pid} = Server.start_link(params)
      # Drain the automatic initial :refresh broadcast from init/1.
      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: _,
        topic: ^topic
      }

      send(pid, :refresh)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: _,
        topic: ^topic
      }
    end
  end

  describe "handle_cast/2 - :subscribe" do
    test "sends upcoming departures directly to the specified pid", %{state: state} do
      fake_result = :service_ended
      Server.handle_cast({:subscribe, self()}, Map.put(state, :predicted_schedules, {:ok, []}))

      assert_receive {:upcoming_departures, ^fake_result}
    end

    test "does not publish to PubSub – only sends to the target pid", %{
      topic: topic,
      state: state
    } do
      subscribe_and_track(topic)
      other_pid = spawn(fn -> Process.sleep(:infinity) end)

      Server.handle_cast({:subscribe, other_pid}, state)

      # Test process is subscribed but should NOT receive this particular broadcast.
      refute_receive {:upcoming_departures, _}
    end

    test "does not crash a live server process", %{params: params, topic: topic} do
      subscribe_and_track(topic)
      {:ok, pid} = Server.start_link(params)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: _,
        topic: ^topic
      }

      GenServer.cast(pid, {:subscribe, self()})
      assert_receive {:upcoming_departures, _}

      assert Process.alive?(pid)
    end
  end

  describe "terminate/2" do
    test "broadcasts :terminated to the PubSub topic", %{topic: topic, state: state} do
      subscribe_and_track(topic)

      Server.terminate(:normal, state)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :terminated,
        topic: ^topic
      }
    end

    test "broadcasts :terminated and releases the feed subscription when stopped normally", %{
      params: params,
      topic: topic
    } do
      subscribe_and_track(topic)
      {:ok, pid} = Server.start_link(params)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: payload,
        topic: ^topic
      }

      assert payload != :terminated

      feed_topic = Dotcom.PredictedSchedules.topic_name(params)
      assert %{"predicted_schedules" => %{metas: [_, _]}} = DotcomWeb.Presence.list(feed_topic)

      GenServer.stop(pid, :normal)

      assert %{"predicted_schedules" => %{metas: [_]}} = DotcomWeb.Presence.list(feed_topic)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :terminated,
        topic: ^topic
      }
    end

    test "broadcasts :terminated regardless of the stop reason", %{topic: topic, state: state} do
      subscribe_and_track(topic)

      Server.terminate(:shutdown, state)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :terminated,
        topic: ^topic
      }
    end
  end

  describe "predicted schedules" do
    test "accepts canonical snapshots when departures use a string direction", %{
      params: params,
      topic: topic
    } do
      subscribe_and_track(topic)
      start_supervised!({Server, %{params | direction_id: "0"}})

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :loading,
        topic: ^topic
      }

      PredictionsManager.publish(params, [], [{"reset", []}])

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :service_ended,
        topic: ^topic
      }
    end

    test "computes departures from feed snapshots and recomputes them on refresh", %{
      params: params,
      topic: topic
    } do
      schedule = Factories.Schedules.Schedule.build(:schedule, stop_sequence: 1)
      predicted_schedules = [%PredictedSchedule{schedule: schedule, prediction: nil}]
      stub(Schedules.Repo.Mock, :by_route_ids, fn _, _ -> [schedule] end)

      # The setup subscription already loaded the schedules; refresh them through the feed.
      feed_pid = GenServer.whereis(Dotcom.PredictedSchedules.Server.server_name(params))
      send(feed_pid, {:service_date_rollover, Dotcom.Utils.ServiceDateTime.service_date()})
      _ = :sys.get_state(feed_pid)

      subscribe_and_track(topic)
      pid = start_supervised!({Server, params})

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: :loading,
        topic: ^topic
      }

      expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn received, %{route: route} ->
        assert received == predicted_schedules
        assert route.id == params.route_id
        [:first_departure]
      end)

      PredictionsManager.publish(params, [], [{"reset", []}])

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: [:first_departure],
        topic: ^topic
      }

      expect(Dotcom.UpcomingDepartures.Mock, :upcoming_departures, fn ^predicted_schedules, _ ->
        [:refreshed_departure]
      end)

      send(pid, :refresh)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "upcoming_departures",
        payload: [:refreshed_departure],
        topic: ^topic
      }
    end
  end

  test "gets restarted if it crashes", %{params: params, topic: topic} do
    subscribe_and_track(topic)

    {:ok, pid} = start_supervised({Server, params})
    assert ^pid = GenServer.whereis({:global, {Server, params}})
    Process.exit(pid, :kill)
    # need some time for it to restart
    Dotcom.Assertions.wait_until(fn ->
      new_pid = GenServer.whereis({:global, {Server, params}})
      assert new_pid
      assert new_pid !== pid
    end)

    refute_receive %Phoenix.Socket.Broadcast{
      event: "upcoming_departures",
      payload: :terminated,
      topic: ^topic
    }
  end

  describe "Dotcom.UpcomingDepartures integration" do
    test "subscribe/1 and unsubscribe/1 correctly track and untrack presence", %{
      params: params,
      topic: topic
    } do
      # Subscribe
      assert :ok = Dotcom.UpcomingDepartures.subscribe(params)

      # Assert process is tracked in Presence
      assert %{"upcoming_departures" => %{metas: [%{}]}} = DotcomWeb.Presence.list(topic)

      # Unsubscribe
      assert :ok = Dotcom.UpcomingDepartures.unsubscribe(params)

      # Assert process is no longer tracked in Presence
      assert %{} = DotcomWeb.Presence.list(topic)
    end
  end
end
