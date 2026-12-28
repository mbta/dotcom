defmodule DotcomWeb.Components.LineDiagram.StopCard do
  @moduledoc """
  A stop and its connections in the line diagram.
  """

  use DotcomWeb, :component

  import DotcomWeb.Components.A11yParking, only: [a11y_and_parking: 1]
  import Fares, only: [inner_harbor_dock?: 1]

  attr :stop, Stops.Stop, required: true
  attr :bus_route?, :boolean, required: true
  attr :route, Routes.Route, required: true
  attr :direction_id, :any, required: true
  attr :connections, :list, required: true
  attr :search_phrase, :string, default: ""
  attr :stop_x, :integer, default: 50
  attr :occurrence, :integer, default: 1
  attr :annotation, :string, default: nil

  def stop_card(assigns) do
    stop_name_parts =
      Regex.named_captures(
        ~r/^(?<start>.*)(?<match>#{assigns.search_phrase})(?<end>.*)$/iU,
        assigns.stop.name
      ) || %{"start" => assigns.stop.name, "match" => "", "end" => ""}

    assigns = assign(assigns, :stop_name_parts, stop_name_parts)

    ~H"""
    <section
      id={"stop_card-#{@stop.id}#{if @occurrence > 1, do: "-occurrence-#{@occurrence}"}"}
      class="m-schedule-diagram__content flex justify-between p-1 stop_card"
      style={"margin-left: calc( #{@stop_x}px + 1rem )"}
    >
      <div data-id="wrapper" class="w-full flex flex-row justify-between">
        <div data-id="left" class="flex flex-col w-full" style="width: calc( 100% - 1rem )">
          <span :if={@annotation} class="text-sm">
            {@annotation}
          </span>
          <div data-id="top" class="flex flex-row w-full justify-between mb-1">
            <.link
              class="w-full flex flex-row"
              navigate={
                ~p"/departures?route_id=#{@route.id}&stop_id=#{@stop.id}&direction_id=#{@direction_id}"
              }
            >
              <h4 class="m-schedule-diagram__stop-link notranslate mr-2">
                {@stop_name_parts |> Map.get("start")}<span class="u-highlight strong">{@stop_name_parts |> Map.get("match")}</span>{@stop_name_parts
                |> Map.get("end")}
              </h4>
              <.a11y_and_parking
                stop={@stop}
                bus_route?={@bus_route?}
                tooltip_placement={:bottom}
                rounded?={true}
              />
            </.link>
            <.fare_zone stop={@stop} route={@route} />
          </div>
          <.platform_name stop={@stop} route={@route} />
          <.connections routes={@connections} />
        </div>
        <div data-id="right" class="flex-col content-center">
          <.link navigate={
            ~p"/departures?route_id=#{@route.id}&stop_id=#{@stop.id}&direction_id=#{@direction_id}"
          }>
            <.icon
              name="chevron-right"
              class="h-3 w-2 fill-gray-dark ml-3 mr-2 shrink-0"
              aria-label={connection_route_name(@route)}
            />
          </.link>
        </div>
      </div>
    </section>
    """
  end

  defp fare_zone(assigns) do
    ~H"""
    <div data-id="right" class="flex flex-row m-schedule-diagram__features">
      <span
        :if={!is_nil(@stop.zone) and @route.type == 2}
        class="c-icon__cr-zone h-[1.25rem]"
      >
        {gettext("Zone %{zone}", %{zone: @stop.zone})}
      </span>
      <span
        :if={@route.type == 4 and inner_harbor_dock?(@stop)}
        class="c-icon__cr-zone h-[1.25rem]"
      >
        {~t"Zone 1A"}
      </span>
    </div>
    """
  end

  defp platform_name(assigns) do
    ~H"""
    <div
      :if={
        !is_nil(@stop.platform_name) and
          Dotcom.ScheduleFinder.Platforms.has_platforms?(
            @route.type,
            if(@stop.parent_id, do: @stop.parent_id, else: @stop.id)
          )
      }
      data-id="middle"
      class="platform_name mt-[-0.25rem] mb-1 font-semibold"
    >
      {@stop.platform_name}
    </div>
    """
  end

  defp connections(assigns) do
    ~H"""
    <div
      data-id="bottom"
      class="connections flex flex-row w-full flex-wrap mt-1"
      aria-label={~t"Connections"}
    >
      <.link :for={route <- @routes} class="mr-1" navigate={~p"/schedules/#{route.id}/line"}>
        <.tooltip title={connection_route_name(route)} placement={:top}>
          <DotcomWeb.RouteComponents.route_icon size="small" route={route} />
        </.tooltip>
      </.link>
    </div>
    """
  end

  defp connection_route_name(%{type: 2}), do: "Commuter Rail"
  defp connection_route_name(%{type: 4}), do: ~t"Ferry"
  defp connection_route_name(%{type: 3, name: name}), do: gettext("Route %{num}", %{num: name})
  defp connection_route_name(%{name: name}), do: name
end
