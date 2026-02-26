defmodule Multiplex.CustomInput do
  alias Multiplex.Html

  def text(name, value \\ "", attrs \\ []) do
    [
      {:input, nil, [{:type, "text"}, {:name, name}, {:value, Html.escape(value || "")} | attrs]},
      {:"custom-input", []}
    ]
  end

  def textarea(name, value \\ "", attrs \\ []) do
    [
      {:textarea, Html.escape(value || ""), [{:name, name} | attrs]},
      {:"custom-input", []}
    ]
  end
end
