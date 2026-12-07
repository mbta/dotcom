defmodule DotcomWeb.Hooks.RestoreLocaleTest do
  use ExUnit.Case, async: true

  alias Dotcom.Locales
  alias DotcomWeb.Hooks.RestoreLocale

  describe "on_mount" do
    test "sets locale from session" do
      locale = Locales.locale_codes() |> Enum.random()

      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          nil,
          %{"locale" => locale, "use_smartling_translations" => true},
          %Phoenix.LiveView.Socket{}
        )

      assert new_socket.assigns.locale == locale
      assert Gettext.get_locale(Dotcom.Gettext) == locale
    end

    test "sets locale from params" do
      locale = Locales.locale_codes() |> Enum.random()

      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          %{"locale" => locale},
          %{"use_smartling_translations" => true},
          %Phoenix.LiveView.Socket{}
        )

      assert new_socket.assigns.locale == locale
      assert Gettext.get_locale(Dotcom.Gettext) == locale
    end

    test "prefers the params locale over the session locale" do
      [params_locale, session_locale] = Locales.locale_codes() |> Enum.take_random(2)

      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          %{"locale" => params_locale},
          %{"locale" => session_locale, "use_smartling_translations" => true},
          %Phoenix.LiveView.Socket{}
        )

      assert new_socket.assigns.locale == params_locale
    end

    test "does not set locale when the smartling translations flag is off" do
      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          %{"locale" => "es"},
          %{"locale" => "es", "use_smartling_translations" => false},
          %Phoenix.LiveView.Socket{}
        )

      refute Map.has_key?(new_socket.assigns, :locale)
    end

    test "falls back to the session locale when the params locale is not a string" do
      locale = Locales.locale_codes() |> Enum.random()

      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          %{"locale" => ["es"]},
          %{"locale" => locale, "use_smartling_translations" => true},
          %Phoenix.LiveView.Socket{}
        )

      assert new_socket.assigns.locale == locale
    end

    test "ignores non-string locales" do
      {:cont, new_socket} =
        RestoreLocale.on_mount(
          :default,
          %{"locale" => ["es"]},
          %{"locale" => ["es"], "use_smartling_translations" => true},
          %Phoenix.LiveView.Socket{}
        )

      refute Map.has_key?(new_socket.assigns, :locale)
    end
  end
end
