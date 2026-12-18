defmodule Dotcom.SnowRemoval.Entity do
  defstruct [:department_name, :owner, :mbta_responsible?, :phone_number, :website]

  @type t() :: %__MODULE__{
          department_name: String.t() | nil,
          mbta_responsible?: boolean(),
          owner: String.t() | nil,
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
        "Snow Removal Owner" => owner,
        "Website" => website
      }) do
    {bus_stop_id,
     %__MODULE__{
       department_name: department_name,
       owner: owner,
       mbta_responsible?: false,
       phone_number: phone_number,
       website: website
     }}
  end

  def mbta_contact(opts \\ []) do
    mbta_responsible? = opts |> Keyword.get(:responsible?, false)

    %__MODULE__{
      department_name: "Customer Service",
      owner: "MBTA",
      mbta_responsible?: mbta_responsible?,
      phone_number: "617-222-3200",
      website: "/customer-support"
    }
  end
end
