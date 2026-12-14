defmodule CMS.Api.StaticV2 do
  @moduledoc """
  Static responses for the upcoming v2 (multilingual) CMS API. Never calls the CMS.

  Requests are expected in the v2 URL format described in `CMS.Api.LocalizedPath`:
  views carry a language argument and nodes carry a language prefix.

  For each request, the language is parsed out of the URL and the English
  response is fetched from `CMS.Api.Static`, including all of its filtering,
  redirects, and errors. For non-English requests, every title in that
  response gets the language's name appended, e.g. "Ride the T - Spanish",
  so the English fixtures stand in for translations in every locale.
  """

  alias CMS.Api.{LocalizedPath, Static}
  alias Dotcom.Locales

  @behaviour CMS.Api.Behaviour

  @language_names %{
    "es" => "Spanish",
    "pt-BR" => "Portuguese",
    "zh-CN" => "Chinese (Simplified)",
    "zh-TW" => "Chinese (Traditional)",
    "ht" => "Haitian Creole",
    "fr-FR" => "French",
    "vi" => "Vietnamese"
  }

  @title_fields ~w(
    title
    ts_title
    ss_field_url_title
    field_title_card_title
    field_subtitle
    field_topic_title
    field_sub_topic_title
    field_files_grid_title
  )

  @impl true
  def view(path, params) do
    {base_path, base_params, lang} = LocalizedPath.parse(path, params)
    response = Static.view(base_path, base_params)

    if lang == Locales.default_locale_code() do
      response
    else
      add_locale(response, " - " <> Map.get(@language_names, lang, lang))
    end
  end

  @impl true
  defdelegate preview(node_id, revision_id), to: Static

  defp add_locale({:ok, body}, suffix), do: {:ok, add_locale_to_body(body, suffix)}
  defp add_locale(response, _suffix), do: response

  # This adds the locale suffix to titles within the body of the response
  defp add_locale_to_body(map, suffix) when is_map(map) do
    Map.new(map, fn
      {key, value} when key in @title_fields -> {key, add_locale_to_title(value, suffix)}
      {key, value} -> {key, add_locale_to_body(value, suffix)}
    end)
  end

  defp add_locale_to_body(list, suffix) when is_list(list),
    do: Enum.map(list, &add_locale_to_body(&1, suffix))

  defp add_locale_to_body(other, _suffix), do: other

  # Titles are either plain strings or Drupal's [%{"value" => title}] format.
  defp add_locale_to_title(title, suffix) when is_binary(title) and title != "",
    do: title <> suffix

  defp add_locale_to_title(values, suffix) when is_list(values) do
    Enum.map(values, fn
      %{"value" => title} = value -> %{value | "value" => add_locale_to_title(title, suffix)}
      other -> other
    end)
  end

  defp add_locale_to_title(other, _suffix), do: other
end
