defmodule DotcomWeb.LineDiagramHelpers do
  @moduledoc """
  Helpers for extracting GTFS route branching data and
  drawing the line diagram.
  """
  use Phoenix.Component

  @gtfs_route_branching_module Application.compile_env(
                                 :dotcom,
                                 :gtfs_route_branching_module,
                                 GTFSRouteBranching
                               )

  @spec route_to_diagram_class(Routes.Route.t()) :: String.t()
  def route_to_diagram_class(%{id: "Green-" <> _branch}), do: "green-line"
  def route_to_diagram_class(%{id: "Mattapan"}), do: "red-line"

  def route_to_diagram_class(route),
    do: route |> Routes.Route.icon_atom() |> Atom.to_string() |> String.replace("_", "-")

  @spec get_segments(Routes.Route.t(), 0 | 1, %{String.t() => Stops.Stop.t()}, [
          RoutePatterns.RoutePattern.t()
        ]) :: [GTFSRouteBranching.Segment.t()]
  def get_segments(route, direction_id, stops_by_id, selected_route_patterns) do
    route_patterns_by_id =
      Map.new(selected_route_patterns, fn pattern ->
        normalized_pattern =
          if route.id == "Green" && String.starts_with?(pattern.route_id, "Green-") do
            %{pattern | route_id: "Green"}
          else
            pattern
          end
          |> atomize_typicality()

        {pattern.id, normalized_pattern}
      end)

    representative_trips_by_id =
      selected_route_patterns
      |> Enum.map(fn pattern ->
        trip_id = pattern.representative_trip_id
        {trip_id, %{id: trip_id, stop_ids: pattern.stop_ids}}
      end)
      |> Map.new()

    canon_stop_ids = Map.keys(stops_by_id)

    {_stop_graph, _segment_graph, segments} =
      @gtfs_route_branching_module.calculate(
        route,
        direction_id,
        canon_stop_ids,
        %{
          route_patterns: route_patterns_by_id,
          representative_trips: representative_trips_by_id,
          stops: stops_by_id
        }
      )

    segments
  end

  defp atomize_typicality(%{typicality: typicality} = pattern) when is_atom(typicality),
    do: pattern

  defp atomize_typicality(%{typicality: typicality} = pattern) when is_integer(typicality) do
    typicality_atom =
      case typicality do
        1 -> :typical
        2 -> :deviation
        3 -> :atypical
        4 -> :diversion
        5 -> :canonical_only
        # undefined typicality value will cause GTFSRouteBranching to throw an error
        _ -> nil
      end

    %{pattern | typicality: typicality_atom}
  end

  defp atomize_typicality(pattern), do: pattern

  attr :segment_data, GTFSRouteBranching.Segment.BranchStop, required: true

  def stop_card_segment(assigns) do
    ~H"""
    <svg
      xmlns="http://www.w3.org/2000/svg"
      role="img"
      class="line-diagram-svg z-[-1]"
      aria-hidden
      height="100%"
    >
      <defs>
        <pattern
          id={"diagonalHatch-#{@segment_data.stop_id}"}
          width="10"
          height="10"
          patternTransform="rotate(45 0 0)"
          patternUnits="userSpaceOnUse"
        >
          <line
            class="line-diagram-svg__line"
            y2="8"
            stroke-width="16px"
          />
        </pattern>
      </defs>
      <%= for connection <- @segment_data.connections do %>
        <line
          x1={lane_to_x(connection.from_lane)}
          y1={vpos_to_y(connection.from_vpos)}
          x2={lane_to_x(connection.to_lane)}
          y2={vpos_to_y(connection.to_vpos)}
          stroke-width="10"
          stroke={"url(#diagonalHatch-#{@segment_data.stop_id})"}
          class="line-diagram-svg__line"
        />
      <% end %>
      <circle
        cx={lane_to_x(@segment_data.stop_lane)}
        cy="1em"
        r="4"
        class="line-diagram-svg__stop"
        data-stop-id={@segment_data.stop_id}
      />
    </svg>
    """
  end

  defp lane_to_x(:left), do: 20
  defp lane_to_x(:center), do: 50
  defp lane_to_x(:right), do: 80

  defp vpos_to_y(:top), do: 0
  defp vpos_to_y(:center), do: "1em"
  defp vpos_to_y(:bottom), do: "100%"

  def segment_indent(segment_data) do
    lane_to_x(segment_data.stop_lane)
  end

  def interpolated_segment(stop_id_to_segment, nil, next_stop) do
    dbg("First")
    next_segment = stop_id_to_segment |> Map.get(next_stop.id)
    %{next_segment | connections: []}
  end

   def interpolated_segment(stop_id_to_segment, last_stop, nil) do
    dbg("Last")
    last_segment = stop_id_to_segment |> Map.get(last_stop.id)
    connections = [
      if last_segment.connections |> Enum.find(fn connection -> connection.to_vpos == :bottom and connection.to_lane == :left end) do
        %{from_lane: :left,
          from_vpos: :top,
          to_lane: :left,
          to_vpos: :bottom
        }
      end,
      if last_segment.connections |> Enum.find(fn connection -> connection.to_vpos == :bottom and connection.to_lane == :center end) do
        %{from_lane: :center,
          from_vpos: :top,
          to_lane: :center,
          to_vpos: :bottom
        }
      end,
      if last_segment.connections |> Enum.find(fn connection -> connection.to_vpos == :bottom and connection.to_lane == :right end) do
        %{from_lane: :right,
          from_vpos: :top,
          to_lane: :right,
          to_vpos: :bottom
        }
      end

    ] |> Enum.reject(fn connection -> is_nil(connection) end)
    %{last_segment | connections: connections }
  end

  def interpolated_segment(stop_id_to_segment, last_stop, next_stop) do
    dbg("Mid")
    last_segment = stop_id_to_segment |> Map.get(last_stop.id)
    next_segment = stop_id_to_segment |> Map.get(next_stop.id)
    connections = [
      if connected_lane?(last_segment, next_segment, :left) do
        %{from_lane: :left,
          from_vpos: :top,
          to_lane: :left,
          to_vpos: :bottom
        }
      end,
      if connected_lane?(last_segment, next_segment, :center) do
        %{from_lane: :center,
          from_vpos: :top,
          to_lane: :center,
          to_vpos: :bottom
        }
      end,
      if connected_lane?(last_segment, next_segment, :right) do
        %{from_lane: :right,
          from_vpos: :top,
          to_lane: :right,
          to_vpos: :bottom
        }
      end
    ] |> Enum.reject(fn connection -> is_nil(connection) end)

    %{last_segment | connections: connections}

  end

  defp connected_lane?(last_segment, next_segment, lane) do
    !is_nil(last_segment.connections |> Enum.find(fn connection -> connection.to_lane == lane and connection.to_vpos == :bottom end)) and
    !is_nil(next_segment.connections |> Enum.find(fn connection -> connection.from_lane == lane and connection.from_vpos == :top end))
  end
end
