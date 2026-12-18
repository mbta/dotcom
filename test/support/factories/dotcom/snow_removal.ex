defmodule Test.Support.Factories.Dotcom.SnowRemoval do
  @moduledoc """
  Module for generating sample snow-removal entities
  """
  use ExMachina

  alias Test.Support.FactoryHelpers

  def snow_removal_row_factory do
    %{
      "Bus stop ID" => FactoryHelpers.build(:id),
      "Department Name" => Faker.Commerce.department(),
      "Snow Removal Owner" => Faker.Address.city(),
      "Phone Number" => Faker.Phone.EnUs.phone(),
      "Website" => Faker.Internet.url()
    }
  end
end
