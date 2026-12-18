defmodule Dotcom.PredictedSchedules do
  @moduledoc """
  Shares realtime predicted schedules for a route and direction, optionally
  restricted to a stop.

  Subscribers receive an initial snapshot and subsequent updates as
  `{:predicted_schedules, params, :loading | {:ok, predicted_schedules}}`.
  Snapshot params use integer direction IDs and only contain subscription fields.
  An empty predictions response is loaded successfully and can still include
  schedules without predictions.
  """

  @behaviour Dotcom.PredictedSchedules.Behaviour

  alias Dotcom.PredictedSchedules.Server
  alias Dotcom.Predictions.Subscription

  @doc """
  Subscribes the calling process and starts a shared worker if needed.
  """
  @spec subscribe(map()) :: :ok | {:error, term()}
  @impl true
  def subscribe(params) do
    params = Subscription.normalize(params)
    topic = topic_name(params)

    with :ok <- subscribe_to_topic(topic),
         {:ok, pid} <- get_or_start_worker(params) do
      Server.subscribe(pid)
    else
      {:error, reason} ->
        :ok = unsubscribe(params)
        {:error, reason}
    end
  end

  @doc """
  Unsubscribes the calling process. Workers stop when no subscribers remain.
  """
  @spec unsubscribe(map()) :: :ok
  @impl true
  def unsubscribe(params) do
    topic = topic_name(params)
    :ok = DotcomWeb.Presence.untrack(self(), topic, "predicted_schedules")
    Phoenix.PubSub.unsubscribe(Dotcom.PubSub, topic)
  end

  @doc """
  Returns the PubSub topic for a route/direction scope, optionally restricted to a stop.
  """
  def topic_name(%{route_id: route_id, direction_id: direction_id, stop_id: stop_id}) do
    "predicted_schedules:#{route_id}:#{direction_id}:#{stop_id}"
  end

  def topic_name(%{route_id: route_id, direction_id: direction_id}) do
    "predicted_schedules:#{route_id}:#{direction_id}"
  end

  defp subscribe_to_topic(topic) do
    case DotcomWeb.Presence.track(self(), topic, "predicted_schedules", %{}) do
      {:ok, _ref} ->
        Phoenix.PubSub.subscribe(Dotcom.PubSub, topic)

      {:error, {:already_tracked, _pid, ^topic, "predicted_schedules"}} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp get_or_start_worker(params) do
    case DynamicSupervisor.start_child(Dotcom.PredictedSchedules.Supervisor, {Server, params}) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      {:error, _reason} = error -> error
    end
  end
end
