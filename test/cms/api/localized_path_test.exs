defmodule CMS.Api.LocalizedPathTest do
  use ExUnit.Case, async: true

  import CMS.Api.LocalizedPath

  describe "localize/4 with the :path strategy" do
    test "appends the language to view paths, except for English" do
      assert localize("/cms/teasers/any/any", [], "es", :path) == {"/cms/teasers/any/any/es", []}
      assert localize("/cms/events", %{}, "en", :path) == {"/cms/events", %{}}
    end

    test "prefixes node paths, except for English" do
      assert localize("/news/2018/news-entry", %{}, "pt-BR", :path) ==
               {"/pt-BR/news/2018/news-entry", %{}}

      assert localize("/news/2018/news-entry", %{}, "en", :path) ==
               {"/news/2018/news-entry", %{}}
    end
  end

  describe "localize/4 with the :query strategy" do
    test "adds a lang param to views, keeping the param shape" do
      assert localize("/cms/news", [id: 1], "es", :query) == {"/cms/news", [id: 1, lang: "es"]}

      assert localize("/cms/teasers", %{type: [:event]}, "es", :query) ==
               {"/cms/teasers", %{"lang" => "es", type: [:event]}}
    end

    test "does not add a lang param for English" do
      assert localize("/cms/news", [id: 1], "en", :query) == {"/cms/news", [id: 1]}
    end

    test "still prefixes node paths" do
      assert localize("/person", %{}, "es", :query) == {"/es/person", %{}}
    end
  end

  describe "parse/3" do
    test "round-trips every locale through both strategies" do
      for lang <- Dotcom.Locales.locale_codes(),
          strategy <- [:path, :query],
          {path, params} <- [
            {"/cms/teasers/any/any", %{type: [:event]}},
            {"/cms/news", [id: 1]},
            {"/news/2018/news-entry", %{}}
          ] do
        {localized_path, localized_params} = localize(path, params, lang, strategy)

        assert parse(localized_path, localized_params, strategy) == {path, params, lang}
      end
    end

    test "treats requests without a language as English" do
      assert parse("/cms/teasers/guides/red", [], :path) == {"/cms/teasers/guides/red", [], "en"}
      assert parse("/cms/news", [id: 1], :query) == {"/cms/news", [id: 1], "en"}
      assert parse("/esplanade", %{}, :path) == {"/esplanade", %{}, "en"}
    end
  end
end
