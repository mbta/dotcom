defmodule Fares.RepoTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Fares.{Fare, Repo}

  describe "all/0" do
    test "returns a list of the fares we know about" do
      assert is_list(Repo.all())
    end
  end

  describe "all/1" do
    test "is the same as piping all/0 through filter/2" do
      assert Repo.all(mode: :subway) == Repo.filter(Repo.all(), mode: :subway)
    end
  end

  describe "ferry_fare_for_route/3" do
    test "resolves a full one-way fare for every supported ferry route" do
      routes = [
        {"Boat-F1", :commuter_ferry_rowes},
        {"Boat-F2H", :commuter_ferry},
        {"Boat-F4", :ferry_charlestown},
        {"Boat-F6", :ferry_winthrop},
        {"Boat-F7", :ferry_winthrop},
        {"Boat-F8", :ferry_winthrop},
        {"Boat-F10", :ferry_harbor_loop},
        {"Boat-EastBoston", :ferry_east_boston},
        {"Boat-Lynn", :ferry_lynn}
      ]

      for {route_id, name} <- routes do
        assert {:ok, %Fare{mode: :ferry, name: ^name, duration: :single_trip, reduced: nil}} =
                 Repo.ferry_fare_for_route(route_id, :single_trip, nil)
      end
    end

    test "selects the requested duration rather than the first fare" do
      assert {:ok, %Fare{duration: :round_trip, reduced: nil, cents: 480}} =
               Repo.ferry_fare_for_route("Boat-EastBoston", :round_trip, nil)

      assert {:ok, %Fare{duration: :month, reduced: :student, cents: 3000}} =
               Repo.ferry_fare_for_route("Boat-F4", :month, :student)
    end

    test "selects the exact reduction status" do
      for reduced <- [:any, :student, :senior_disabled] do
        assert {:ok, %Fare{duration: :single_trip, reduced: ^reduced, cents: 110}} =
                 Repo.ferry_fare_for_route("Boat-EastBoston", :single_trip, reduced)
      end
    end

    test "distinguishes Rowes Wharf and Long Wharf/Hull payment media" do
      for duration <- [:single_trip, :round_trip] do
        assert {:ok, rowes} = Repo.ferry_fare_for_route("Boat-F1", duration, nil)
        assert {:ok, long_wharf} = Repo.ferry_fare_for_route("Boat-F2H", duration, nil)
        refute :cash in rowes.media
        assert :cash in long_wharf.media
        assert rowes.media == List.delete(long_wharf.media, :cash)
        assert rowes.cents == long_wharf.cents

        assert {:ok, rowes_reduced} = Repo.ferry_fare_for_route("Boat-F1", duration, :student)
        assert {:ok, long_reduced} = Repo.ferry_fare_for_route("Boat-F2H", duration, :student)
        assert rowes_reduced.cents == long_reduced.cents
      end
    end

    test "Rowes Wharf continues to use the commuter ferry monthly products" do
      assert {:ok, %Fare{name: :commuter_ferry, duration: :month, reduced: :student}} =
               Repo.ferry_fare_for_route("Boat-F1", :month, :student)
    end

    test "returns an explicit error for an unsupported route" do
      log =
        capture_log([format: "$level $message\n", colors: [enabled: false]], fn ->
          assert Repo.ferry_fare_for_route("Boat-Unsupported", :single_trip, nil) ==
                   {:error, :unsupported_route}
        end)

      assert log =~
               "warning module=Fares.Repo error=unsupported_route route=Boat-Unsupported\n"
    end

    test "returns an explicit error when no fare matches the requested product" do
      log =
        capture_log([format: "$level $message\n", colors: [enabled: false]], fn ->
          assert Repo.ferry_fare_for_route("Boat-EastBoston", :month, nil) ==
                   {:error, :fare_not_found}
        end)

      assert log =~
               "warning module=Fares.Repo error=fare_not_found name=ferry_east_boston duration=month reduced=\n"
    end

    test "does not choose an arbitrary fare when multiple products match" do
      log =
        capture_log([format: "$level $message\n", colors: [enabled: false]], fn ->
          assert Repo.ferry_fare_for_route("Boat-F4", :month, nil) ==
                   {:error, :ambiguous_fare}
        end)

      assert log =~
               "warning module=Fares.Repo error=ambiguous_fare name=ferry_charlestown duration=month reduced=\n"
    end
  end

  describe "filter/1" do
    @fares [
      %Fare{
        mode: :commuter_rail,
        cents: 225,
        duration: :single_trip,
        name: {:zone, "1A"},
        media: [:commuter_ticket],
        reduced: nil
      },
      %Fare{
        mode: :commuter_rail,
        cents: 225,
        duration: :single_trip,
        name: {:zone, "1A"},
        media: [:commuter_ticket],
        reduced: :student
      },
      %Fare{
        mode: :commuter_rail,
        cents: 225,
        duration: :month,
        name: {:zone, "2"},
        media: [:commuter_ticket],
        reduced: :student
      },
      %Fare{
        mode: :commuter_rail,
        cents: 625,
        duration: :month,
        name: {:zone, "3"},
        media: [:charlie_card],
        reduced: nil
      },
      %Fare{
        mode: :commuter_rail,
        cents: 1025,
        duration: :month,
        name: {:zone, "6"},
        media: [:commuter_ticket, :cash],
        reduced: nil
      },
      %Fare{
        mode: :subway,
        cents: 225,
        duration: :single_trip,
        name: :subway_charlie_card,
        media: [:charlie_card],
        reduced: nil
      },
      %Fare{
        mode: :subway,
        cents: 275,
        duration: :single_trip,
        name: :subway_ticket,
        media: [:commuter_ticket],
        reduced: nil
      },
      %Fare{
        mode: :subway,
        cents: 3000,
        duration: :month,
        name: :subway_student,
        media: [:charlie_card],
        reduced: :student
      }
    ]

    test "gives all single trip fares from a list" do
      assert Repo.filter(@fares, duration: :single_trip) == [
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: nil
               },
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: :student
               },
               %Fare{
                 mode: :subway,
                 cents: 225,
                 duration: :single_trip,
                 name: :subway_charlie_card,
                 media: [:charlie_card],
                 reduced: nil
               },
               %Fare{
                 mode: :subway,
                 cents: 275,
                 duration: :single_trip,
                 name: :subway_ticket,
                 media: [:commuter_ticket],
                 reduced: nil
               }
             ]
    end

    test "gives all zone 2 fares from a list" do
      assert Repo.filter(@fares, name: {:zone, "2"}) == [
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :month,
                 name: {:zone, "2"},
                 media: [:commuter_ticket],
                 reduced: :student
               }
             ]
    end

    test "gives all student fares from a list" do
      assert Repo.filter(@fares, reduced: :student) == [
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: :student
               },
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :month,
                 name: {:zone, "2"},
                 media: [:commuter_ticket],
                 reduced: :student
               },
               %Fare{
                 mode: :subway,
                 cents: 3000,
                 duration: :month,
                 name: :subway_student,
                 media: [:charlie_card],
                 reduced: :student
               }
             ]
    end

    test "gives all commuter ticket fares from a list" do
      assert Repo.filter(@fares, media: [:commuter_ticket]) == [
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: nil
               },
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: :student
               },
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :month,
                 name: {:zone, "2"},
                 media: [:commuter_ticket],
                 reduced: :student
               },
               %Fare{
                 mode: :subway,
                 cents: 275,
                 duration: :single_trip,
                 name: :subway_ticket,
                 media: [:commuter_ticket],
                 reduced: nil
               }
             ]
    end

    test "gives all zone 1a student fares from a list" do
      assert Repo.filter(@fares, reduced: :student, name: {:zone, "1A"}) == [
               %Fare{
                 mode: :commuter_rail,
                 cents: 225,
                 duration: :single_trip,
                 name: {:zone, "1A"},
                 media: [:commuter_ticket],
                 reduced: :student
               }
             ]
    end

    test "can filter by mode" do
      assert Repo.filter(@fares, mode: :subway) == [
               %Fare{
                 mode: :subway,
                 cents: 225,
                 duration: :single_trip,
                 name: :subway_charlie_card,
                 media: [:charlie_card],
                 reduced: nil
               },
               %Fare{
                 mode: :subway,
                 cents: 275,
                 duration: :single_trip,
                 name: :subway_ticket,
                 media: [:commuter_ticket],
                 reduced: nil
               },
               %Fare{
                 mode: :subway,
                 cents: 3000,
                 duration: :month,
                 name: :subway_student,
                 media: [:charlie_card],
                 reduced: :student
               }
             ]
    end

    test "gives fares that includes at least the provided media" do
      assert Repo.filter(@fares, mode: :commuter_rail, name: {:zone, "6"}, includes_media: :cash) ==
               [
                 %Fare{
                   mode: :commuter_rail,
                   cents: 1025,
                   duration: :month,
                   name: {:zone, "6"},
                   media: [:commuter_ticket, :cash],
                   reduced: nil
                 }
               ]
    end
  end

  describe "for_fare_class/1" do
    test "sets appropriate opts for each fare class" do
      rapid_transit_fares = Repo.for_fare_class(:rapid_transit_fare)
      assert Enum.all?(rapid_transit_fares, &(&1.mode == :subway))

      free_fares = Repo.for_fare_class(:free_fare)
      assert Enum.all?(free_fares, &(&1.name == :free_fare))

      express_bus_fares = Repo.for_fare_class(:express_bus_fare)
      assert Enum.all?(express_bus_fares, &(&1.name == :express_bus))

      local_bus_fares = Repo.for_fare_class(:local_bus_fare)
      assert Enum.all?(local_bus_fares, &(&1.name == :local_bus))

      ferry_fares = Repo.for_fare_class(:ferry_fare)
      assert Enum.all?(ferry_fares, &(&1.mode == :ferry))

      cr_fares = Repo.for_fare_class(:commuter_rail_fare)
      assert Enum.all?(cr_fares, &(&1.mode == :commuter_rail))
    end
  end
end
