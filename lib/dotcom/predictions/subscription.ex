defmodule Dotcom.Predictions.Subscription do
  @moduledoc """
  Canonical route/direction subscription scopes, optionally restricted to a stop.
  """

  @doc """
  Normalizes direction IDs and retains only fields that identify a subscription.
  """
  def normalize(%{direction_id: "0"} = params), do: normalize(%{params | direction_id: 0})
  def normalize(%{direction_id: "1"} = params), do: normalize(%{params | direction_id: 1})

  def normalize(%{route_id: _route_id, direction_id: direction_id} = params)
      when direction_id in [0, 1] do
    Map.take(params, [:route_id, :direction_id, :stop_id])
  end
end
