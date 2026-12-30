defmodule DotcomWeb.Components.LineDiagram.LineDiagramFuns do
  @moduledoc """
  A line diagram, but fun
  """

  use DotcomWeb, :component

  alias GTFSRouteBranching.Segment.{BranchStop, StickConnection}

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
      <div class="block group-open:hidden shrink-0">
        <.line_diagram_row_shape shape={segment_to_header_shape_collapsed(@segment)} row_count={3} />
      </div>
      <div class="hidden group-open:block shrink-0">
        <.line_diagram_row_shape shape={segment_to_header_shape_expanded(@segment)} row_count={3} />
      </div>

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
      <.line_diagram_row_shape shape={sticks_to_shape(@branch_stop.connections)} row_count={5} />

      <.line_diagram_row_svg branch_stop={@branch_stop} />

      <div class="p-2 -ml-8 grow">
        <DotcomWeb.Components.LineDiagram.StopCard.stop_card
          stop={@stop}
          bus_route?={@route.type == 3}
          route={@route}
          direction_id={@direction_id}
          connections={[]}
          search_phrase=""
          stop_x={0}
          occurrence={1}
          annotation=""
        />
      </div>
    </div>
    """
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

  defp line_diagram_row_shape(assigns) do
    ~H"""
    <% coords = 0..(@row_count - 1) |> Enum.flat_map(fn x -> 0..4 |> Enum.map(fn y -> {x, y} end) end) %>
    <div class="flex items-center gap-4 shrink-0">
      <div class="size-5">
        <.icon
          :if={valid_shape?(@shape)}
          type="solid"
          name="circle-check"
          class="opacity-50 fill-green-line"
        />
        <.icon
          :if={!valid_shape?(@shape)}
          type="solid"
          name="circle-exclamation"
          class="fill-red-line"
        />
      </div>

      <div class="grid grid-cols-5">
        <div :for={coord <- coords}>
          <pre class="text-xs m-0">{@shape |> Map.get(coord, " ")}</pre>
        </div>
      </div>
    </div>
    """
  end

  defp valid_shape?(shape) do
    shape
    |> Enum.reject(fn
      {{_x, _y}, _value} -> true
      _ -> false
    end)
    |> Enum.empty?()
  end

  defp segment_to_header_shape_expanded(segment) do
    segment.stops
    |> List.first()
    |> then(& &1.connections)
    |> Enum.flat_map(&stick_to_header_shape_expanded/1)
    |> Map.new()
  end

  defp stick_to_header_shape_expanded(%StickConnection{from_vpos: from_vpos})
       when from_vpos != :top,
       do: %{}

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "|"
    }

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "|"
    }

  defp stick_to_header_shape_expanded(%StickConnection{from_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "|"
    }

  defp segment_to_header_shape_collapsed(segment) do
    top_connections =
      segment.stops
      |> List.first()
      |> then(& &1.connections)
      |> Enum.flat_map(&stick_to_header_shape_collapsed_top/1)
      |> Map.new()

    bottom_connections =
      segment.stops
      |> List.last()
      |> then(& &1.connections)
      |> Enum.flat_map(&stick_to_header_shape_collapsed_bottom/1)
      |> Map.new()

    Map.merge(top_connections, bottom_connections)
  end

  def stick_to_header_shape_collapsed_top(%StickConnection{from_vpos: from_vpos})
      when from_vpos != :top, do: %{}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :left, to_vpos: :center}),
    do: %{{0, 0} => "|", {1, 0} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :center, to_vpos: :center}),
    do: %{{0, 2} => "|", {1, 2} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :right, to_vpos: :center}),
    do: %{{0, 4} => "|", {1, 4} => "S"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :left}),
    do: %{{0, 0} => "|", {1, 0} => "|"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :center}),
    do: %{{0, 2} => "|", {1, 2} => "|"}

  def stick_to_header_shape_collapsed_top(%StickConnection{from_lane: :right}),
    do: %{{0, 4} => "|", {1, 4} => "|"}

  def stick_to_header_shape_collapsed_top(stick), do: %{error_collapsed_top: stick}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_vpos: to_vpos})
      when to_vpos != :bottom, do: %{}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :left,
        from_vpos: :center
      }),
      do: %{{2, 0} => "|", {1, 0} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :center,
        from_vpos: :center
      }),
      do: %{{2, 2} => "|", {1, 2} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{
        to_lane: :right,
        from_vpos: :center
      }),
      do: %{{2, 4} => "|", {1, 4} => "S"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :left}),
    do: %{{2, 0} => "|", {1, 0} => "|"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :center}),
    do: %{{2, 2} => "|", {1, 2} => "|"}

  def stick_to_header_shape_collapsed_bottom(%StickConnection{to_lane: :right}),
    do: %{{2, 4} => "|", {1, 4} => "|"}

  def stick_to_header_shape_collapsed_bottom(stick), do: %{error_collapsed_bottom: stick}

  defp sticks_to_shape(connections),
    do: connections |> Enum.flat_map(&stick_to_shape/1) |> Map.new()

  defp stick_to_shape(%StickConnection{from_vpos: :top, to_vpos: :center} = stick),
    do: stick_to_shape_top(stick)

  defp stick_to_shape(%StickConnection{from_vpos: :center, to_vpos: :bottom} = stick),
    do: stick_to_shape_bottom(stick)

  defp stick_to_shape(%StickConnection{from_vpos: :top, to_vpos: :bottom} = stick),
    do: stick_to_shape_thru(stick)

  defp stick_to_shape(stick), do: %{:error => stick}

  defp stick_to_shape_top(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :left, to_lane: :center}),
    do: %{
      {0, 0} => "|",
      {1, 1} => "\\",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :center, to_lane: :left}),
    do: %{
      {0, 2} => "|",
      {1, 1} => "/",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :left}),
    do: %{
      {0, 4} => "/",
      {1, 2} => "/",
      {2, 0} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :center}),
    do: %{
      {0, 4} => "|",
      {1, 3} => "/",
      {2, 2} => "o"
    }

  defp stick_to_shape_top(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "o"
    }

  defp stick_to_shape_top(stick), do: %{:error_top => stick}

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {2, 0} => "o",
      {3, 0} => "|",
      {4, 0} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :center}),
    do: %{
      {2, 0} => "o",
      {3, 1} => "\\",
      {4, 2} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :left}),
    do: %{
      {2, 2} => "o",
      {3, 1} => "/",
      {4, 0} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {2, 2} => "o",
      {3, 2} => "|",
      {4, 2} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :center, to_lane: :right}),
    do: %{
      {2, 2} => "o",
      {3, 3} => "\\",
      {4, 4} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {2, 4} => "o",
      {3, 4} => "|",
      {4, 4} => "|"
    }

  defp stick_to_shape_bottom(%StickConnection{from_lane: :left, to_lane: :right}),
    do: %{
      {2, 0} => "o",
      {3, 2} => "\\",
      {4, 4} => "\\"
    }

  defp stick_to_shape_bottom(stick), do: %{:error_bottom => stick}

  defp stick_to_shape_thru(%StickConnection{from_lane: :left, to_lane: :left}),
    do: %{
      {0, 0} => "|",
      {1, 0} => "|",
      {2, 0} => "|",
      {3, 0} => "|",
      {4, 0} => "|"
    }

  defp stick_to_shape_thru(%StickConnection{from_lane: :center, to_lane: :center}),
    do: %{
      {0, 2} => "|",
      {1, 2} => "|",
      {2, 2} => "|",
      {3, 2} => "|",
      {4, 2} => "|"
    }

  defp stick_to_shape_thru(%StickConnection{from_lane: :right, to_lane: :right}),
    do: %{
      {0, 4} => "|",
      {1, 4} => "|",
      {2, 4} => "|",
      {3, 4} => "|",
      {4, 4} => "|"
    }

  defp stick_to_shape_thru(stick), do: %{:error_thru => stick}
end
