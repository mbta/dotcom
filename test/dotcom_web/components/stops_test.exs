defmodule DotcomWeb.Components.Stops.HeaderTest do
  use ExUnit.Case

  import Phoenix.LiveViewTest
  import DotcomWeb.Components.Stops, only: [snow_removal_amenity: 1]

  alias Test.Support.Factories.{Dotcom.SnowRemoval, Stops.Stop}

  describe "snow_removal_amenity/1" do
    test "shows entity name and contact info for the party responsible for snow-removal when available" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row)

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == row["Snow Removal Owner"]
      refute node_is_link?(document, "snow-removal:contact-name")

      assert text_for_node(document, "snow-removal:department") == row["Department Name"]
      assert href_for_node(document, "snow-removal:department") == row["Website"]

      assert text_for_node(document, "snow-removal:phone") == row["Phone Number"]
      assert href_for_node(document, "snow-removal:phone") == "tel:#{row["Phone Number"]}"
    end

    test "shows MBTA contact info when the MBTA is responsible for snow-removal" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Snow Removal Owner" => "MBTA"})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:contact-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "shows MBTA contact info when there is no documented snow-removal party" do
      # Exercise
      document = parsed_amenity_card_for_row(nil)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:contact-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "uses the owner name as the link text if the department name is missing" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Department Name" => ""})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == row["Snow Removal Owner"]
      assert href_for_node(document, "snow-removal:contact-name") == row["Website"]

      refute node_exists?(document, "snow-removal:department")
    end

    test "moves the department name to the owner name spot and hides the department name field if department name is missing" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Snow Removal Owner" => ""})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == row["Department Name"]
      assert href_for_node(document, "snow-removal:contact-name") == row["Website"]

      refute node_exists?(document, "snow-removal:department")
    end

    test "shows MBTA contact info if the owner and department name are both missing" do
      # Setup
      row =
        SnowRemoval.build(:snow_removal_row, %{
          "Snow Removal Owner" => "",
          "Department Name" => ""
        })

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:contact-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "hides the phone number field if it's missing" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Phone Number" => ""})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      refute node_exists?(document, "snow-removal:phone")
    end

    test "renders department name as non-link text if the website is missing" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Website" => ""})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:department") == row["Department Name"]
      refute node_is_link?(document, "snow-removal:department")
    end

    test "shows MBTA contact info if the website and phone number are both missing" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Phone Number" => "", "Website" => ""})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:contact-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:contact-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "shows generic text for the 'responsibility' blurb for regular snow removal entities" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row)

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "At most bus stops, the city or town is responsible for either clearing snow or enforcing snow removal."
    end

    test "shows a specific guarantee as the 'responsibility' blurb when the MBTA is the snow removal row" do
      # Setup
      row = SnowRemoval.build(:snow_removal_row, %{"Snow Removal Owner" => "MBTA"})

      # Exercise
      document = parsed_amenity_card_for_row(row)

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "Within 24 hours of the end of snowfall, MBTA crews clear snow and ice from stops along the Silver Line and frequent bus routes."
    end

    test "shows generic text for the 'responsibility' blurb for missing snow removal entities" do
      # Exercise
      document = parsed_amenity_card_for_row(nil)

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "At most bus stops, the city or town is responsible for either clearing snow or enforcing snow removal."
    end
  end

  defp parsed_amenity_card_for_row(csv_row) do
    snow_removal_contact =
      case csv_row do
        nil -> nil
        _ -> csv_row |> Dotcom.SnowRemoval.Contact.from_csv_row() |> elem(1)
      end

    render_component(&snow_removal_amenity/1, %{
      open: true,
      stop: Stop.build(:stop),
      snow_removal: snow_removal_contact
    })
    |> Floki.parse_document!()
  end

  defp text_for_node(document, data_test) do
    document |> Floki.find("[data-test=\"#{data_test}\"]") |> Floki.text() |> String.trim()
  end

  defp href_for_node(document, data_test) do
    [href] = document |> Floki.find("[data-test=\"#{data_test}\"]") |> Floki.attribute("href")
    href
  end

  defp node_is_link?(document, data_test) do
    document
    |> Floki.find("[data-test=\"#{data_test}\"]")
    |> Floki.attribute("href")
    |> Enum.any?()
  end

  defp node_exists?(document, data_test) do
    document |> Floki.find("[data-test=\"#{data_test}\"]") |> Enum.any?()
  end
end
