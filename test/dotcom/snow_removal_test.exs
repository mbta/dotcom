defmodule Dotcom.SnowRemovalTest do
  use ExUnit.Case, async: true

  alias Dotcom.SnowRemoval
  alias Dotcom.SnowRemoval.Entity

  test "get/1 reads the records loaded at startup" do
    assert %Entity{owner: "Town of Arlington"} = SnowRemoval.get("2466")
    assert SnowRemoval.get("nonexistent") == nil
  end
end
