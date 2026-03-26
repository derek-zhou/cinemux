defmodule Mix.Tasks.Multiplex.Hardlink do
  @moduledoc """
  ensure all necessary hardlinks in priv/static dir are correct
  """

  @output_path "priv/static/"
  @assets_path "assets/"
  @builtin_assets %{"js/multiplex.js" => "../multiplex/assets/js/multiplex.js"}

  require Logger
  use Mix.Task

  @impl true
  def run(_args) do
    map = build_asset_map(@assets_path, @builtin_assets)

    Enum.each(map, fn {name, target} ->
      path = Path.join(@output_path, name)
      dir = Path.dirname(path)
      File.mkdir_p!(dir)
      File.rm(path)
      File.ln!(target, path)
    end)
  end

  defp build_asset_map(dir, map, prefix \\ "") do
    dir
    |> File.ls!()
    |> Enum.reduce(map, fn name, map ->
      path = Path.join(dir, name)

      cond do
        String.first(name) == "#" -> map
        String.last(name) == "~" -> map
        File.dir?(path) -> build_asset_map(path, map, Path.join(prefix, name))
        true -> Map.put(map, Path.join(prefix, name), Path.join(dir, name))
      end
    end)
  end
end
