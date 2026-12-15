defmodule Dotcom.SnowRemoval.Entity do
  defstruct [:department_name, :owner, :phone_number, :website]

  @type t() :: %__MODULE__{
          department_name: String.t() | nil,
          owner: String.t() | nil,
          phone_number: String.t() | nil,
          website: String.t() | nil
        }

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
       phone_number: phone_number,
       website: website
     }}
  end
end
