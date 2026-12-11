if Mix.env() in [:dev, :test] do
  defmodule Mix.Tasks.Export.HeaderFooter do
    @moduledoc """

    mix export.header_footer

    Exports the HTML, CSS, JavaScript, fonts, and images needed to render the website header and footer as a .zip file. List of files (hashes subject to change):

    - fonts/
        (all font files)
    - images/
        (images)
    - languages/
        (translated header and footer fragments)
    - assets-manifest.json
    - favicon.ico
    - footer.html
    - head.html
    - header.b2fee8c6f272e94d70dd.js
    - header.b2fee8c6f272e94d70dd.js.map
    - header.html
    - index.html
    - index.njk
    - README.md
    - scripts.html
    - styles.105dc30b074592c46ad9.css
    - styles.105dc30b074592c46ad9.css.map
    - styles.1d0bb3f99e53cb784f6b.min.css
    - styles.1d0bb3f99e53cb784f6b.min.css.map

    Depends on these files and configuration:
    - assets/export-headerfooter.ts
    - assets/css/export-headerfooter.scss
    - assets/webpack.config.export-headerfooter.js
    - `chromedriver` available on the PATH
    """
    use Mix.Task

    @css_prefix "mbta__dotcomchrome__"
    @export_path "export/"
    @languages [
      {"en", "English"},
      {"es", "Spanish"},
      {"zh-CN", "Chinese (Simplified)"},
      {"pt", "Portuguese"}
    ]

    @impl Mix.Task
    def run(_) do
      IO.puts("#{IO.ANSI.magenta()}Starting chromedriver.")
      {:ok, _} = Application.ensure_all_started(:req)
      driver_port = start_chromedriver()

      tasks =
        Enum.map(@languages, fn {lang_code, lang_name} ->
          Task.async(fn ->
            IO.puts("#{IO.ANSI.cyan()}Starting #{lang_name}")
            make_markup(lang_code)
            IO.puts("#{IO.ANSI.cyan()}Ending #{lang_name}")
          end)
        end)

      _ = Task.await_many(tasks, :infinity)
      Port.close(driver_port)

      IO.puts("#{IO.ANSI.magenta()}Done running everything.")

      :ok = webpack([])
      make_zip()
    end

    defp click_lang(_, _, "en"), do: nil

    defp click_lang(session, dropdown, lang_code) do
      :ok = click(session, dropdown)
      option = find(session, "option[data-lang='#{lang_code}']", dropdown)
      :ok = click(session, option)
      # Translations take so long...
      :timer.sleep(90_000)
    end

    defp make_markup(lang_code) do
      session = new_session()

      :ok = navigate(session, "https://dev.mbtace.com/menu")
      dropdown = find(session, "header .custom-language-selector")
      click_lang(session, dropdown, lang_code)
      html = page_source(session)
      end_session(session)

      {:ok, html_tree} = Floki.parse_document(html)

      :ok =
        write_mbta_file(
          {:header, lang_code, Floki.find(html_tree, ".m-menu--cover, .header--new")}
        )

      :ok =
        write_mbta_file(
          {:footer, lang_code, Floki.find(html_tree, ".m-footer__outer-background")}
        )
    end

    # Minimal W3C WebDriver client (https://www.w3.org/TR/webdriver2/) built on Req.
    @driver_port 9515
    @element_key "element-6066-11e4-a52e-4f735466cecf"

    defp start_chromedriver do
      executable =
        System.find_executable("chromedriver") ||
          Mix.raise("chromedriver was not found on the PATH")

      port =
        Port.open({:spawn_executable, executable}, [:binary, args: ["--port=#{@driver_port}"]])

      wait_for_driver(30)
      port
    end

    defp wait_for_driver(0), do: Mix.raise("chromedriver did not start")

    defp wait_for_driver(attempts) do
      case Req.get("http://localhost:#{@driver_port}/status", retry: false) do
        {:ok, %{status: 200}} ->
          :ok

        _ ->
          :timer.sleep(500)
          wait_for_driver(attempts - 1)
      end
    end

    defp driver(method, path, body \\ nil) do
      options = [
        method: method,
        url: "http://localhost:#{@driver_port}#{path}",
        retry: false,
        receive_timeout: 120_000
      ]

      options = if body, do: Keyword.put(options, :json, body), else: options

      case Req.request(options) do
        {:ok, %{status: 200, body: %{"value" => value}}} -> {:ok, value}
        {:ok, %{body: body}} -> {:error, body}
        {:error, error} -> {:error, error}
      end
    end

    defp new_session do
      {:ok, %{"sessionId" => id}} =
        driver(:post, "/session", %{
          capabilities: %{
            alwaysMatch: %{
              "goog:chromeOptions": %{
                args: ["--no-sandbox", "--window-size=1280,800", "--headless"]
              }
            }
          }
        })

      id
    end

    defp end_session(session), do: driver(:delete, "/session/#{session}")

    defp navigate(session, url) do
      {:ok, _} = driver(:post, "/session/#{session}/url", %{url: url})
      :ok
    end

    defp page_source(session) do
      {:ok, html} = driver(:get, "/session/#{session}/source")
      html
    end

    defp click(session, element) do
      {:ok, _} = driver(:post, "/session/#{session}/element/#{element}/click", %{})
      :ok
    end

    # Polls for the element, since the page renders asynchronously.
    defp find(session, selector, parent \\ nil, attempts \\ 60)

    defp find(_session, selector, _parent, 0), do: Mix.raise("could not find #{selector}")

    defp find(session, selector, parent, attempts) do
      path =
        if parent,
          do: "/session/#{session}/element/#{parent}/element",
          else: "/session/#{session}/element"

      case driver(:post, path, %{using: "css selector", value: selector}) do
        {:ok, %{@element_key => id}} ->
          id

        _ ->
          :timer.sleep(1_000)
          find(session, selector, parent, attempts - 1)
      end
    end

    defp make_zip do
      files = create_files_list(@export_path)
      Application.ensure_all_started(:timex)
      ts = Timex.now() |> DateTime.to_iso8601()
      zip_file_path = "headerfooter-#{ts}.zip"
      :zip.create(to_charlist(zip_file_path), files)
      IO.puts("#{IO.ANSI.magenta()}zip file generated at #{zip_file_path}.")
      {:ok, _files} = File.rm_rf(@export_path)
    end

    defp strip_base_path(nil, filename_path), do: filename_path

    defp strip_base_path(base_path, filename_path) do
      String.replace_leading(filename_path, base_path, "")
    end

    defp append_file_and_filename(filename_path, base_path, acc) do
      filename = strip_base_path(base_path, filename_path)
      [{String.to_charlist(filename), File.read!(filename_path)} | acc]
    end

    defp files_list_reducer(filename, path, base_path, acc) do
      filename_path = Path.join(path, filename)

      if File.dir?(filename_path),
        do: acc ++ create_files_list(File.ls!(filename_path), filename_path, base_path),
        else: append_file_and_filename(filename_path, base_path, acc)
    end

    defp create_files_list(path) do
      # thanks https://stackoverflow.com/a/44734142
      create_files_list(File.ls!(path), path)
    end

    defp create_files_list(paths, path) do
      create_files_list(paths, path, path)
    end

    defp create_files_list(paths, path, base_path) do
      Enum.reduce(paths, [], &files_list_reducer(&1, path, base_path, &2))
    end

    defp write_mbta_file({header_or_footer, lang_code, markup}) do
      html =
        markup
        |> update_links()
        |> remove_search_bar()
        |> remove_language_selector()
        |> edit_classnames()
        |> Floki.raw_html(encode: true, pretty: false)

      IO.puts("#{IO.ANSI.yellow()}writing #{header_or_footer} HTML (#{lang_code})")

      {directory, filename_suffix} =
        case lang_code do
          "en" -> {@export_path, ""}
          lang -> {Path.join(@export_path, "languages"), "-#{String.downcase(lang)}"}
        end

      :ok = File.mkdir_p(directory)
      File.write(Path.join(directory, "#{header_or_footer}#{filename_suffix}.html"), html)
    end

    # Make relative links absolute.
    # Standard links open within the same window and include rel="noreferrer"
    defp handle_internal_link(link) do
      # IO.puts(" * updating relative link")

      [link]
      |> Floki.attr("a", "href", fn href -> "https://www.mbta.com" <> href end)
      |> Floki.attr("a", "rel", fn _ -> "noopener" end)
    end

    # External links should have target='mbta_new_tab' and rel='noopener noreferrer'
    defp handle_external_link(link) do
      # IO.puts(" * modifying external link")

      [link]
      |> Floki.attr("a", "rel", fn _ -> "noopener noreferrer" end)
      |> Floki.attr("a", "target", fn _ -> "mbta_new_tab" end)
    end

    defp process_link(link) do
      case Floki.attribute(link, "href") do
        ["/" <> _page] -> handle_internal_link(link)
        ["https://" <> _url] -> handle_external_link(link)
        ["http://" <> _url] -> handle_external_link(link)
        _ -> [link]
      end
      |> List.first()
    end

    defp update_links(tree) do
      # IO.puts("#{IO.ANSI.blue()}traversing all links")

      Floki.traverse_and_update(tree, fn
        {"a", _attrs, _children} = link -> process_link(link)
        other -> other
      end)
    end

    defp remove_search_bar(html_tree) do
      # IO.puts("#{IO.ANSI.magenta()}removing search bar")
      Floki.find_and_update(html_tree, ".search-wrapper > div", fn _ -> :delete end)
      |> Floki.find_and_update("#navmenu m-menu__search", fn _ -> :delete end)
      |> Floki.find_and_update("#search-header-mobile__announcer", fn _ -> :delete end)
      |> Floki.find_and_update("#search-header-mobile__input-autocomplete-results", fn _ ->
        :delete
      end)
      |> Floki.find_and_update("[id^=search]", fn _ -> :delete end)
    end

    defp remove_language_selector(html_tree) do
      # IO.puts("#{IO.ANSI.magenta()}removing Google Translate stuff")

      Floki.find_and_update(html_tree, ".m-menu__language", fn _ -> :delete end)
      |> Floki.find_and_update("#google_translate_element", fn _ -> :delete end)
      |> Floki.find_and_update("#custom-language-menu-mobile", fn _ -> :delete end)
      |> Floki.find_and_update("#custom-language-button-mobile", fn _ -> :delete end)
      |> Floki.find_and_update("script", fn _ -> :delete end)
    end

    defp edit_classnames(html_tree) do
      # IO.puts("#{IO.ANSI.magenta()}appending prefix to class names")

      Floki.traverse_and_update(html_tree, fn
        {tag, attrs, children} when is_list(attrs) ->
          updated_attrs =
            Enum.map(attrs, fn
              {"class", class_names} ->
                updated_class_names =
                  String.split(class_names)
                  |> Enum.map_join(" ", &"#{@css_prefix}#{&1}")

                {"class", updated_class_names}

              other ->
                other
            end)

          {tag, updated_attrs, children}

        node ->
          node
      end)
    end

    defp webpack(_args) do
      IO.puts(" * starting webpack")

      {message, status} =
        System.cmd(
          "npx",
          [
            "webpack",
            "--config",
            "webpack.config.export-headerfooter.js",
            "--output-path",
            Path.expand(@export_path)
          ],
          cd: "assets"
        )

      IO.puts(" * evaluating webpack result")

      case status do
        0 ->
          IO.puts(" * webpack did ok")
          :ok

        _ ->
          IO.puts(message)
          IO.puts(" * webpack did not ok")
          :error
      end
    end
  end
end
