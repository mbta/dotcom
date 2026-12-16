defmodule DotcomWeb.Components.FareCardTest do
  use ExUnit.Case, async: true

  import DotcomWeb.Components.FareCard
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import Test.Support.Factories.Routes.Route

  describe "fare_card/1 for ferries" do
    test "East Boston displays its accepted media without cash and preserves prices" do
      html = render_ferry("Boat-EastBoston")
      full_fare = Floki.find(html, ".c-fare-card--ferry .border-b-2")

      assert full_fare |> Floki.find("p") |> Floki.text() |> String.trim() ==
               "with mTicket App, paper ferry ticket, or contactless payment"

      refute full_fare |> Floki.text() =~ "cash"
      assert_prices_and_reduced_fare(html, "$2.40", "$1.10")
    end

    test "Winthrop displays cash among its accepted media and preserves prices" do
      html = render_ferry("Boat-F6")
      full_fare = Floki.find(html, ".c-fare-card--ferry .border-b-2")

      assert full_fare |> Floki.find("p") |> Floki.text() |> String.trim() ==
               "with mTicket App, paper ferry ticket, contactless payment, or cash"

      refute full_fare |> Floki.text() =~ "Rowes Wharf"
      assert_prices_and_reduced_fare(html, "$6.50", "$3.25")
    end

    test "Hingham and Hull card qualifies cash acceptance for Rowes Wharf" do
      html = render_ferry("Boat-F2H")
      full_fare = Floki.find(html, ".c-fare-card--ferry .border-b-2")

      assert full_fare |> Floki.find("p") |> Floki.text() =~
               "with mTicket App, paper ferry ticket, contactless payment, or cash"

      assert html |> Floki.find(".c-fare-card__note") |> Floki.text() =~
               "Cash is not accepted on Hingham–Rowes Wharf boats."

      assert_prices_and_reduced_fare(html, "$9.75", "$4.85")
    end

    test "Rowes Wharf fare does not advertise cash" do
      html = render_ferry("Boat-F1")
      full_fare = Floki.find(html, ".c-fare-card--ferry .border-b-2")

      assert full_fare |> Floki.find("p") |> Floki.text() |> String.trim() ==
               "with mTicket App, paper ferry ticket, or contactless payment"

      refute full_fare |> Floki.text() =~ "cash"
      assert_prices_and_reduced_fare(html, "$9.75", "$4.85")
    end

    test "logs an unsupported ferry route and renders nothing" do
      log =
        capture_log([format: "$level $message\n", colors: [enabled: false]], fn ->
          assert render_ferry("Boat-Unsupported") == []
        end)

      assert log =~
               "warning module=Fares.Repo error=unsupported_route route=Boat-Unsupported\n"
    end
  end

  defp render_ferry(id) do
    route = build(:ferry_route, id: id)

    render_component(&fare_card/1, %{route: route})
    |> Floki.parse_fragment!()
  end

  defp assert_prices_and_reduced_fare(html, full_price, reduced_price) do
    assert html |> Floki.find(".c-fare-card--ferry h4") |> Enum.map(&Floki.text/1) ==
             [full_price, reduced_price]

    reduced_fare =
      Floki.find(html, ".c-fare-card--ferry .c-multi-column__column:not(.border-b-2)")

    assert reduced_fare |> Floki.text() =~ "with reduced fare card"

    assert reduced_fare |> Floki.find("a[href='/fares/reduced']") |> Floki.text() ==
             "Learn more about reduced fares"
  end
end
