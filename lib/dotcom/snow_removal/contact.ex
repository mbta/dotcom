defmodule Dotcom.SnowRemoval.Contact do
  @moduledoc """
  A struct representing the information parsed from the snow removal
  spreadsheet. Keeps track of what entity (e.g. "City of Boston",
  "Town of Arlington", "MBTA") is responsible for snow-clearing
  per-bus-stop, and a bunch of contact info for those entities.
  """

  defstruct [:contact_name, :department_name, :mbta_responsible?, :phone_number, :website]

  @type t() :: %__MODULE__{
          contact_name: String.t() | nil,
          department_name: String.t() | nil,
          mbta_responsible?: boolean(),
          phone_number: String.t() | nil,
          website: String.t() | nil
        }

  def from_csv_row(%{
        "Bus stop ID" => bus_stop_id,
        "Snow Removal Owner" => "MBTA"
      }) do
    {bus_stop_id, mbta_contact(responsible?: true)}
  end

  def from_csv_row(%{
        "Bus stop ID" => bus_stop_id,
        "Department Name" => department_name,
        "Phone Number" => phone_number,
        "Snow Removal Owner" => contact_name,
        "Website" => website
      }) do
    {bus_stop_id,
     %__MODULE__{
       department_name: department_name |> nil_if_empty(),
       contact_name: contact_name |> nil_if_empty(),
       mbta_responsible?: false,
       phone_number: phone_number |> nil_if_empty(),
       website: website |> nil_if_empty()
     }}
  end

  defp nil_if_empty(""), do: nil
  defp nil_if_empty(str), do: str

  def mbta_contact(opts \\ []) do
    mbta_responsible? = opts |> Keyword.get(:responsible?, false)

    %__MODULE__{
      department_name: "Customer Service",
      contact_name: "MBTA",
      mbta_responsible?: mbta_responsible?,
      phone_number: "617-222-3200",
      website: "/customer-support"
    }
  end
end
