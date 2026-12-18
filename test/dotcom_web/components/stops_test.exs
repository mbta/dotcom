defmodule DotcomWeb.Components.Stops.HeaderTest do
  use ExUnit.Case

  import Phoenix.LiveViewTest
  import DotcomWeb.Components.Stops, only: [snow_removal_amenity: 1]

  alias Dotcom.SnowRemoval
  alias Test.Support.Factories.{Dotcom.SnowRemoval.Entity, Stops.Stop}

  describe "snow_removal_amenity/1" do
    test "shows entity name and contact info for the party responsible for snow-removal when available" do
      # Setup
      entity = Entity.build(:snow_removal_row)

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == entity["Snow Removal Owner"]
      refute node_is_link?(document, "snow-removal:owner-name")

      assert text_for_node(document, "snow-removal:department") == entity["Department Name"]
      assert href_for_node(document, "snow-removal:department") == entity["Website"]

      assert text_for_node(document, "snow-removal:phone") == entity["Phone Number"]
      assert href_for_node(document, "snow-removal:phone") == "tel:#{entity["Phone Number"]}"
    end

    test "shows MBTA contact info when the MBTA is responsible for snow-removal" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Snow Removal Owner" => "MBTA"})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:owner-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "shows MBTA contact info when there is no documented snow-removal party" do
      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: nil
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:owner-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "uses the owner name as the link text if the department name is missing" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Department Name" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == entity["Snow Removal Owner"]
      assert href_for_node(document, "snow-removal:owner-name") == entity["Website"]

      refute node_exists?(document, "snow-removal:department")
    end

    test "moves the department name to the owner name spot and hides the department name field if department name is missing" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Snow Removal Owner" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == entity["Department Name"]
      assert href_for_node(document, "snow-removal:owner-name") == entity["Website"]

      refute node_exists?(document, "snow-removal:department")
    end

    test "shows MBTA contact info if the owner and department name are both missing" do
      # Setup
      entity =
        Entity.build(:snow_removal_row, %{"Snow Removal Owner" => "", "Department Name" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:owner-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "hides the phone number field if it's missing" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Phone Number" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      refute node_exists?(document, "snow-removal:phone")
    end

    test "renders department name as non-link text if the website is missing" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Website" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:department") == entity["Department Name"]
      refute node_is_link?(document, "snow-removal:department")
    end

    test "shows MBTA contact info if the website and phone number are both missing" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Phone Number" => "", "Website" => ""})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:owner-name") == "MBTA"
      refute node_is_link?(document, "snow-removal:owner-name")

      assert text_for_node(document, "snow-removal:department") == "Customer Service"
      assert href_for_node(document, "snow-removal:department") == "/customer-support"

      assert text_for_node(document, "snow-removal:phone") == "617-222-3200"
      assert href_for_node(document, "snow-removal:phone") == "tel:617-222-3200"
    end

    test "shows generic text for the 'responsibility' blurb for regular snow removal entities" do
      # Setup
      entity = Entity.build(:snow_removal_row)

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "At most bus stops, the city or town is responsible for either clearing snow or enforcing snow removal."
    end

    test "shows a specific guarantee as the 'responsibility' blurb when the MBTA is the snow removal entity" do
      # Setup
      entity = Entity.build(:snow_removal_row, %{"Snow Removal Owner" => "MBTA"})

      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: entity |> SnowRemoval.Entity.from_csv_row() |> elem(1)
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "Within 24 hours of the end of snowfall, MBTA crews clear snow and ice from stops along the Silver Line and frequent bus routes."
    end

    test "shows generic text for the 'responsibility' blurb for missing snow removal entities" do
      # Exercise
      document =
        render_component(&snow_removal_amenity/1, %{
          open: true,
          stop: Stop.build(:stop),
          snow_removal: nil
        })
        |> Floki.parse_document!()

      # Verify
      assert text_for_node(document, "snow-removal:responsibility") ==
               "At most bus stops, the city or town is responsible for either clearing snow or enforcing snow removal."
    end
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
