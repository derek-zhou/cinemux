defmodule Multiplex.CustomInput do
  alias Multiplex.Html

  def text(name, value \\ nil, attrs \\ []) do
    value = (value && Html.escape(value)) || ""

    [
      {:input, nil, [{:type, "text"}, {:name, name}, {:value, value} | attrs]},
      {:"custom-input", []}
    ]
  end

  def textarea(name, value \\ nil, attrs \\ []) do
    value = (value && Html.escape(value)) || []

    [
      {:textarea, value, [{:name, name} | attrs]},
      {:"custom-input", []}
    ]
  end

  def file(name, label, attrs \\ []) do
    {label_attrs, input_attrs} = Keyword.split(attrs, [:class])

    {:label,
     [
       label,
       {:input, nil, [{:type, "file"}, {:name, name} | input_attrs]},
       {:"custom-input", []},
       {:"custom-file", []}
     ], label_attrs}
  end

  def image(name, label, attrs \\ []) do
    {label_attrs, input_attrs} = Keyword.split(attrs, [:class])

    {:label,
     [
       label,
       {:input, nil, [{:type, "file"}, {:name, name}, {:accept, "image/*"} | input_attrs]},
       {:"custom-input", []},
       {:"custom-file", [], resize: true}
     ], label_attrs}
  end
end
