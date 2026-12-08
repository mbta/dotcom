defmodule CMS.Api.StaticV2Test do
  # Not async: overrides the fixtures root in application env.
  use ExUnit.Case, async: false

  alias CMS.Api.{Static, StaticV2}

  describe "view/2" do
    test "serves the English fixture for English requests" do
      assert StaticV2.view("/cms/events/en", []) == Static.view("/cms/events", [])

      assert StaticV2.view("/news/2018/news-entry", %{}) ==
               Static.view("/news/2018/news-entry", %{})
    end

    test "falls back to the English fixture when there is no translation" do
      assert StaticV2.view("/cms/news/es", id: 3519) == Static.view("/cms/news", id: 3519)

      assert StaticV2.view("/es/news/2018/news-entry", %{}) ==
               Static.view("/news/2018/news-entry", %{})
    end

    test "keeps the language prefix on node redirects but not view paths" do
      assert StaticV2.view("/es/news/redirected-url", %{}) ==
               {:error, {:redirect, 301, [to: "/es/news/date/title"]}}

      assert StaticV2.view("/news/redirected-url", %{}) ==
               {:error, {:redirect, 301, [to: "/news/date/title"]}}
    end

    test "returns not_found for unknown paths in any language" do
      assert StaticV2.view("/es/does-not-exist", %{}) == {:error, :not_found}
    end
  end

  describe "view/2 with translated fixtures" do
    setup do
      root = Path.join(System.tmp_dir!(), "static_v2_#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join([root, "es", "cms"]))
      File.mkdir_p!(Path.join([root, "es", "news", "2018"]))
      File.write!(Path.join([root, "es", "cms", "events.json"]), ~s([{"title": "Eventos"}]))

      File.write!(
        Path.join([root, "es", "news", "2018", "news-entry.json"]),
        ~s({"title": "Noticia"})
      )

      Application.put_env(:dotcom, :cms_static_v2_fixtures_root, root)

      on_exit(fn ->
        Application.delete_env(:dotcom, :cms_static_v2_fixtures_root)
        File.rm_rf!(root)
      end)
    end

    test "serves the translated fixture for views and nodes" do
      assert StaticV2.view("/cms/events/es", []) == {:ok, [%{"title" => "Eventos"}]}
      assert StaticV2.view("/es/news/2018/news-entry", %{}) == {:ok, %{"title" => "Noticia"}}
    end

    test "does not serve translated fixtures to other languages" do
      assert StaticV2.view("/cms/events/en", []) == Static.view("/cms/events", [])
      assert StaticV2.view("/cms/events/vi", []) == Static.view("/cms/events", [])
    end
  end
end
