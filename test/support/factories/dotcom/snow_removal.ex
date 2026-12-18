defmodule Test.Support.Factories.Dotcom.SnowRemoval.Entity do
  @moduledoc """
  Module for generating sample snow-removal entities
  """
  alias Test.Support.FactoryHelpers
  use ExMachina

  def snow_removal_row_factory do
    %{
      "Bus stop ID" => FactoryHelpers.build(:id),
      "Department Name" => Faker.Commerce.department(),
      "Snow Removal Owner" => Faker.Address.city(),
      "Phone Number" => Faker.Phone.EnUs.phone(),
      "Website" => Faker.Internet.url()
    }
  end

  def snow_removal_entity_factory do
    %Dotcom.SnowRemoval.Entity{
      department_name: Faker.Commerce.department(),
      owner: Faker.Address.city(),
      phone_number: Faker.Phone.EnUs.phone(),
      website: Faker.Internet.url()
    }
  end
end
