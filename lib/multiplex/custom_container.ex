defmodule Multiplex.CustomContainer do
  alias Multiplex.Html

  def splice(target, content, attrs \\ []) do
    {:"splice-div", content, [{:target, target} | attrs]}
  end

  def splice(target, content, id, backups, attrs \\ []) do
    backups = Enum.map(backups, fn {id, content} -> {:"backup-div", content, id: id} end)
    {:"splice-div", [content | backups], [{:target, target}, {:id, id} | attrs]}
  end

  def shadow(target, styles, content, attrs \\ []) do
    {:"shadow-div", [Html.shadow_styles(List.wrap(styles)), content], [{:target, target} | attrs]}
  end

  def shadow(target, styles, content, id, backups, attrs \\ []) do
    {:"shadow-div",
     [
       Html.shadow_styles(List.wrap(styles)),
       content,
       Enum.map(backups, fn {id, content} -> {:"backup-div", content, id: id} end)
     ], [{:target, target}, {:id, id} | attrs]}
  end
end
