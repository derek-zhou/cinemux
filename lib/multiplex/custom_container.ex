defmodule Multiplex.CustomContainer do
  def splice(target, content, attrs \\ []) do
    {:"splice-div", content, [{:target, target} | attrs]}
  end

  def splice_multi(target, content, id \\ nil, attrs \\ [])

  def splice_multi(target, content, nil, attrs) do
    backups = Enum.map(content, fn {id, content} -> {:"backup-div", content, id: id} end)
    {:"splice-div", backups, [{:target, target} | attrs]}
  end

  def splice_multi(target, content, id, attrs) do
    backups =
      Enum.flat_map(content, fn
        {^id, _content} -> []
        {id, content} -> [{:"backup-div", content, id: id}]
      end)

    {:"splice-div", [Map.get(content, id, []) | backups], [{:target, target}, {:id, id} | attrs]}
  end

  def shadow(target, content, attrs \\ []) do
    {:"shadow-div", content, [{:target, target} | attrs]}
  end
end
