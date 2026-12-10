defmodule CMS.Api.StaticV2 do
  @moduledoc """
  Static responses for the upcoming v2 (multilingual) CMS API. Never calls the CMS.

  Requests are expected in the v2 URL format described in `CMS.Api.LocalizedPath`:
  views carry a language argument and nodes carry a language prefix.

  For each request, the language is parsed out of the URL and the English
  response is fetched from `CMS.Api.Static`, including all of its filtering,
  redirects, and errors. Then, any item in that response with a translation
  is swapped for its translation, matched by `nid`. Untranslated items stay in
  English, the way Drupal falls back to the untranslated content.

  Translations live at `priv/cms/v2/<lang><path>.json`, using the request path
  without the language. For example:

    * `priv/cms/v2/es/cms/news.json` - a list of Spanish news entries, used by
      `/cms/news/es` requests whatever their params
    * `priv/cms/v2/es/news/2018/news-entry.json` - a single Spanish news entry,
      used by `/es/news/2018/news-entry`

  Each translation must have the same `nid` as the English item it replaces.
  """

  alias CMS.Api.{LocalizedPath, Static}
  alias Dotcom.Locales

  @behaviour CMS.Api.Behaviour

  @fixtures_root Path.expand("../../../priv/cms/v2", __DIR__)

  @impl true
  def view(path, params) do
    {base_path, base_params, lang} = LocalizedPath.parse(path, params)

    base_path
    |> Static.view(base_params)
    |> translate(translations(base_path, lang))
  end

  @impl true
  defdelegate preview(node_id, revision_id), to: Static

  defp translate({:ok, items}, translations) when is_list(items) do
    {:ok, Enum.map(items, &Map.get(translations, nid(&1), &1))}
  end

  defp translate({:ok, item}, translations) when is_map(item) do
    {:ok, Map.get(translations, nid(item), item)}
  end

  defp translate(response, _translations), do: response

  # Translations for the path, keyed by nid. Empty for English or when there's no file.
  defp translations(path, lang) do
    with false <- lang == Locales.default_locale_code(),
         false <- ".." in Path.split(path),
         {:ok, body} <- File.read(Path.join([@fixtures_root, lang, path <> ".json"])) do
      body |> Jason.decode!() |> List.wrap() |> Map.new(&{nid(&1), &1}) |> Map.delete(nil)
    else
      _ -> %{}
    end
  end

  # Most responses wrap the nid as [%{"value" => 123}]; teasers use a plain "123".
  defp nid(%{"nid" => [%{"value" => nid}]}), do: nid
  defp nid(%{"nid" => nid}), do: nid
  defp nid(_), do: nil
end
