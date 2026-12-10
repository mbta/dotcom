defmodule CMS.Api.StaticV2Test do
  use ExUnit.Case, async: true

  alias CMS.Api.{LocalizedPath, Static, StaticV2}

  @spanish_title "Noticia de ejemplo (placeholder)"

  # Builds requests with the configured :cms_lang_strategy, so these tests pass
  # whether views take the language as a path segment or a ?lang= param.
  defp view(path, params, lang) do
    {localized_path, localized_params} = LocalizedPath.localize(path, params, lang)
    StaticV2.view(localized_path, localized_params)
  end

  defp titles({:ok, items}) when is_list(items), do: Enum.map(items, &title/1)
  defp title(%{"title" => [%{"value" => title}]}), do: title

  describe "view/2" do
    test "serves English for English requests" do
      assert view("/cms/news", [id: 3519], "en") == Static.view("/cms/news", id: 3519)
      assert view("/news/2018/news-entry", %{}, "en") == Static.view("/news/2018/news-entry", %{})
    end

    test "serves the translation of a filtered view" do
      assert view("/cms/news", [id: 3519], "es") |> titles() == [@spanish_title]
    end

    test "serves the translation of a node" do
      assert {:ok, %{"title" => [%{"value" => @spanish_title}]}} =
               view("/news/2018/news-entry", %{}, "es")
    end

    test "falls back to English for untranslated items" do
      assert view("/cms/news", [id: 3518], "es") == Static.view("/cms/news", id: 3518)
      assert view("/cms/news", [id: 3519], "vi") == Static.view("/cms/news", id: 3519)

      {:ok, english} = Static.view("/cms/news", migration_id: "multiple-records")
      [_ | english_rest] = titles({:ok, english})

      assert view("/cms/news", [migration_id: "multiple-records"], "es") |> titles() ==
               [@spanish_title | english_rest]
    end

    test "returns the English redirects and errors from Static" do
      assert view("/news/redirected-url", %{}, "es") == Static.view("/news/redirected-url", %{})
      assert view("/does-not-exist", %{}, "es") == {:error, :not_found}
    end
  end
end
