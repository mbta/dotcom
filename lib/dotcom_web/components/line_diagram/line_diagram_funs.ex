defmodule DotcomWeb.Components.LineDiagram.LineDiagramFuns do
  @moduledoc """
  A line diagram, but fun
  """

  use DotcomWeb, :component

  alias GTFSRouteBranching.Segment.BranchStop

  @routes_repo Application.compile_env!(:dotcom, :repo_modules)[:routes]

  def line_diagram_funs(assigns) do
    ~H"""
    <div class="border-b-xs border-gray-lighter">
      <.line_diagram_fun_segment
        :for={segment <- @segments |> consolidate_atypical_segments()}
        segment={segment}
        stops_by_id={@stops_by_id}
        route={@route}
        direction_id={@direction_id}
      />
    </div>
    """
  end

  defp consolidate_atypical_segments([segment1, segment2 | rest])
       when segment1.typical? == segment2.typical?,
       do:
         [segment1 |> Map.put(:stops, segment1.stops ++ segment2.stops) | rest]
         |> consolidate_atypical_segments()

  defp consolidate_atypical_segments([segment1 | rest]),
    do: [segment1 | consolidate_atypical_segments(rest)]

  defp consolidate_atypical_segments(segments), do: segments

  defp line_diagram_fun_segment(%{segment: %{typical?: false}} = assigns) do
    ~H"""
    <details class="group">
      <summary><.line_diagram_fun_segment_header segment={@segment} /></summary>
      <.line_diagram_fun_stop
        :for={branch_stop <- @segment.stops}
        atypical
        branch_stop={branch_stop}
        stop={@stops_by_id |> Map.get(branch_stop.stop_id)}
        route={@route}
        direction_id={@direction_id}
      />
    </details>
    """
  end

  defp line_diagram_fun_segment(assigns) do
    ~H"""
    <div>
      <.line_diagram_fun_stop
        :for={branch_stop <- @segment.stops}
        branch_stop={branch_stop}
        stop={@stops_by_id |> Map.get(branch_stop.stop_id)}
        route={@route}
        direction_id={@direction_id}
      />
    </div>
    """
  end

  defp line_diagram_fun_segment_header(assigns) do
    ~H"""
    <div class="border-xs border-b-0 border-gray-lighter px-2 flex gap-4 items-center">
      <.line_diagram_row_header_expanded_svg segment={@segment} />
      <.line_diagram_row_header_collapsed_svg segment={@segment} />

      <div class="text-gray-lighter">
        <span class="text-sm">Atypical Segment</span>
        <span :if={@segment.name} class="text-xs">({@segment.name})</span>
      </div>
    </div>
    """
  end

  defp line_diagram_row_header_expanded_svg(assigns) do
    ~H"""
    <% first_stop_top_connections =
      @segment.stops |> List.first() |> then(& &1.connections) |> Enum.filter(&(&1.from_vpos == :top)) %>
    <div class="hidden group-open:block w-[60px] self-stretch shrink-0 relative">
      <svg class="absolute inset-0 size-full overflow-visible">
        <line
          :for={stick <- first_stop_top_connections}
          x1={lane_to_x(stick.from_lane)}
          x2={lane_to_x(stick.from_lane)}
          y1="0%"
          y2="100%"
          stroke-width="10"
          class="stroke-brand-bus"
          stroke-linecap="round"
        />
      </svg>
    </div>
    """
  end

  defp line_diagram_row_header_collapsed_svg(assigns) do
    ~H"""
    <% first_stop_top_connections =
      @segment.stops
      |> List.first()
      |> then(& &1.connections)
      |> Enum.filter(&(&1.from_vpos == :top))

    last_stop_bottom_connections =
      @segment.stops
      |> List.last()
      |> then(& &1.connections)
      |> Enum.filter(&(&1.to_vpos == :bottom)) %>
    <div class="block group-open:hidden w-[60px] self-stretch shrink-0 flex flex-col">
      <div class="w-full grow relative">
        <svg class="absolute inset-0 size-full overflow-visible">
          <line
            :for={connection <- first_stop_top_connections}
            x1={lane_to_x(connection.from_lane)}
            x2={lane_to_x(connection.from_lane)}
            y1="0%"
            y2="100%"
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
          />
        </svg>
      </div>
      <div class="w-full h-[36px] relative">
        <svg class="absolute inset-0 size-full overflow-visible">
          <line
            :for={connection <- first_stop_top_connections |> Enum.filter(&(&1.to_vpos == :bottom))}
            x1={lane_to_x(connection.from_lane)}
            x2={lane_to_x(connection.from_lane)}
            y1="0%"
            y2="100%"
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
          />

          <.squiggle
            :for={
              connection <-
                (first_stop_top_connections
                 |> Enum.filter(&(&1.to_vpos == :center))) ++
                  (last_stop_bottom_connections
                   |> Enum.filter(&(&1.from_vpos == :center)))
            }
            connection={connection}
          />
        </svg>
      </div>
      <div class="w-full grow relative">
        <svg class="absolute inset-0 size-full overflow-visible">
          <line
            :for={connection <- last_stop_bottom_connections}
            x1={lane_to_x(connection.to_lane)}
            x2={lane_to_x(connection.to_lane)}
            y1="0%"
            y2="100%"
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
          />
        </svg>
        </div>
    </div>
    """
  end

  defp squiggle(assigns) do
    ~H"""
    <path
      d={[
        "M #{lane_to_x(@connection.from_lane) - 10},18",
        "L #{lane_to_x(@connection.from_lane) + 10},18"
      ]}
      stroke-width="10"
      class="stroke-black"
      stroke-linecap="round"
    />
    <path
      d={[
        "M #{lane_to_x(@connection.from_lane) - 10},18",
        "L #{lane_to_x(@connection.from_lane) + 10},18"
      ]}
      stroke-width="10"
      class="stroke-brand-bus opacity-50"
      stroke-linecap="round"
    />
    <path
      d={[
        "M #{lane_to_x(@connection.from_lane)},36",
        "L #{lane_to_x(@connection.from_lane)},30",
        "L #{lane_to_x(@connection.from_lane) + 10},18"
      ]}
      stroke-width="10"
      class="stroke-brand-bus"
      stroke-linecap="round"
      stroke-linejoin="round"
    />
    <path
      d={[
        "M #{lane_to_x(@connection.from_lane)},0",
        "L #{lane_to_x(@connection.from_lane)},6",
        "L #{lane_to_x(@connection.from_lane) - 10},18"
      ]}
      fill="none"
      stroke-width="10"
      class="stroke-brand-bus"
      stroke-linecap="round"
      stroke-linejoin="round"
    />
    """
  end

  attr :atypical, :boolean, default: false
  attr :branch_stop, BranchStop, required: true
  attr :stop, Stops.Stop, required: true
  attr :route, Routes.Route, required: true
  attr :direction_id, :integer, required: true

  defp line_diagram_fun_stop(assigns) do
    ~H"""
    <div class={[
      "border-xs border-b-0 border-gray-lighter px-2 flex gap-4",
      @atypical && "bg-gray-lightest"
    ]}>
      <.line_diagram_row_svg branch_stop={@branch_stop} />

      <div class="p-2 -ml-8 grow">
        <DotcomWeb.Components.LineDiagram.StopCard.stop_card
          stop={@stop}
          bus_route?={@route.type == 3}
          route={@route}
          direction_id={@direction_id}
          connections={stop_connections(@stop.id, @route.id)}
          search_phrase=""
          stop_x={0}
          occurrence={1}
          annotation=""
        />
      </div>
    </div>
    """
  end

  defp stop_connections(stop_id, route_id) do
    @routes_repo.by_stop(stop_id, include: "stop.connecting_stops")
    |> Enum.reject(fn route -> route.id == route_id end)
    |> consolidate_type(2)
    |> consolidate_type(4)
  end

  defp consolidate_type(connections, type) do
    # Only keep the first #{type} connection
    first_found = connections |> Enum.find(fn route -> route.type == type end)

    if first_found do
      connections |> Enum.reject(fn route -> route.type == type and route != first_found end)
    else
      connections
    end
  end

  defp line_diagram_row_svg(assigns) do
    ~H"""
    <div class="w-[60px] self-stretch shrink-0 flex flex-col">
      <div class="w-full h-[calc(1.5rem-24px)] relative">
        <svg class="absolute inset-0 size-full overflow-visible">
          <line
            :for={stick <- @branch_stop.connections |> Enum.filter(&(&1.from_vpos == :top))}
            x1={lane_to_x(stick.from_lane)}
            x2={lane_to_x(stick.from_lane)}
            y1="0%"
            y2="100%"
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
          />
        </svg>
      </div>
      <div class="w-full h-[48px] relative">
        <svg
          class="absolute inset-0 size-full overflow-visible"
          viewBox="0 0 60 48"
        >
          <path
            :for={stick <- @branch_stop.connections}
            d={[
              "M #{lane_to_x(stick.from_lane)},#{vpos_to_y(stick.from_vpos)}",
              "C #{lane_to_x(stick.from_lane)},#{vpos_to_y(stick.to_vpos)}",
              "  #{lane_to_x(stick.to_lane)},#{vpos_to_y(stick.from_vpos)}",
              "  #{lane_to_x(stick.to_lane)},#{vpos_to_y(stick.to_vpos)}"
            ]}
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
            fill="none"
          />

          <circle
            cx={lane_to_x(@branch_stop.stop_lane)}
            cy={vpos_to_y(:center)}
            r="4"
            fill="white"
          />
        </svg>
      </div>
      <div class="relative grow">
        <svg class="absolute inset-0 size-full overflow-visible">
          <line
            :for={stick <- @branch_stop.connections |> Enum.filter(&(&1.to_vpos == :bottom))}
            x1={lane_to_x(stick.to_lane)}
            x2={lane_to_x(stick.to_lane)}
            y1="0%"
            y2="100%"
            stroke-width="10"
            class="stroke-brand-bus"
            stroke-linecap="round"
          />
        </svg>
      </div>
    </div>
    """
  end

  defp lane_to_x(:left), do: 10
  defp lane_to_x(:center), do: 30
  defp lane_to_x(:right), do: 50

  defp vpos_to_y(:top), do: 0
  defp vpos_to_y(:center), do: 24
  defp vpos_to_y(:bottom), do: 48
end
