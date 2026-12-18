defmodule Dotcom.UpcomingDepartures.Server do
  @moduledoc """
  Consumes predicted schedules and broadcasts upcoming departures for a route/direction/stop.
  Departures are also refreshed periodically as their display changes with time.
  """

  require Logger

  use GenServer, restart: :transient

  alias Dotcom.PredictedSchedules
  alias Dotcom.Predictions.Subscription

  @refresh_interval_ms 5000
  @routes_repo Application.compile_env!(:dotcom, :repo_modules)[:routes]
  @upcoming_departures_module Application.compile_env!(:dotcom, :upcoming_departures_module)

  def start_link(params) do
    GenServer.start_link(__MODULE__, params, name: server_name(params))
  end

  def server_name(params) do
    {:global, {__MODULE__, params}}
  end

  @impl true
  def init(params) do
    params = Subscription.normalize(params)
    send(self(), :refresh)

    topic = Dotcom.UpcomingDepartures.topic_name(params)
    Logger.debug("Starting server for #{topic}.")

    {:ok,
     %{
       params: params,
       route: nil,
       predicted_schedules: :loading,
       topic: topic
     }, {:continue, :subscribe}}
  end

  @impl true
  def handle_continue(:subscribe, state) do
    route = @routes_repo.get(state.params.route_id)
    :ok = PredictedSchedules.subscribe(state.params)
    {:noreply, %{state | route: route}}
  end

  @impl true
  def handle_info(:refresh, %{topic: topic} = state) do
    case topic_subscriber_count(topic) do
      0 ->
        Logger.debug("No more subscribers for #{topic}, closing server.")

        {:stop, :normal, state}

      count ->
        Logger.debug("Sending departures for #{topic} to #{count} subscribers")

        _ = Process.send_after(self(), :refresh, @refresh_interval_ms)

        {:noreply, state |> broadcast_departures()}
    end
  end

  def handle_info({:predicted_schedules, params, predicted_schedules}, %{params: params} = state) do
    {:noreply,
     state
     |> Map.put(:predicted_schedules, predicted_schedules)
     |> broadcast_departures()}
  end

  def handle_info(_, state), do: {:noreply, state}

  @impl true
  def handle_cast({:subscribe, caller_pid}, state) do
    Logger.debug("subscribing #{inspect(caller_pid)} to #{state.topic}")
    send(caller_pid, {:upcoming_departures, compute_upcoming_departures(state)})
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    :ok = PredictedSchedules.unsubscribe(state.params)
    :ok = DotcomWeb.Endpoint.broadcast(state.topic, "upcoming_departures", :terminated)
  end

  defp broadcast_departures(state) do
    :ok =
      DotcomWeb.Endpoint.broadcast(
        state.topic,
        "upcoming_departures",
        compute_upcoming_departures(state)
      )

    state
  end

  defp compute_upcoming_departures(%{
         predicted_schedules: {:ok, predicted_schedules},
         route: route
       }) do
    @upcoming_departures_module.upcoming_departures(predicted_schedules, %{route: route})
  end

  defp compute_upcoming_departures(_), do: :loading

  defp topic_subscriber_count(topic) do
    case DotcomWeb.Presence.list(topic) do
      %{"upcoming_departures" => %{metas: list}} -> Enum.count(list)
      _other -> 0
    end
  end
end
