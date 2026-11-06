defmodule Multiplex.CustomInput do
  alias Multiplex.Html

  def text(name, value \\ nil, attrs \\ [], actions \\ []) do
    value = (value && Html.escape(value)) || ""

    [
      {:input, nil, [{:type, "text"}, {:name, name}, {:value, value} | attrs]},
      {:"custom-input", actions}
    ]
  end

  def textarea(name, value \\ nil, attrs \\ [], actions \\ []) do
    value = (value && Html.escape(value)) || []

    [
      {:textarea, value, [{:name, name} | attrs]},
      {:"custom-input", actions}
    ]
  end

  def file(name, label, attrs \\ [], actions \\ []) do
    {label_attrs, input_attrs} = Keyword.split(attrs, [:class])

    {:label,
     [
       label,
       {:input, nil, [{:type, "file"}, {:name, name} | input_attrs]},
       {:"custom-input", actions},
       {:"custom-file", []}
     ], label_attrs}
  end

  def image(name, label, attrs \\ [], actions \\ []) do
    {label_attrs, input_attrs} = Keyword.split(attrs, [:class])

    {:label,
     [
       label,
       {:input, nil, [{:type, "file"}, {:name, name}, {:accept, "image/*"} | input_attrs]},
       {:"custom-input", actions},
       {:"custom-file", [], resize: true}
     ], label_attrs}
  end
end
