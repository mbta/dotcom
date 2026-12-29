defmodule Test.Support.LineDiagramFixtures do
  @moduledoc false

  alias Test.Support.Factories

  def green_patterns(direction_id) do
    shared = ~w(place-gover place-coecl)

    branches = [
      {"Green-B", shared ++ ~w(place-kencl place-bland place-buest place-lake)},
      {"Green-C", shared ++ ~w(place-kencl place-smary place-hwsst place-clmnl)},
      {"Green-D",
       ~w(place-unsqu place-lech) ++
         shared ++ ~w(place-kencl place-fenwy place-longw place-river)},
      {"Green-E",
       ~w(place-mdftf place-balsq place-gilmn place-lech) ++
         shared ++ ~w(place-prmnl place-symcl place-hsmnl)}
    ]

    Enum.map(branches, fn {branch, stop_ids} ->
      stop_ids = if direction_id == 0, do: stop_ids, else: Enum.reverse(stop_ids)

      Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
        id: "#{branch}-#{direction_id}",
        route_id: branch,
        direction_id: direction_id,
        canonical: true,
        typicality: 1,
        representative_trip_id: "trip-#{branch}-#{direction_id}",
        representative_trip_polyline: Polyline.encode([{-71.06, 42.35}, {-71.07, 42.36}]),
        stop_ids: Enum.map(stop_ids, &"platform-#{&1}")
      })
    end)
  end

  def green_stops do
    stop_ids =
      green_patterns(0)
      |> Enum.flat_map(& &1.stop_ids)
      |> Enum.uniq()

    Enum.flat_map(stop_ids, fn "platform-" <> parent_id = id ->
      [
        Factories.Stops.Stop.build(:stop, %{
          id: id,
          parent_id: parent_id,
          name: "Stop #{id}"
        }),
        Factories.Stops.Stop.build(:stop, %{
          id: parent_id,
          parent_id: nil,
          name: "Stop #{parent_id}"
        })
      ]
    end)
  end
end
