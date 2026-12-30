defmodule DotcomWeb.LineDiagramHelpersTest do
  use ExUnit.Case, async: true

  alias GTFSRouteBranching.Segment.{BranchStop, StickConnection}
  alias Test.Support.Factories
  import DotcomWeb.LineDiagramHelpers
  import Phoenix.LiveViewTest
  import Mox

  setup :verify_on_exit!

  describe "route_to_diagram_class/1" do
    test "returns 'green-line' for all Green Line variants" do
      for branch <- ["Green-B", "Green-C", "Green-D", "Green-E"] do
        route = Factories.Routes.Route.build(:route, %{id: branch})
        assert route_to_diagram_class(route) == "green-line"
      end
    end

    test "returns 'red-line' for Mattapan route" do
      route = Factories.Routes.Route.build(:route, %{id: "Mattapan"})
      assert route_to_diagram_class(route) == "red-line"
    end

    test "returns correct class based in icon_atom for non-Green non-Mattapan routes" do
      bus = Factories.Routes.Route.build(:route, %{id: "1", type: 3})
      commuter_rail = Factories.Routes.Route.build(:route, %{id: "CR-Providence", type: 2})
      ferry = Factories.Routes.Route.build(:route, %{id: "Boat-F10", type: 4})
      subway = Factories.Routes.Route.build(:route, %{id: "Red", type: 1})

      silver_line =
        Factories.Routes.Route.build(:route, %{
          id: Faker.Util.pick(Routes.Route.silver_line()),
          type: 1
        })

      assert route_to_diagram_class(bus) == "bus"
      assert route_to_diagram_class(commuter_rail) == "commuter-rail"
      assert route_to_diagram_class(ferry) == "ferry"
      assert route_to_diagram_class(subway) == "red-line"
      assert route_to_diagram_class(silver_line) == "silver-line"
    end
  end

  describe "squiggle/1" do
    test "aligns the compact icon and passing lines with the diagram lanes" do
      route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})

      for {lanes, expected_left, squiggle_x, passing_x} <- [
            {[:left, :right], "margin-left: 0px", "15", ["35"]},
            {[:right], "margin-left: 20px", "35", []}
          ] do
        connections =
          for lane <- lanes do
            %StickConnection{
              from_lane: lane,
              from_vpos: :top,
              to_lane: lane,
              to_vpos: :bottom
            }
          end

        segment = %BranchStop{stop_id: "stop", connections: connections}

        html =
          render_component(&squiggle/1, %{
            route: route,
            last_segment_data: segment,
            next_segment_data: segment
          })
          |> Floki.parse_fragment!()

        [icon] = Floki.find(html, "[data-test='squiggle-icon']")
        assert Floki.attribute(icon, "style") == [expected_left]
        icon_classes = icon |> Floki.attribute("class") |> hd() |> String.split()

        assert Enum.all?(
                 ["relative", "h-[48px]", "self-center", "overflow-visible"],
                 &(&1 in icon_classes)
               )

        assert Floki.attribute(html, "line[data-test='extra-connection-left']", "x1") ==
                 passing_x

        assert [line] = Floki.find(html, "line[data-test='squiggle-connection']")
        assert Floki.attribute(line, "x1") == [squiggle_x]
        assert Floki.attribute(line, "x2") == [squiggle_x]
        assert Floki.attribute(line, "y1") == ["-1"]
        assert Floki.attribute(line, "y2") == ["100%"]

        [lines] = Floki.find(html, "[data-test='squiggle-lines']")
        line_classes = lines |> Floki.attribute("class") |> hd() |> String.split()
        assert Enum.all?(["line-diagram-svg", "left-0"], &(&1 in line_classes))
      end
    end
  end

  describe "get_segments/6" do
    setup do
      stops_by_id =
        Map.new(["stop_1", "stop_2", "stop_3"], fn stop_id ->
          {stop_id, Factories.Stops.Stop.build(:stop, %{id: stop_id})}
        end)

      %{stops_by_id: stops_by_id}
    end

    test "passes canonical stop ids through unchanged and simplifies stops", %{
      stops_by_id: stops_by_id
    } do
      route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})
      canon_stop_ids = ["stop_3", "stop_1", "stop_3"]

      expect(GTFSRouteBranching.Mock, :calculate, fn _, _, ^canon_stop_ids, system_data ->
        assert system_data.stops["stop_1"] == %{
                 id: "stop_1",
                 name: stops_by_id["stop_1"].name,
                 parent_station_id: stops_by_id["stop_1"].parent_id
               }

        {nil, nil, []}
      end)

      assert get_segments(route, 0, canon_stop_ids, stops_by_id, [], []) == []
    end

    test "returns segments for valid patterns", %{stops_by_id: stops_by_id} do
      route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})

      route_pattern =
        Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
          route_id: route.id,
          typicality: 1,
          direction_id: 0
        })

      mock_segments = [%GTFSRouteBranching.Segment{}]

      expect(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, _system_data ->
          {nil, nil, mock_segments}
        end
      )

      segments = get_segments(route, 0, [], stops_by_id, [route_pattern], [])

      assert segments == mock_segments
    end

    test "normalizes Green Line route_ids", %{stops_by_id: stops_by_id} do
      green_route =
        Factories.Routes.Route.build(:route, %{id: "Green", type: 0})

      green_branch_pattern =
        Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
          route_id: "Green-B",
          typicality: 1,
          direction_id: 0
        })

      mock_segments = [%GTFSRouteBranching.Segment{}]

      expect(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, system_data ->
          route_patterns = system_data.route_patterns

          for {_id, pattern} <- route_patterns do
            assert pattern.route_id == "Green",
                   "Expected route_id to be normalized to 'Green', got: #{pattern.route_id}"
          end

          {nil, nil, mock_segments}
        end
      )

      segments = get_segments(green_route, 0, [], stops_by_id, [green_branch_pattern], [])
      assert segments == mock_segments
    end
  end

  describe "stop_card_segment/1" do
    defp render_svg_component(segment_data) do
      assigns = %{segment_data: segment_data}

      render_component(&DotcomWeb.LineDiagramHelpers.stop_card_segment/1, assigns)
      |> Floki.parse_fragment!()
    end

    test "renders one route-colored marker for each disruption state" do
      for {statuses, closure, marker} <- [
            {[], :open, "normal"},
            {[:normal], :open, "normal"},
            {[:shuttle], :open, "shuttle"},
            {[:suspension], :open, "disruption"},
            {[], :closed, "disruption"},
            {[:suspension, :shuttle], :closed, "shuttle"}
          ] do
        connections =
          Enum.map(
            statuses,
            &%StickConnection{
              service_status: &1,
              from_lane: :center,
              to_lane: :center,
              from_vpos: :top,
              to_vpos: :bottom
            }
          )

        segment_data = %BranchStop{
          stop_id: "test_stop",
          stop_lane: :center,
          connections: connections,
          closure_status: closure
        }

        html = render_svg_component(segment_data)

        assert length(Floki.find(html, "[data-stop-id='test_stop']")) == 1
        assert Floki.find(html, "[data-stop-id='test_stop'][data-marker='#{marker}']") != []
        assert Floki.find(html, "foreignObject") == []

        case marker do
          "normal" ->
            assert Floki.find(html, "circle.line-diagram-svg__stop") != []

          "shuttle" ->
            assert Floki.find(html, ".line-diagram-svg__marker svg path") != []

          "disruption" ->
            icon_paths = Floki.find(html, ".line-diagram-svg__marker-cancelled > path")

            reference_paths =
              "priv/static/icon-svg/icon-cancelled-default.svg"
              |> File.read!()
              |> Floki.parse_fragment!()
              |> Floki.find("svg > path")

            assert Enum.map(icon_paths, &Floki.attribute(&1, "d")) ==
                     Enum.map(reference_paths, &Floki.attribute(&1, "d"))

            assert length(icon_paths) == 2
        end
      end
    end

    test "centers disruption markers on each lane" do
      for status <- [:shuttle, :suspension],
          {lane, center_x} <- [left: 15, center: 15, right: 35] do
        connection = %StickConnection{
          service_status: status,
          from_lane: :center,
          to_lane: :center,
          from_vpos: :top,
          to_vpos: :bottom
        }

        html =
          render_svg_component(%BranchStop{
            stop_id: "test_stop",
            stop_lane: lane,
            connections: [connection]
          })

        marker = Floki.find(html, ".line-diagram-svg__marker")
        assert Floki.attribute(marker, "width") == ["30"]
        assert Floki.attribute(marker, "height") == ["30"]
        assert Floki.attribute(marker, "x") == [to_string(center_x - 15.0)]
        assert Floki.attribute(marker, "transform") == ["translate(0 -15.0)"]
      end
    end

    test "renders disrupted connections using the hatch pattern" do
      for status <- [:normal, :shuttle, :suspension] do
        connection = %StickConnection{
          service_status: status,
          from_lane: :left,
          to_lane: :center,
          from_vpos: :top,
          to_vpos: :bottom
        }

        html =
          render_svg_component(%BranchStop{
            stop_id: "test_stop",
            stop_lane: :center,
            connections: [connection]
          })

        line = Floki.find(html, "[data-test='segment-connection']")
        expected_stroke = if status == :normal, do: [], else: ["url(#diagonalHatch-test_stop)"]
        assert Floki.attribute(line, "stroke") == expected_stroke
      end
    end

    test "uses a distinct hatch pattern for a repeated stop" do
      connection = %StickConnection{
        service_status: :shuttle,
        from_lane: :left,
        to_lane: :center,
        from_vpos: :top,
        to_vpos: :bottom
      }

      segment_data = %BranchStop{
        stop_id: "test_stop",
        stop_lane: :center,
        connections: [connection]
      }

      html =
        render_component(&DotcomWeb.LineDiagramHelpers.stop_card_segment/1, %{
          segment_data: segment_data,
          occurrence: 2
        })
        |> Floki.parse_fragment!()

      assert Floki.find(html, "#diagonalHatch-test_stop-occurrence-2") != []

      assert Floki.attribute(Floki.find(html, "[data-test='segment-connection']"), "stroke") ==
               ["url(#diagonalHatch-test_stop-occurrence-2)"]
    end

    test "renders stop at different lanes" do
      for {lane, expected_x} <- [left: "15", center: "15", right: "35"] do
        segment_data = %BranchStop{
          stop_id: "test_stop",
          stop_lane: lane,
          connections: []
        }

        html = render_svg_component(segment_data)
        circle = Floki.find(html, "circle.line-diagram-svg__stop")

        assert Floki.attribute(circle, "cx") == [expected_x]
      end
    end

    test "renders connections with correct line attributes" do
      connections = [
        %StickConnection{
          from_stop: "from_stop",
          to_stop: "to_stop",
          from_lane: :left,
          from_vpos: :top,
          to_lane: :center,
          to_vpos: :center
        },
        %StickConnection{
          from_stop: "from_stop",
          to_stop: "to_stop",
          from_lane: :center,
          from_vpos: :center,
          to_lane: :right,
          to_vpos: :bottom
        }
      ]

      segment_data = %BranchStop{
        stop_id: "test_stop",
        stop_lane: :center,
        connections: connections
      }

      html = render_svg_component(segment_data)

      lines =
        Floki.find(html, "line.line-diagram-svg__line")
        |> Enum.filter(fn line ->
          Floki.attribute(line, "data-test") == ["segment-connection"]
        end)

      # First connection: left top to center center
      first_line = Enum.at(lines, 0)
      assert Floki.attribute(first_line, "x1") == ["15"]
      assert Floki.attribute(first_line, "y1") == ["-1"]
      assert Floki.attribute(first_line, "x2") == ["15"]
      assert Floki.attribute(first_line, "y2") == ["1.5em"]

      # Second connection: center center to right bottom
      second_line = Enum.at(lines, 1)
      assert Floki.attribute(second_line, "x1") == ["15"]
      assert Floki.attribute(second_line, "y1") == ["1.5em"]
      assert Floki.attribute(second_line, "x2") == ["35"]
      assert Floki.attribute(second_line, "y2") == ["100%"]
    end
  end

  describe "typicality atom conversion (private function behavior)" do
    setup do
      route = Factories.Routes.Route.build(:route, %{id: "1", type: 3})
      polyline = Polyline.encode([{-71.06, 42.35}, {-71.07, 42.36}])

      stop_ids = ["stop_1", "stop_2"]

      stops_by_id =
        Map.new(stop_ids, fn stop_id ->
          {stop_id, Factories.Stops.Stop.build(:stop, %{id: stop_id})}
        end)

      %{route: route, polyline: polyline, stops_by_id: stops_by_id, stop_ids: stop_ids}
    end

    test "converts integer typicality to atom", %{
      route: route,
      polyline: polyline,
      stops_by_id: stops_by_id,
      stop_ids: stop_ids
    } do
      pattern =
        Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
          route_id: route.id,
          representative_trip_polyline: polyline,
          typicality: 1,
          stop_ids: stop_ids,
          direction_id: 0
        })

      expect(
        GTFSRouteBranching.Mock,
        :calculate,
        fn _route, _direction_id, _canon_stop_ids, system_data ->
          route_patterns = system_data.route_patterns

          for {_id, normalized_pattern} <- route_patterns do
            assert normalized_pattern.typicality == :typical,
                   "Expected typicality to be converted to :typical atom, got: #{inspect(normalized_pattern.typicality)}"
          end

          {nil, nil, []}
        end
      )

      get_segments(route, 0, [], stops_by_id, [pattern], [])
    end

    test "handles all valid typicality values", %{
      route: route,
      polyline: polyline,
      stops_by_id: stops_by_id,
      stop_ids: stop_ids
    } do
      typicality_mapping = %{
        1 => :typical,
        2 => :deviation,
        3 => :atypical,
        4 => :diversion,
        5 => :canonical_only
      }

      for {input_typicality, expected_atom} <- typicality_mapping do
        expect(
          GTFSRouteBranching.Mock,
          :calculate,
          fn _route, _direction_id, _canon_stop_ids, system_data ->
            route_patterns = system_data.route_patterns

            for {_id, normalized_pattern} <- route_patterns do
              assert normalized_pattern.typicality == expected_atom,
                     "Expected typicality #{input_typicality} to convert to #{expected_atom}, got: #{inspect(normalized_pattern.typicality)}"
            end

            {nil, nil, []}
          end
        )

        pattern =
          Factories.RoutePatterns.RoutePattern.build(:route_pattern, %{
            route_id: route.id,
            representative_trip_polyline: polyline,
            typicality: input_typicality,
            stop_ids: stop_ids,
            direction_id: 0
          })

        get_segments(route, 0, [], stops_by_id, [pattern], [])
      end
    end
  end
end
