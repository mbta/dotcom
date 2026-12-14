defmodule Test.Support.PredictionsManager do
  @moduledoc """
  Runs the predictions manager callbacks without opening an upstream event stream.
  """

  use GenServer

  alias Dotcom.Predictions.Manager
  alias Dotcom.Predictions.Subscription

  def start_link(params) do
    params = Subscription.normalize(params)
    GenServer.start_link(__MODULE__, params, name: {:global, {Manager, params}})
  end

  def publish(params, predictions, events) do
    GenServer.call(
      {:global, {Manager, Subscription.normalize(params)}},
      {:publish, predictions, events}
    )
  end

  @impl true
  def init(params) do
    {:ok, %{topic: Manager.topic_name(params), predictions: :loading}}
  end

  @impl true
  def handle_cast(message, state) do
    Manager.handle_cast(message, state)
  end

  @impl true
  def handle_call({:publish, predictions, events}, _from, state) do
    {:noreply, state} =
      Manager.handle_info(
        {:predictions_update, %{predictions: predictions, events: events}},
        state
      )

    {:reply, :ok, state}
  end
end
