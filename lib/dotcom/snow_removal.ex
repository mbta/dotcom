defmodule Dotcom.SnowRemoval do
  @moduledoc """
  Snow removal information for bus stops. The spreadsheet is loaded once at
  application startup into `:persistent_term`.
  """

  alias Dotcom.SnowRemoval.Contact

  @filename "snow-removal.csv"
  @key {__MODULE__, :rows}

  @doc """
  Loads the spreadsheet into `:persistent_term`. Called at application startup.
  """
  @spec load() :: :ok
  def load() do
    rows =
      :dotcom
      |> Application.app_dir()
      |> Path.join("priv")
      |> Path.join("snow-removal")
      |> Path.join(@filename)
      |> File.stream!()
      |> CSV.decode!(headers: true)
      |> Map.new(&Contact.from_csv_row/1)

    :persistent_term.put(@key, rows)
  end

  @doc """
  The snow removal record for the given stop ID, if any.
  """
  @spec get(String.t()) :: Contact.t() | nil
  def get(stop_id) do
    @key
    |> :persistent_term.get(%{})
    |> Map.get(stop_id)
  end
end
