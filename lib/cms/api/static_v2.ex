defmodule CMS.Api.StaticV2 do
  @moduledoc """
  Static responses for the upcoming v2 (multilingual) CMS API. Never calls the CMS.

  Requests are expected in the v2 URL format described in `CMS.Api.LocalizedPath`:
  views carry a language argument and nodes carry a language prefix.

  For each request, the language is parsed out of the URL and then:

    1. If a translated fixture exists at `priv/cms/v2/<lang><path>.json`
       (e.g. `priv/cms/v2/es/news/2018/news-entry.json`), it is returned as is.
    2. Otherwise, the request falls back to the English response from
       `CMS.Api.Static`, the way Drupal falls back to the untranslated content.
       Redirects to nodes keep the requested language prefix.
  """

  alias CMS.Api.{LocalizedPath, Static}
  alias Dotcom.Locales

  @behaviour CMS.Api.Behaviour

  @impl true
  def view(path, params) do
    {base_path, base_params, lang} = LocalizedPath.parse(path, params)

    case translated_fixture(base_path, lang) do
      {:ok, response} -> {:ok, response}
      :error -> base_path |> Static.view(base_params) |> localize_redirect(base_path, lang)
    end
  end

  @impl true
  defdelegate preview(node_id, revision_id), to: Static

  @doc "Directory holding translated fixtures, one subdirectory per language."
  @spec fixtures_root() :: String.t()
  def fixtures_root do
    Application.get_env(
      :dotcom,
      :cms_static_v2_fixtures_root,
      Path.expand("../../../priv/cms/v2", __DIR__)
    )
  end

  defp translated_fixture(path, lang) do
    with false <- lang == Locales.default_locale_code(),
         false <- ".." in Path.split(path),
         {:ok, body} <- File.read(Path.join([fixtures_root(), lang, path <> ".json"])) do
      {:ok, Jason.decode!(body)}
    else
      _ -> :error
    end
  end

  defp localize_redirect({:error, {:redirect, code, [to: to]}}, path, lang) do
    if LocalizedPath.view?(path) do
      {:error, {:redirect, code, [to: to]}}
    else
      {:error, {:redirect, code, [to: LocalizedPath.localize_node(to, lang)]}}
    end
  end

  defp localize_redirect(response, _path, _lang), do: response
end
