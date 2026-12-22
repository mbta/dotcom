defmodule Dotcom.PredictedSchedules.Behaviour do
  @moduledoc """
  Subscription interface for the shared predicted-schedules feed.
  """

  @callback subscribe(map()) :: :ok | {:error, term()}
  @callback unsubscribe(map()) :: :ok
end
