defmodule DotcomWeb.Components.LineDiagramStopCardTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias DotcomWeb.Components.LineDiagramStopCard
  alias Test.Support.Factories

  defp render_card(attrs) do
    render_component(&LineDiagramStopCard.stop_card/1, attrs)
    |> Floki.parse_fragment!()
  end

  describe "stop_card/1" do
    test "renders the highlighted stop, its links, and connections" do
      stop =
        Factories.Stops.Stop.build(:stop, %{
          id: "stop-1",
          parent_id: "place-harsq",
          name: "Harvard Square",
          platform_name: "Upper Busway"
        })

      route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})
      connection = Factories.Routes.Route.build(:route, %{id: "Red", type: 1})

      html =
        render_card(%{
          stop: stop,
          route: route,
          bus_route?: true,
          direction_id: 0,
          connections: [connection],
          search_phrase: "vard",
          occurrence: 2,
          stop_x: 30
        })

      assert Floki.find(html, "#stop_card-stop-1-occurrence-2") != []
      assert html |> Floki.find(".u-highlight") |> Floki.text() == "vard"

      assert html |> Floki.find(".m-schedule-diagram__stop-link") |> Floki.text() |> String.trim() ==
               "Harvard Square"

      assert html |> Floki.find(".platform_name") |> Floki.text() |> String.trim() ==
               "Upper Busway"

      assert length(Floki.find(html, ~s|a[href^="/departures?"]|)) == 2
      assert Floki.find(html, ~s|.connections a[href="/schedules/Red/line"]|) != []
    end

    test "renders a fare zone and hides platforms not served at the station" do
      stop =
        Factories.Stops.Stop.build(:stop, %{
          id: "stop-2",
          parent_id: "other-station",
          name: "Example",
          zone: "2",
          platform_name: "Platform 1"
        })

      route = Factories.Routes.Route.build(:route, %{id: "CR-Test", type: 2})

      html =
        render_card(%{
          stop: stop,
          route: route,
          bus_route?: false,
          direction_id: 1,
          connections: [],
          search_phrase: "missing"
        })

      assert html |> Floki.find(".m-schedule-diagram__stop-link") |> Floki.text() |> String.trim() ==
               "Example"

      assert html |> Floki.find(".c-icon__cr-zone") |> Floki.text() |> String.trim() == "Zone 2"
      assert Floki.find(html, ".platform_name") == []
      assert Floki.find(html, ".connections a") == []
    end
  end
end
