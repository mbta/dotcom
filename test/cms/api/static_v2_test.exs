defmodule CMS.Api.StaticV2Test do
  use ExUnit.Case, async: true

  alias CMS.Api.{LocalizedPath, Static, StaticV2}

  # Builds requests with the configured :cms_lang_strategy, so these tests pass
  # whether views take the language as a path segment or a ?lang= param.
  defp view(path, params, lang) do
    {localized_path, localized_params} = LocalizedPath.localize(path, params, lang)
    StaticV2.view(localized_path, localized_params)
  end

  defp titles({:ok, items}) when is_list(items), do: Enum.map(items, &title/1)
  defp title(%{"title" => [%{"value" => title}]}), do: title
  defp title(%{"title" => title}), do: title

  describe "view/2" do
    test "serves English for English requests" do
      assert view("/cms/news", [id: 3519], "en") == Static.view("/cms/news", id: 3519)
      assert view("/news/2018/news-entry", %{}, "en") == Static.view("/news/2018/news-entry", %{})
    end

    test "appends the language name to titles in views" do
      english = Static.view("/cms/news", migration_id: "multiple-records") |> titles()

      assert view("/cms/news", [migration_id: "multiple-records"], "es") |> titles() ==
               Enum.map(english, &(&1 <> " - Spanish"))

      assert view("/cms/news", [migration_id: "multiple-records"], "fr-FR") |> titles() ==
               Enum.map(english, &(&1 <> " - French"))
    end

    test "appends the language name to titles in nodes" do
      {:ok, %{"title" => [%{"value" => english}]}} = Static.view("/news/2018/news-entry", %{})

      assert {:ok, %{"title" => [%{"value" => spanish}]}} =
               view("/news/2018/news-entry", %{}, "es")

      assert spanish == english <> " - Spanish"
    end

    test "appends the language name to plain string and nested titles" do
      english = Static.view("/cms/teasers", %{type: [:event]}) |> titles()

      assert view("/cms/teasers", %{type: [:event]}, "vi") |> titles() ==
               Enum.map(english, &(&1 <> " - Vietnamese"))

      {:ok, %{"field_subtitle" => [%{"value" => subtitle}]}} = view("/landing_page", %{}, "es")
      assert String.ends_with?(subtitle, " - Spanish")
    end

    test "leaves empty titles alone" do
      {:ok, english} = Static.view("/cms/whats-happening", %{})
      {:ok, spanish} = view("/cms/whats-happening", %{}, "es")

      assert get_in(english, [Access.at(0), "field_wh_link", Access.at(0), "title"]) == ""
      assert get_in(spanish, [Access.at(0), "field_wh_link", Access.at(0), "title"]) == ""
    end

    test "returns the English redirects and errors from Static" do
      assert view("/news/redirected-url", %{}, "es") == Static.view("/news/redirected-url", %{})
      assert view("/does-not-exist", %{}, "es") == {:error, :not_found}
    end
  end
end
