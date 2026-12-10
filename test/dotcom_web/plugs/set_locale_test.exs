defmodule DotcomWeb.Plugs.SetLocaleTest do
  use DotcomWeb.ConnCase, async: false

  import DotcomWeb.Plugs.SetLocale

  alias Dotcom.Locales

  setup %{conn: conn} do
    conn =
      conn
      |> Plug.Test.init_test_session(%{})
      |> put_cookie("use_smartling_translations", "true")

    {:ok, conn: conn}
  end

  # Reset locale after each test
  setup do
    on_exit(fn -> Gettext.put_locale(Dotcom.Gettext, "en") end)
    :ok
  end

  test "sets the locale for each supported locale", %{conn: conn} do
    Enum.each(Locales.locale_codes(), fn locale ->
      conn
      |> Map.put(:params, %{"locale" => locale})
      |> call(%{})

      assert Gettext.get_locale(Dotcom.Gettext) == locale
    end)
  end

  test "a conn with a param locale sets the locale", %{conn: conn} do
    locale = Locales.locale_codes() |> Enum.random()

    conn |> Map.put(:params, %{"locale" => locale}) |> call(%{})

    assert Gettext.get_locale(Dotcom.Gettext) == locale
  end

  test "a conn with a cookie locale sets the locale", %{conn: conn} do
    locale = Locales.locale_codes() |> Enum.random()

    conn |> put_cookie("locale", locale) |> call(%{})

    assert Gettext.get_locale(Dotcom.Gettext) == locale
  end

  test "a conn with a session locale sets the locale", %{conn: conn} do
    locale = Locales.locale_codes() |> Enum.random()
    conn = fetch_session(conn)

    conn
    |> put_session("locale", locale)
    |> call(%{})

    assert Gettext.get_locale(Dotcom.Gettext) == locale
  end

  test "a conn with an unsupported locale uses the default locale", %{conn: conn} do
    conn |> put_cookie("locale", "zz") |> call(%{})

    assert Gettext.get_locale(Dotcom.Gettext) == Locales.default_locale_code()
  end

  test "a conn with no locale information uses the default locale", %{conn: conn} do
    conn |> call(%{})

    assert Gettext.get_locale(Dotcom.Gettext) == Locales.default_locale_code()
  end

  test "ignores the requested locale when the smartling translations flag is off", %{conn: conn} do
    conn =
      conn
      |> put_cookie("use_smartling_translations", "false")
      |> Map.put(:params, %{"locale" => "es"})
      |> call(%{})

    assert conn.assigns.locale == Locales.default_locale_code()
    assert Gettext.get_locale(Dotcom.Gettext) == Locales.default_locale_code()
  end

  # Sets an already-fetched cookie, keeping any others, the way earlier
  # plugs in the browser pipeline would have left the conn.
  defp put_cookie(conn, key, value) do
    %{
      conn
      | req_cookies: conn.req_cookies |> fetched_cookies() |> Map.put(key, value),
        cookies: conn.cookies |> fetched_cookies() |> Map.put(key, value)
    }
  end

  defp fetched_cookies(%Plug.Conn.Unfetched{}), do: %{}
  defp fetched_cookies(cookies), do: cookies
end
