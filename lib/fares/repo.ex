defmodule Fares.Repo do
  @moduledoc false

  use Nebulex.Caching.Decorators

  require Logger

  alias Fares.Fare

  @cache Application.compile_env!(:dotcom, :cache)
  @ttl :timer.hours(24)

  @fares Fares.FareInfo.fare_info()

  @ferry_routes_to_fare_names %{
    "Boat-F1" => :commuter_ferry_rowes,
    "Boat-F2H" => :commuter_ferry,
    "Boat-F4" => :ferry_charlestown,
    "Boat-F6" => :ferry_winthrop,
    "Boat-F7" => :ferry_winthrop,
    "Boat-F8" => :ferry_winthrop,
    "Boat-F10" => :ferry_harbor_loop,
    "Boat-EastBoston" => :ferry_east_boston,
    "Boat-Lynn" => :ferry_lynn
  }

  @spec all() :: [Fare.t()]
  @spec all(Keyword.t()) :: [Fare.t()]
  def all do
    @fares
  end

  @decorate cacheable(cache: @cache, on_error: :nothing, opts: [ttl: @ttl])
  def all(opts) when is_list(opts) do
    all() |> filter(opts)
  end

  @doc """
  Filter fares using a keyword list. Returns fares whose struct key/value pairs
  all exactly match the provided key/value pairs. In addition, supports the
  :includes_media keyword, which will match against a fare whose :media list
  includes that media (possibly among other media types).
  """
  @spec filter([Fare.t()], Keyword.t()) :: [Fare.t()]
  def filter(fares, opts) do
    fares
    |> filter_all(Map.new(opts))
  end

  @spec filter_all([Fare.t()], %{}) :: [Fare.t()]
  defp filter_all(fares, opts) do
    {media, opts} = Map.pop(opts, :includes_media)

    Enum.filter(fares, fn fare ->
      (!media || media in fare.media) && match?(^opts, Map.take(fare, Map.keys(opts)))
    end)
  end

  @spec for_fare_class(Routes.Route.gtfs_fare_class(), Keyword.t()) :: [Fare.t()]
  def for_fare_class(fare_class, opts \\ []) do
    opts = Keyword.merge(opts, fare_class_opts(fare_class))

    all(opts)
  end

  @doc """
  Returns the ferry fare for a route, duration, and exact reduction status.

  Rowes Wharf trips use their own fares, but share the commuter ferry's monthly
  pass products.

  Returns an error for unsupported routes, missing fares, or ambiguous products
  rather than selecting an arbitrary fare.
  """
  @spec ferry_fare_for_route(Routes.Route.id_t(), Fare.duration(), Fare.reduced()) ::
          {:ok, Fare.t()} | {:error, :unsupported_route | :fare_not_found | :ambiguous_fare}
  def ferry_fare_for_route(route_id, duration, reduced) do
    case Map.fetch(@ferry_routes_to_fare_names, route_id) do
      {:ok, name} ->
        name = ferry_fare_name(name, duration)
        args = [name: name, duration: duration, reduced: reduced]

        case for_fare_class(:ferry_fare, args) do
          [fare] ->
            {:ok, fare}

          [] ->
            fare_error(:fare_not_found, args)

          [_ | _] ->
            fare_error(:ambiguous_fare, args)
        end

      :error ->
        fare_error(:unsupported_route, route: route_id)
    end
  end

  defp ferry_fare_name(:commuter_ferry_rowes, :month), do: :commuter_ferry
  defp ferry_fare_name(name, _duration), do: name

  defp fare_error(value, args) do
    formatted_args =
      Enum.map_join(args, " ", fn {key, value} -> Enum.join([key, value], "=") end)

    _ =
      Logger.warning(~s(module=Fares.Repo error=#{value} #{formatted_args}))

    {:error, value}
  end

  def fare_class_opts(:free_fare), do: [name: :free_fare]

  def fare_class_opts(:express_bus_fare), do: [name: :express_bus]

  def fare_class_opts(:local_bus_fare), do: [name: :local_bus]

  def fare_class_opts(:rapid_transit_fare), do: [mode: :subway]

  def fare_class_opts(:ferry_fare), do: [mode: :ferry]

  def fare_class_opts(:commuter_rail_fare), do: [mode: :commuter_rail]

  def fare_class_opts(_), do: []
end
