defmodule Multiplex.CustomAction do
  def stash(key, value), do: {:"custom-action", [], type: "stash", key: key, value: value}

  def get(href), do: {:"custom-action", [], type: "get", href: href}

  def post(), do: {:"custom-action", [], type: "post"}
  def post(href), do: {:"custom-action", [], type: "post", href: href}

  def clear(target), do: {:"custom-action", [], type: "reuse", target: target}

  def reuse(src, target), do: {:"custom-action", [], type: "reuse", src: src, target: target}
end
