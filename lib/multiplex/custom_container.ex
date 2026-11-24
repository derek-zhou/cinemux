defmodule Multiplex.CustomContainer do
  def splice(target, content, attrs \\ []) do
    {:"splice-div", List.wrap(content), [{:target, target} | attrs]}
  end

  def splice_multi(target, content, id \\ nil, attrs \\ [])

  def splice_multi(target, content, nil, attrs) do
    backups = Enum.map(content, fn {id, content} -> {:"backup-div", content, id: id} end)
    {:"splice-div", backups, [{:target, target} | attrs]}
  end

  def splice_multi(target, content, id, attrs) do
    content =
      Enum.flat_map(content, fn
        {^id, content} -> [content]
        {id, content} -> [{:"backup-div", content, id: id}]
      end)

    {:"splice-div", content, [{:target, target}, {:id, id} | attrs]}
  end

  def shadow(target, styles, content, attrs \\ []) do
    {:"shadow-div", styles, List.wrap(content), [{:target, target} | attrs]}
  end

  def shadow_multi(target, styles, content, nil, attrs) do
    backups = Enum.map(content, fn {id, content} -> {:"backup-div", content, id: id} end)
    {:"shadow-div", styles, backups, [{:target, target} | attrs]}
  end

  def shadow_multi(target, styles, content, id, attrs) do
    content =
      Enum.map(content, fn
        {^id, content} -> content
        {id, content} -> {:"backup-div", content, id: id}
      end)

    {:"shadow-div", styles, content, [{:target, target}, {:id, id} | attrs]}
  end
end
