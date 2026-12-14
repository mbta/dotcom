defmodule Dotcom.PredictedSchedules.Server do
  @moduledoc """
  Maintains schedules and streaming predictions and publishes their combined list.
  """

  use GenServer, restart: :transient

  require Logger

  alias Dotcom.PredictedSchedules
  alias Dotcom.Predictions.Manager
  alias Dotcom.Predictions.Subscription
  alias Dotcom.Utils.ServiceDateTime
  alias PredictedSchedule.Collection

  @check_interval_ms 5000
  @schedules_repo Application.compile_env!(:dotcom, :repo_modules)[:schedules]

  def start_link(params) do
    params = Subscription.normalize(params)
    GenServer.start_link(__MODULE__, params, name: server_name(params))
  end

  def server_name(params) do
    {:global, {__MODULE__, Subscription.normalize(params)}}
  end

  @doc """
  Subscribes the caller to future updates, creating a new server if needed. If
  data already exists for the parameters specified, then the server sends a
  snapshot to any new subscribers.
  """
  def subscribe(server) do
    GenServer.cast(server, {:subscribe, self()})
  end

  @impl true
  def init(params) do
    %{route_id: route_id, direction_id: direction_id} = params

    stop_opts =
      case params do
        %{stop_id: stop_id} -> [stop_ids: [stop_id]]
        _ -> []
      end

    schedules_fn = fn date ->
      @schedules_repo.by_route_ids(
        [route_id],
        [direction_id: direction_id, date: date] ++ stop_opts
      )
    end

    {:ok,
     %{
       params: params,
       topic: PredictedSchedules.topic_name(params),
       predictions_loaded?: false,
       predicted_schedules: Collection.new([]),
       schedules_fn: schedules_fn
     }, {:continue, :load_schedules}}
  end

  @impl true
  def handle_continue(:load_schedules, state) do
    :ok = Dotcom.ServiceDateRollover.subscribe()
    :ok = Manager.subscribe(state.params)
    _ = Process.send_after(self(), :check_subscribers, @check_interval_ms)

    {:noreply, update_service_date(state, ServiceDateTime.service_date())}
  end

  @impl true
  def handle_info(:check_subscribers, state) do
    case DotcomWeb.Presence.list(state.topic) do
      %{"predicted_schedules" => %{metas: [_ | _]}} ->
        _ = Process.send_after(self(), :check_subscribers, @check_interval_ms)
        {:noreply, state}

      _ ->
        Logger.debug("No more subscribers for #{state.topic}, closing server.")
        {:stop, :normal, state}
    end
  end

  def handle_info({:predictions_update, %{events: events}}, state) do
    {:noreply,
     state
     |> Map.put(:predictions_loaded?, true)
     |> process_events(events)
     |> broadcast_schedules()}
  end

  def handle_info({:service_date_rollover, new_service_date}, state) do
    {:noreply,
     state
     |> update_service_date(new_service_date)
     |> broadcast_schedules()}
  end

  def handle_info(_, state), do: {:noreply, state}

  @impl true
  def handle_cast({:subscribe, caller_pid}, state) do
    send(caller_pid, snapshot(state))
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    Manager.unsubscribe(state.params)
  end

  defp process_events(state, events) do
    %{
      state
      | predicted_schedules: Enum.reduce(events, state.predicted_schedules, &process_event/2)
    }
  end

  defp process_event({"reset", predictions}, predicted_schedules) do
    reset_predicted_schedules = Collection.clear_predictions(predicted_schedules)

    Enum.reduce(predictions, reset_predicted_schedules, fn prediction, collection ->
      Collection.put_prediction(collection, prediction)
    end)
  end

  defp process_event({event_type, prediction}, predicted_schedules)
       when event_type in ["add", "update"] do
    Collection.put_prediction(predicted_schedules, prediction)
  end

  defp process_event({"remove", prediction}, predicted_schedules) when not is_nil(prediction) do
    Collection.delete_prediction(predicted_schedules, prediction)
  end

  defp process_event(event, predicted_schedules) do
    Logger.debug("unknown event: #{inspect(event)}")
    predicted_schedules
  end

  defp broadcast_schedules(state) do
    :ok = Phoenix.PubSub.broadcast(Dotcom.PubSub, state.topic, snapshot(state))
    state
  end

  defp snapshot(%{predictions_loaded?: true} = state) do
    {:predicted_schedules, state.params, {:ok, Collection.to_list(state.predicted_schedules)}}
  end

  defp snapshot(state), do: {:predicted_schedules, state.params, :loading}

  defp update_service_date(state, new_service_date) do
    new_schedules = state.schedules_fn.(new_service_date)

    %{
      state
      | predicted_schedules: Collection.update_schedules(state.predicted_schedules, new_schedules)
    }
  end
end
