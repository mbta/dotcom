defmodule CMS.Api.StaticV2Test do
  use ExUnit.Case, async: true

  alias CMS.Api.{Static, StaticV2}

  defp titles({:ok, items}) when is_list(items), do: Enum.map(items, &title/1)
  defp title(%{"title" => [%{"value" => title}]}), do: title
  defp title(%{"title" => title}), do: title

  describe "view/2" do
    test "serves English for requests without a language" do
      assert StaticV2.view("/cms/news", id: 3519) == Static.view("/cms/news", id: 3519)

      assert StaticV2.view("/news/2018/news-entry", %{}) ==
               Static.view("/news/2018/news-entry", %{})
    end

    test "reads the view language from the last path segment or a lang param" do
      english = Static.view("/cms/news", migration_id: "multiple-records") |> titles()
      spanish = Enum.map(english, &(&1 <> " - Spanish"))

      assert StaticV2.view("/cms/news/es", migration_id: "multiple-records") |> titles() ==
               spanish

      assert StaticV2.view("/cms/news", migration_id: "multiple-records", lang: "es")
             |> titles() == spanish

      assert StaticV2.view("/cms/teasers", %{"lang" => "fr-FR", type: [:event]}) |> titles() ==
               Static.view("/cms/teasers", %{type: [:event]})
               |> titles()
               |> Enum.map(&(&1 <> " - French"))
    end

    test "reads the node language from the path prefix" do
      {:ok, %{"title" => [%{"value" => english}]}} = Static.view("/news/2018/news-entry", %{})

      assert {:ok, %{"title" => [%{"value" => spanish}]}} =
               StaticV2.view("/es/news/2018/news-entry", %{})

      assert spanish == english <> " - Spanish"
    end

    test "treats unsupported languages as part of the path" do
      assert StaticV2.view("/xx/news/2018/news-entry", %{}) == {:error, :not_found}
    end

    test "appends the language name to nested titles" do
      {:ok, %{"field_subtitle" => [%{"value" => subtitle}]}} =
        StaticV2.view("/vi/landing_page", %{})

      assert String.ends_with?(subtitle, " - Vietnamese")
    end

    test "leaves empty titles alone" do
      {:ok, english} = Static.view("/cms/whats-happening", %{})
      {:ok, spanish} = StaticV2.view("/cms/whats-happening/es", %{})
      empty_title = [Access.at(0), "field_wh_link", Access.at(0), "title"]

      assert get_in(english, empty_title) == ""
      assert get_in(spanish, empty_title) == ""
    end

    test "redirects to the page in the requested language" do
      assert StaticV2.view("/es/news/redirected-url", %{}) ==
               {:error, {:redirect, 301, [to: "/es/news/date/title"]}}

      assert StaticV2.view("/fr-FR/redirected-url", %{"a" => "b"}) ==
               {:error, {:redirect, 302, [to: "/fr-FR/different-url?a=b"]}}

      assert StaticV2.view("/news/redirected-url", %{}) ==
               Static.view("/news/redirected-url", %{})
    end

    test "returns the English errors from Static" do
      assert StaticV2.view("/es/does-not-exist", %{}) == {:error, :not_found}
    end
  end
end
