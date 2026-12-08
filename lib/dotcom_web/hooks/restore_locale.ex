defmodule DotcomWeb.Hooks.RestoreLocale do
  @moduledoc """
  If the locale is specified in the params or already set in the session,
  ensures that this locale is set in the LiveView process. Also assigns
  `:locale` in the socket for convenience.
  """

  import Dotcom.Locales, only: [set_locale: 1]
  import Phoenix.Component, only: [assign: 3]

  # Using URL params
  # In plain English: run this clause when the URL contains a locale string and the user has the Smartling translations flag turned on.
  # If the flag isn't on, or the URL has no locale param or a non-string one, this clause is skipped.
  # Elixir tries the session clause next, then the catch-all.
  def on_mount(:default, %{"locale" => locale}, %{"use_smartling_translations" => true}, socket)
      when is_binary(locale) do
    set_and_assign_locale(socket, locale)
  end

  # From session
  def on_mount(
        :default,
        _params,
        %{"locale" => locale, "use_smartling_translations" => true},
        socket
      )
      when is_binary(locale) do
    set_and_assign_locale(socket, locale)
  end

  # catch-all case
  def on_mount(:default, _params, _session, socket), do: {:cont, socket}

  defp set_and_assign_locale(socket, locale) do
    _ = set_locale(locale)

    {:cont, assign(socket, :locale, locale)}
  end
end
