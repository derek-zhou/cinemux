defmodule Multiplex.Html do
  @moduledoc """
  Provide helper function and macros to write html programatically into a chardata
  """

  @doc ~S"""
  convert AST to HTML iodata
  """
  def export(ast) when is_list(ast), do: export_rec(ast, [])
  def export({:html, _, _} = node), do: ["<!DOCTYPE html>\n", export_node(node)]
  def export({:html, _} = node), do: ["<!DOCTYPE html>\n", export_node(node)]
  def export(node), do: export_node(node)

  defp export_rec([], acc), do: Enum.reverse(acc)
  defp export_rec([nil | l], acc), do: export_rec(l, acc)
  defp export_rec([h | l], acc), do: export_rec(l, [export(h) | acc])

  defp export_node(str) when is_binary(str), do: str

  defp export_node({:"shadow-div", styles, content, attrs}) do
    attrs = [{:"shadow-styles", styles} | attrs]
    # hide host initially to avoid FOUC
    styles = [{:style, ":host {visibility: hidden;}"} | Enum.map(List.wrap(styles), &style/1)]
    content = [styles, content]
    template = wrap_node(:template, export(content), shadowrootmode: "open")
    wrap_node(:"shadow-div", template, attrs)
  end

  defp export_node({tag, nil}), do: "<#{tag}>\n"
  defp export_node({tag, []}), do: "<#{tag}></#{tag}>\n"
  defp export_node({tag, str}) when is_binary(str), do: "<#{tag}>#{str}</#{tag}>\n"

  defp export_node({tag, nil, attrs}), do: null_node(tag, attrs)
  defp export_node({tag, [], attrs}), do: one_node(tag, attrs)

  defp export_node({tag, str, attrs}) when is_binary(str) do
    "<#{tag}#{attr_string(attrs)}>#{str}</#{tag}>\n"
  end

  defp export_node({tag, content}), do: wrap_node(tag, export(content))

  defp export_node({tag, content, attrs}), do: wrap_node(tag, export(content), attrs)

  defp null_node(tag, attrs), do: "<#{tag}#{attr_string(attrs)}>\n"

  defp one_node(tag, attrs), do: "<#{tag}#{attr_string(attrs)}></#{tag}>\n"

  defp wrap_node(tag, content, attrs) do
    ["<#{tag}#{attr_string(attrs)}>\n", content, "</#{tag}>\n"]
  end

  defp wrap_node(tag, content), do: ["<#{tag}>\n", content, "</#{tag}>\n"]

  @doc ~S"""
  short hand for a stylesheet
  """
  def style(style), do: {:link, nil, rel: "stylesheet", href: style}

  @doc ~S"""
  short hand for a stylesheet
  """
  def styles(styles), do: Enum.map(styles, &style/1)

  @doc ~S"""
  use ast map to produce a list of {key, iodata}
  """
  def make_patch(map) do
    Enum.reduce(map, [], fn {key, ast}, list -> add_ast(list, ast, key) end)
  end

  @doc ~S"""
  add ast to a list of {key, iodata}
  """
  def add_ast(list, [], key), do: [{key, []} | list]

  def add_ast(list, ast, key) do
    {data, list} = to_data(ast, list)
    [{key, data} | list]
  end

  defp to_data_rec([], acc, list), do: {Enum.reverse(acc), list}

  defp to_data_rec([nil | l], acc, list), do: to_data_rec(l, acc, list)

  defp to_data_rec([h | l], acc, list) do
    {h_data, list} = to_data(h, list)
    to_data_rec(l, [h_data | acc], list)
  end

  defp to_data(ast, list) when is_list(ast), do: to_data_rec(ast, [], list)
  defp to_data(item, list), do: item_to_data(item, list)

  defp item_to_data(str, list) when is_binary(str), do: {str, list}

  defp item_to_data({:"backup-div", content, [id: id]}, list) do
    {"", add_ast(list, content, id)}
  end

  defp item_to_data({:"splice-div", content, attrs}, list) do
    id = Keyword.get(attrs, :id) || Keyword.get(attrs, :target)
    {one_node(:"splice-div", attrs), add_ast(list, content, id)}
  end

  defp item_to_data({:"shadow-div", styles, content, attrs}, list) do
    id = Keyword.get(attrs, :id) || Keyword.get(attrs, :target)
    attrs = [{:"shadow-styles", styles} | attrs]
    {one_node(:"shadow-div", attrs), add_ast(list, content, id)}
  end

  defp item_to_data({tag, nil}, list), do: {"<#{tag}>\n", list}
  defp item_to_data({tag, []}, list), do: {"<#{tag}></#{tag}>\n", list}

  defp item_to_data({tag, str}, list) when is_binary(str) do
    {"<#{tag}>#{str}</#{tag}>\n", list}
  end

  defp item_to_data({tag, nil, attrs}, list), do: {null_node(tag, attrs), list}
  defp item_to_data({tag, [], attrs}, list), do: {one_node(tag, attrs), list}

  defp item_to_data({tag, str, attrs}, list) when is_binary(str) do
    {"<#{tag}#{attr_string(attrs)}>#{str}</#{tag}>\n", list}
  end

  defp item_to_data({tag, content}, list) do
    {data, list} = to_data(content, list)
    {["<#{tag}\n>", data, "</#{tag}>\n"], list}
  end

  defp item_to_data({tag, content, attrs}, list) do
    {data, list} = to_data(content, list)
    {["<#{tag}#{attr_string(attrs)}>\n", data, "</#{tag}>\n"], list}
  end

  @doc ~S"""
  convert a list of {key, iodata} to a list of templates
  """
  def patch_to_templates(list) do
    Enum.map(list, fn {key, value} -> {:template, value, id: key} end)
  end

  @doc ~S"""
  walk the AST and patch it with the input map
  """
  def patch_ast(nil, ast), do: ast
  def patch_ast([], _map), do: []
  def patch_ast([nil | t], map), do: patch_ast(t, map)
  def patch_ast([h | t], map), do: [patch_ast(h, map) | patch_ast(t, map)]
  def patch_ast(str, _map) when is_binary(str), do: str

  def patch_ast({:head, content}, %{"_head" => more_content} = map) do
    # head is appended
    content = [content | List.wrap(more_content)]
    {:head, patch_ast(content, map)}
  end

  def patch_ast({:head, content, attrs}, %{"_head" => more_content} = map) do
    # can head have attributes?
    content = [content | List.wrap(more_content)]
    {:head, patch_ast(content, map), attrs}
  end

  def patch_ast({:body, _content}, %{"_" => content} = map) do
    # body is replaced
    {:body, patch_ast(content, map)}
  end

  def patch_ast({:body, _content, attrs}, %{"_" => content} = map) do
    # body is replaced
    {:body, patch_ast(content, map), attrs}
  end

  def patch_ast({:title, _title}, %{"_title" => title}) do
    # patch can replace the title
    {:title, title}
  end

  def patch_ast({:title, _title, attrs}, %{"_title" => title}) do
    # can title have attributes?
    {:title, title, attrs}
  end

  def patch_ast({:"backup-div", content, attrs}, map) do
    id = Keyword.get(attrs, :id)

    # patch can replace the content
    content =
      case Map.fetch(map, id) do
        :error -> content
        {:ok, content} -> content
      end

    {:"backup-div", patch_ast(content, map), attrs}
  end

  def patch_ast({:"splice-div", content, attrs}, map) do
    # patch can replace the non-backup content
    id = Keyword.get(attrs, :id) || Keyword.get(attrs, :target)

    content =
      case Map.fetch(map, id) do
        :error -> content
        {:ok, new_content} -> replace_content(content, new_content)
      end

    {:"splice-div", patch_ast(content, map), attrs}
  end

  def patch_ast({:"shadow-div", styles, content, attrs}, map) do
    # patch can replace the non-backup content
    id = Keyword.get(attrs, :id) || Keyword.get(attrs, :target)

    content =
      case Map.fetch(map, id) do
        :error -> content
        {:ok, new_content} -> replace_content(content, new_content)
      end

    {:"shadow-div", styles, patch_ast(content, map), attrs}
  end

  def patch_ast({_, nil} = node, _map), do: node
  def patch_ast({_, nil, _} = node, _map), do: node
  def patch_ast({tag, content}, map), do: {tag, patch_ast(content, map)}
  def patch_ast({tag, content, attrs}, map), do: {tag, patch_ast(content, map), attrs}

  defp replace_content(old, new) when is_list(old) do
    backups =
      Enum.filter(old, fn
        each when is_tuple(each) -> elem(each, 0) == :"backup-div"
        _ -> false
      end)

    [new | backups]
  end

  defp replace_content(_old, new), do: new

  @doc ~S"""
  diff 2 lists of {key, data}, return the a list with all items from new that are different
  from old
  """
  def diff_list(new, old) do
    map = Map.new(old)
    Enum.reject(new, fn {key, value} -> value == Map.get(map, key, []) end)
  end

  @doc ~S"""
  merge 2 lists of {key, data}, return the a list with all items from both lists and new
  override the old
  """
  def merge_list(old, []), do: old
  def merge_list([], new), do: new

  def merge_list(old, new) do
    map = Map.new(new)

    Enum.reduce(Enum.reverse(old), new, fn {key, _value} = item, new ->
      if Map.has_key?(map, key), do: new, else: [item | new]
    end)
  end

  @doc ~S"""
  escape the string to be HTML safe
  """
  def escape(nil), do: ""

  def escape(str) when is_binary(str) do
    IO.iodata_to_binary(to_iodata(str, 0, str, []))
  end

  # following code lifted from Plug.HTML
  escapes = [
    {?<, "&lt;"},
    {?>, "&gt;"},
    {?&, "&amp;"},
    {?", "&quot;"},
    {?', "&#39;"}
  ]

  for {match, insert} <- escapes do
    defp to_iodata(<<unquote(match), rest::bits>>, skip, original, acc) do
      to_iodata(rest, skip + 1, original, [acc | unquote(insert)])
    end
  end

  defp to_iodata(<<_char, rest::bits>>, skip, original, acc) do
    to_iodata(rest, skip, original, acc, 1)
  end

  defp to_iodata(<<>>, _skip, _original, acc) do
    acc
  end

  for {match, insert} <- escapes do
    defp to_iodata(<<unquote(match), rest::bits>>, skip, original, acc, len) do
      part = binary_part(original, skip, len)
      to_iodata(rest, skip + len + 1, original, [acc, part | unquote(insert)])
    end
  end

  defp to_iodata(<<_char, rest::bits>>, skip, original, acc, len) do
    to_iodata(rest, skip, original, acc, len + 1)
  end

  defp to_iodata(<<>>, 0, original, _acc, _len) do
    original
  end

  defp to_iodata(<<>>, skip, original, acc, len) do
    [acc | binary_part(original, skip, len)]
  end

  defp attr_string(attrs) do
    attrs |> Enum.map(&one_attr_string/1) |> Enum.join()
  end

  defp one_attr_string({key, value}) do
    case value do
      nil -> " #{key}"
      true -> " #{key}"
      false -> ""
      list when is_list(list) -> " #{key}=\"#{Enum.join(list, " ")}\""
      v -> " #{key}=\"#{v}\""
    end
  end

  defp one_attr_string({key}), do: " #{key}"
end
