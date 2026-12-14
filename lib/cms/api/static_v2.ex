defmodule CMS.Api.StaticV2 do
  @moduledoc """
  Static responses for the upcoming v2 (multilingual) CMS API. Never calls the CMS.

  Requests are expected in the v2 URL format, where English has no language:

    * Views (anything under `/cms/`) take the language as either the last path
      segment, e.g. `/cms/news/es`, or a `lang` param, e.g. `/cms/news?lang=es`.
    * Nodes are prefixed with the language, e.g. `/es/news/2018/news-entry`.

  For each request, the language is parsed out of the URL and the English
  response is fetched from `CMS.Api.Static`, including all of its filtering,
  redirects, and errors. For non-English requests, every title in that
  response gets the language's name appended, e.g. "Ride the T - Spanish",
  so the English fixtures stand in for translations in every locale. Redirects
  point to the page in the requested language, e.g. `/es/news/date/title`.
  """

  alias CMS.Api.Static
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
    {base_path, base_params, lang} = parse_locale(path, params)
    response = Static.view(base_path, base_params)

    if lang == Locales.default_locale_code() do
      response
    else
      add_locale(response, lang)
    end
  end

  @impl true
  defdelegate preview(node_id, revision_id), to: Static

  defp parse_locale("/cms/" <> _ = path, params) do
    {param_lang, params} = pop_lang_param(params)
    {rest, last_segment} = split_last_segment(path)

    cond do
      locale?(last_segment) -> {rest, params, last_segment}
      locale?(param_lang) -> {path, params, param_lang}
      true -> {path, params, Locales.default_locale_code()}
    end
  end

  defp parse_locale("/" <> rest = path, params) do
    case String.split(rest, "/", parts: 2) do
      [lang, node_path] ->
        if locale?(lang),
          do: {"/" <> node_path, params, lang},
          else: {path, params, Locales.default_locale_code()}

      _ ->
        {path, params, Locales.default_locale_code()}
    end
  end

  defp parse_locale(path, params), do: {path, params, Locales.default_locale_code()}

  defp locale?(lang), do: is_binary(lang) and Locales.locale?(lang)

  defp split_last_segment(path) do
    {rest, [last]} = path |> String.split("/") |> Enum.split(-1)
    {Enum.join(rest, "/"), last}
  end

  defp pop_lang_param(params) when is_list(params), do: Keyword.pop(params, :lang)

  defp pop_lang_param(params) when is_map(params) do
    {string_key_lang, params} = Map.pop(params, "lang")
    {atom_key_lang, params} = Map.pop(params, :lang)
    {string_key_lang || atom_key_lang, params}
  end

  defp pop_lang_param(params), do: {nil, params}

  defp add_locale({:ok, body}, lang),
    do: {:ok, add_locale_to_body(body, " - " <> Map.get(@language_names, lang, lang))}

  # Redirects point to the page in the requested language.
  defp add_locale({:error, {:redirect, code, [to: "/" <> _ = to]}}, lang),
    do: {:error, {:redirect, code, [to: "/" <> lang <> to]}}

  defp add_locale(response, _lang), do: response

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
