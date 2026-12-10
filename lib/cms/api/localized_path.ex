defmodule CMS.Api.LocalizedPath do
  @moduledoc """
  Builds and parses the language-aware URLs used by the v2 CMS API.

  Drupal exposes two kinds of endpoints, and each one carries the language
  differently:

    * Views (REST exports, anything under `/cms/`) take the language as an
      argument. How that argument is sent depends on the strategy:
        * `:path` (default) - appended as the last path segment,
          e.g. `/cms/teasers/any/any/es`.
        * `:query` - sent as a `lang` param, e.g. `/cms/teasers/any/any?lang=es`.
    * Nodes (path aliases such as `/news/2018/news-entry`) are prefixed with
      the language, e.g. `/es/news/2018/news-entry`.

  English is never added to a URL: a request without a language is English.

  To change how views receive the language, set:

      config :dotcom, :cms_lang_strategy, :query
  """

  alias Dotcom.Locales

  @type strategy :: :path | :query
  @type params :: Keyword.t() | map

  @lang_param "lang"

  @doc "The configured strategy for passing the language to views."
  @spec strategy() :: strategy
  def strategy, do: Application.get_env(:dotcom, :cms_lang_strategy, :path)

  @doc "Whether a path is a Drupal view (as opposed to a node path alias)."
  @spec view?(String.t()) :: boolean
  def view?(path), do: String.starts_with?(path, "/cms/")

  @doc """
  Adds the language to a path and its params, picking the view or node format
  based on the path.
  """
  @spec localize(String.t(), params, String.t(), strategy) :: {String.t(), params}
  def localize(path, params, lang, strategy \\ strategy()) do
    if view?(path) do
      localize_view(path, params, lang, strategy)
    else
      {localize_node(path, lang), params}
    end
  end

  @doc "Adds the language argument to a view path or its params. English has no argument."
  @spec localize_view(String.t(), params, String.t(), strategy) :: {String.t(), params}
  def localize_view(path, params, lang, strategy \\ strategy()) do
    if lang == default(), do: {path, params}, else: do_localize_view(path, params, lang, strategy)
  end

  defp do_localize_view(path, params, lang, :path), do: {"#{path}/#{lang}", params}
  defp do_localize_view(path, params, lang, :query), do: {path, put_lang_param(params, lang)}

  @doc "Prefixes a node path with the language. English has no prefix."
  @spec localize_node(String.t(), String.t()) :: String.t()
  def localize_node(path, lang) do
    if lang == default(), do: path, else: "/#{lang}#{path}"
  end

  @doc """
  The inverse of `localize/4`. Returns the unlocalized path and params along with
  the language they asked for. Requests without a language are treated as English.
  """
  @spec parse(String.t(), params, strategy) :: {String.t(), params, String.t()}
  def parse(path, params, strategy \\ strategy()) do
    if view?(path) do
      parse_view(path, params, strategy)
    else
      {node_path, lang} = parse_node(path)
      {node_path, params, lang}
    end
  end

  @doc "Pulls the language argument out of a view path or its params."
  @spec parse_view(String.t(), params, strategy) :: {String.t(), params, String.t()}
  def parse_view(path, params, strategy \\ strategy())

  def parse_view(path, params, :path) do
    {rest, last} = split_last_segment(path)

    if locale?(last), do: {rest, params, last}, else: {path, params, default()}
  end

  def parse_view(path, params, :query) do
    {lang, params} = pop_lang_param(params)

    if locale?(lang), do: {path, params, lang}, else: {path, params, default()}
  end

  @doc "Pulls the language prefix off a node path. Unprefixed paths are English."
  @spec parse_node(String.t()) :: {String.t(), String.t()}
  def parse_node("/" <> rest = path) do
    case String.split(rest, "/", parts: 2) do
      [lang, node_path] -> if locale?(lang), do: {"/" <> node_path, lang}, else: {path, default()}
      _ -> {path, default()}
    end
  end

  def parse_node(path), do: {path, default()}

  defp default, do: Locales.default_locale_code()

  defp locale?(lang), do: is_binary(lang) and Locales.locale?(lang)

  defp split_last_segment(path) do
    case String.split(path, "/") |> Enum.split(-1) do
      {rest, [last]} -> {Enum.join(rest, "/"), last}
      _ -> {path, nil}
    end
  end

  defp put_lang_param(params, lang) when is_map(params), do: Map.put(params, @lang_param, lang)
  defp put_lang_param(params, lang) when is_list(params), do: params ++ [lang: lang]

  defp pop_lang_param(params) when is_map(params) do
    {string_key_lang, params} = Map.pop(params, @lang_param)
    {atom_key_lang, params} = Map.pop(params, :lang)
    {string_key_lang || atom_key_lang, params}
  end

  defp pop_lang_param(params) when is_list(params), do: Keyword.pop(params, :lang)
end
