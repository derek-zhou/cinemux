defmodule Multiplex.CustomInput do
  alias Multiplex.Html

  def text(name) do
    [
      {:input, nil, type: "text", name: name, value: ""},
      {:"custom-input", []}
    ]
  end

  def text(name, value, attrs \\ [])

  def text(name, [value | actions], attrs) do
    [
      {:input, nil, [{:type, "text"}, {:name, name}, {:value, Html.escape(value)} | attrs]},
      {:"custom-input", actions}
    ]
  end

  def text(name, value, attrs) do
    [
      {:input, nil, [{:type, "text"}, {:name, name}, {:value, Html.escape(value)} | attrs]},
      {:"custom-input", []}
    ]
  end

  def textarea(name) do
    [
      {:textarea, "", name: name},
      {:"custom-input", []}
    ]
  end

  def textarea(name, value, attrs \\ [])

  def textarea(name, [value | actions], attrs) do
    [
      {:textarea, Html.escape(value), [{:name, name} | attrs]},
      {:"custom-input", actions}
    ]
  end

  def textarea(name, value, attrs) do
    [
      {:textarea, Html.escape(value), [{:name, name} | attrs]},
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
