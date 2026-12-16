defmodule Dotcom.Recaptcha do
  @moduledoc """
  Verifies reCAPTCHA v2 responses against Google's `siteverify` API.

  See: https://developers.google.com/recaptcha/docs/verify
  """

  @req Application.compile_env!(:dotcom, :req_module)

  @verify_url "https://www.google.com/recaptcha/api/siteverify"

  @doc "The public site key used to render the widget."
  @spec public_key() :: String.t() | nil
  def public_key, do: Application.get_env(:dotcom, :recaptcha, [])[:public_key]

  @doc """
  Verifies a reCAPTCHA response string. Errors are returned as a list of atoms
  (with dashes in Google's error codes converted to underscores).
  """
  @spec verify(String.t()) :: {:ok, map()} | {:error, [atom()]}
  def verify(response) do
    secret = Application.get_env(:dotcom, :recaptcha, [])[:secret]

    case @req.post(@verify_url,
           form: [secret: secret, response: response],
           receive_timeout: 5_000
         ) do
      {:ok, %Req.Response{status: 200, body: %{"success" => true} = body}} ->
        {:ok, body}

      {:ok, %Req.Response{status: 200, body: %{"success" => false, "error-codes" => errors}}} ->
        {:error, Enum.map(errors, &atomize_error/1)}

      {:ok, %Req.Response{status: 200, body: %{"success" => false}}} ->
        {:error, [:challenge_failed]}

      {:ok, _} ->
        {:error, [:invalid_api_response]}

      {:error, %{reason: reason}} when is_atom(reason) ->
        {:error, [reason]}

      {:error, _} ->
        {:error, [:request_failed]}
    end
  end

  defp atomize_error(error) do
    error
    |> String.replace("-", "_")
    |> String.to_atom()
  end
end
