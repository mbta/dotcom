defmodule DotcomWeb.LineDiagramHelpers do
  @moduledoc """
  Helpers for extracting GTFS route branching data and
  drawing the line diagram.
  """
  use Phoenix.Component

  alias GTFSRouteBranching.Segment.BranchStop

  @disruption_marker_size 30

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

  @spec get_segments(
          Routes.Route.t(),
          0 | 1,
          [Stops.Stop.id_t()],
          %{Stops.Stop.id_t() => Stops.Stop.t()},
          [
            RoutePatterns.RoutePattern.t()
          ],
          [Alerts.Alert.t()]
        ) :: [GTFSRouteBranching.Segment.t()]
  def get_segments(
        route,
        direction_id,
        canon_stop_ids,
        stops_by_id,
        selected_route_patterns,
        alerts
      ) do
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

    {_stop_graph, _segment_graph, segments} =
      @gtfs_route_branching_module.calculate(
        simplify_route(route),
        direction_id,
        canon_stop_ids,
        %{
          route_patterns: route_patterns_by_id,
          representative_trips: representative_trips_by_id,
          stops: Map.new(stops_by_id, fn {k, v} -> {k, simplify_stop(v)} end)
        }
      )

    alert_data =
      alerts
      |> Enum.filter(&Dotcom.Alerts.in_effect_now?/1)
      |> Enum.map(&simplify_alert/1)

    GTFSRouteBranching.Segment.apply_alerts(segments, alert_data)
  end

  defp simplify_alert(%Alerts.Alert{effect: effect, informed_entity: entity}) do
    %{effect: effect, informed_entities: entity.entities}
  end

  defp simplify_route(%Routes.Route{} = route) do
    route
    |> Map.from_struct()
    |> Map.take([:id, :type, :direction_destinations, :long_name])
    |> Map.update!(:type, &normalize_route_type/1)
    |> Map.update!(:direction_destinations, &normalize_destinations/1)
  end

  defp simplify_stop(%Stops.Stop{} = stop) do
    %{id: stop.id, name: stop.name, parent_station_id: stop.parent_id}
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

  defp normalize_route_type(4), do: :ferry
  defp normalize_route_type(3), do: :bus
  defp normalize_route_type(2), do: :commuter_rail
  defp normalize_route_type(1), do: :heavy_rail
  defp normalize_route_type(0), do: :light_rail

  defp normalize_destinations(dest) do
    [Map.get(dest, 0), Map.get(dest, 1)]
  end

  attr :segment_data, BranchStop, required: true
  attr :occurrence, :integer, default: 1

  def stop_card_segment(assigns) do
    pattern_id =
      "diagonalHatch-#{assigns.segment_data.stop_id}#{if assigns.occurrence > 1, do: "-occurrence-#{assigns.occurrence}"}"

    assigns =
      assigns
      |> assign(:marker_type, marker_type(assigns.segment_data))
      |> assign(:marker_size, @disruption_marker_size)
      |> assign(:pattern_id, pattern_id)

    ~H"""
    <svg
      xmlns="http://www.w3.org/2000/svg"
      role="img"
      class="line-diagram-svg pointer-events-none"
      aria-hidden
      height="100%"
      style={"overflow-clip-margin: #{max(1, ceil(@marker_size / 2 - lane_to_x(:left)))}px"}
    >
      <defs>
        <pattern
          id={@pattern_id}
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
          data-test="segment-connection"
          x1={lane_to_x(connection.from_lane)}
          y1={vpos_to_y(connection.from_vpos)}
          x2={lane_to_x(connection.to_lane)}
          y2={vpos_to_y(connection.to_vpos)}
          stroke-width="10"
          stroke={if(disruption_pattern?(connection), do: "url(##{@pattern_id})")}
          class="line-diagram-svg__line"
        />
      <% end %>
      <%= if @marker_type == :normal do %>
        <circle
          cx={lane_to_x(@segment_data.stop_lane)}
          cy="1em"
          r="4"
          class="line-diagram-svg__stop"
          data-stop-id={@segment_data.stop_id}
          data-marker={@marker_type}
        />
      <% else %>
        <svg
          x={lane_to_x(@segment_data.stop_lane) - @marker_size / 2}
          y="1em"
          width={@marker_size}
          height={@marker_size}
          viewBox="-2 -2 52 52"
          transform={"translate(0 #{-@marker_size / 2})"}
          class="line-diagram-svg__marker"
          data-stop-id={@segment_data.stop_id}
          data-marker={@marker_type}
        >
          <%= if @marker_type == :shuttle do %>
            <circle class="line-diagram-svg__marker-background" cx="24" cy="24" r="21" />
            <svg x="10" y="10" width="28" height="28" viewBox="0 0 48 48">
              <MbtaMetro.Components.Icon.icon
                type="icon-svg"
                name="icon-bus-default"
                class="line-diagram-svg__marker-symbol"
              />
            </svg>
          <% else %>
            <svg
              x="3"
              y="3"
              width="42"
              height="42"
              viewBox="0 0 48 48"
              class="line-diagram-svg__marker-cancelled-viewport"
            >
              <MbtaMetro.Components.Icon.icon
                type="icon-svg"
                name="icon-cancelled-default"
                class="line-diagram-svg__marker-cancelled"
              />
            </svg>
          <% end %>
        </svg>
      <% end %>
    </svg>
    """
  end

  defp lane_to_x(:left), do: 10
  defp lane_to_x(:center), do: 40
  defp lane_to_x(:right), do: 70

  defp vpos_to_y(:top), do: 0
  defp vpos_to_y(:center), do: "1em"
  defp vpos_to_y(:bottom), do: "100%"

  def segment_indent(segment_data) do
    lane_to_x(segment_data.stop_lane)
  end

  def interpolated_segment(stop_id_to_segment, nil, next_stop_key) do
    next_segment = stop_id_to_segment |> Map.fetch!(next_stop_key)
    %{next_segment | connections: [], stop_lane: :left}
  end

  def interpolated_segment(stop_id_to_segment, last_stop_key, nil) do
    last_segment = stop_id_to_segment |> Map.fetch!(last_stop_key)
    stop_lane = :left

    connections =
      [
        if last_segment.connections
           |> Enum.find(fn connection ->
             connection.to_vpos == :bottom and connection.to_lane == :left
           end) do
          %{
            from_lane: :left,
            from_vpos: :top,
            to_lane: :left,
            to_vpos: :bottom,
            service_status: nil
          }
        end,
        if last_segment.connections
           |> Enum.find(fn connection ->
             connection.to_vpos == :bottom and connection.to_lane == :center
           end) do
          stop_lane = :center

          %{
            from_lane: :center,
            from_vpos: :top,
            to_lane: :center,
            to_vpos: :bottom,
            service_status: nil
          }
        end,
        if last_segment.connections
           |> Enum.find(fn connection ->
             connection.to_vpos == :bottom and connection.to_lane == :right
           end) do
          stop_lane = :right

          %{
            from_lane: :right,
            from_vpos: :top,
            to_lane: :right,
            to_vpos: :bottom,
            service_status: nil
          }
        end
      ]
      |> Enum.reject(fn connection -> is_nil(connection) end)

    %{last_segment | connections: connections, stop_lane: stop_lane}
  end

  def interpolated_segment(stop_id_to_segment, last_stop_key, next_stop_key) do
    last_segment = stop_id_to_segment |> Map.fetch!(last_stop_key)
    next_segment = stop_id_to_segment |> Map.fetch!(next_stop_key)
    stop_lane = :left

    connections =
      [
        if connected_lane?(last_segment, next_segment, :left) do
          %{
            from_lane: :left,
            from_vpos: :top,
            to_lane: :left,
            to_vpos: :bottom,
            service_status: nil
          }
        end,
        if connected_lane?(last_segment, next_segment, :center) do
          stop_lane = :center

          %{
            from_lane: :center,
            from_vpos: :top,
            to_lane: :center,
            to_vpos: :bottom,
            service_status: nil
          }
        end,
        if connected_lane?(last_segment, next_segment, :right) do
          stop_lane = :right

          %{
            from_lane: :right,
            from_vpos: :top,
            to_lane: :right,
            to_vpos: :bottom,
            service_status: nil
          }
        end
      ]
      |> Enum.reject(fn connection -> is_nil(connection) end)

    %{last_segment | connections: connections, stop_lane: stop_lane}
  end

  defp connected_lane?(last_segment, next_segment, lane) do
    !is_nil(
      last_segment.connections
      |> Enum.find(fn connection ->
        connection.to_lane == lane and connection.to_vpos == :bottom
      end)
    ) and
      !is_nil(
        next_segment.connections
        |> Enum.find(fn connection ->
          connection.from_lane == lane and connection.from_vpos == :top
        end)
      )
  end

  defp disruption_pattern?(%{service_status: :shuttle}), do: true
  defp disruption_pattern?(%{service_status: :suspension}), do: true
  defp disruption_pattern?(_), do: false

  @spec marker_type(BranchStop.t()) :: :normal | :shuttle | :disruption
  defp marker_type(%BranchStop{connections: connections, closure_status: closure_status}) do
    has_suspension? = Enum.any?(connections, &(&1.service_status == :suspension))
    has_shuttle? = Enum.any?(connections, &(&1.service_status == :shuttle))
    closed_stop? = closure_status == :closed

    cond do
      has_shuttle? -> :shuttle
      has_suspension? || closed_stop? -> :disruption
      true -> :normal
    end
  end
end
