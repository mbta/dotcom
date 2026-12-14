defmodule DotcomWeb.Components.A11yParking do
  @moduledoc """
  A component for showing (or not) parking and a11y icons
  """

  use DotcomWeb, :component

  attr :stop, :map, required: true
  attr :bus_route?, :boolean, default: false
  attr :tooltip_placement, :atom, default: :top
  attr :rounded?, :boolean, default: false
  attr :tooltip?, :boolean, default: true

  def a11y_and_parking(assigns) do
    ~H"""
    <div class={"flex items-center gap-#{if @rounded?, do: "0.5", else: "1"}"}>
      <%= if length(@stop.parking_lots) > 0 do %>
        <.optional_tooltip
          enabled?={@tooltip?}
          title={~t(Parking available)}
          placement={@tooltip_placement}
        >
          <.icon
            name="square-parking"
            class={"#{if @rounded?, do: "h-5 w-auto", else: "size-4"} fill-gray-light"}
            aria-hidden="true"
          />
        </.optional_tooltip>
      <% else %>
        <span class="sr-only">{~t(No parking)}</span>
      <% end %>

      <%= if @bus_route? || Stops.Stop.accessible?(@stop) do %>
        <.optional_tooltip
          enabled?={@tooltip?}
          title={~t(Accessible)}
          placement={@tooltip_placement}
        >
          <.icon
            type="icon-svg"
            name={"icon-accessible-#{if @rounded?, do: "small", else: "default"}"}
            class={"#{if @rounded?, do: "size-[18px]", else: "size-4"} fill-brand-primary"}
            aria-hidden="true"
          />
        </.optional_tooltip>
      <% else %>
        <%= if Stops.Stop.accessibility_known?(@stop) do %>
          <span class="sr-only">{~t(Not accessible)}</span>
        <% else %>
          <span class="sr-only">{~t(May not be accessible)}</span>
        <% end %>
      <% end %>
    </div>
    """
  end

  attr :enabled?, :boolean, required: true
  attr :title, :string, required: true
  attr :placement, :atom, required: true
  slot :inner_block, required: true

  defp optional_tooltip(%{enabled?: true} = assigns) do
    ~H"""
    <.tooltip title={@title} placement={@placement}>
      {render_slot(@inner_block)}
    </.tooltip>
    """
  end

  defp optional_tooltip(assigns) do
    ~H"""
    <span class="sr-only">{@title}</span>
    {render_slot(@inner_block)}
    """
  end
end
