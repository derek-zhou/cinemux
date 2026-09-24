defmodule Multiplex.Seat do
  @moduledoc """
  I provide functions to manage a seat of a theater
  """

  alias Multiplex.{Html, Theater, Seat}

  @kept_histories 10

  defstruct [
    # the pid of the polling process
    from: nil,
    # the locale of this seat
    locale: nil,
    # flashes are seat local storage managed by the callback module, should be a struct
    flashes: nil,
    # the version of the seat state, as a integer
    version: 0,
    # the version the user have, as a 2 tuple of (theater state version, seat state version}
    user_version: {0, 0},
    # histories, each is a tuple of {version, data} head is the latest with full data
    # previous ones are diffs
    history: []
  ]

  @type t :: %Seat{
          from: pid,
          locale: String.t(),
          flashes: term,
          version: integer,
          user_version: {integer, integer},
          history: list
        }

  def update(%__MODULE__{from: nil} = seat, version, from) do
    %{seat | from: from, user_version: version}
  end

  def update(%__MODULE__{from: old} = seat, version, from) do
    GenServer.reply(old, {:error, :conflict})
    %{seat | from: from, user_version: version}
  end

  def reinit(seat, flashes, locale), do: %{seat | flashes: flashes, locale: locale}

  def init(flashes, locale), do: %__MODULE__{flashes: flashes, locale: locale}

  def exit(%__MODULE__{from: from} = seat, from), do: %{seat | from: nil}
  def exit(seat, _from), do: seat

  def terminate(nil), do: :ok
  def terminate(%__MODULE__{from: nil}), do: :ok
  def terminate(%__MODULE__{from: from}), do: GenServer.reply(from, {:error, :gone})

  def valid_from(%__MODULE__{from: nil}, _version), do: nil

  def valid_from(
        %__MODULE__{user_version: {theater_version, seat_version}, version: seat_version},
        theater_version
      ) do
    nil
  end

  def valid_from(%__MODULE__{from: from}, _version), do: from

  def flash(%__MODULE__{flashes: flashes} = seat, flashes), do: seat

  def flash(%__MODULE__{version: version} = seat, flashes) do
    %{seat | flashes: flashes, version: version + 1}
  end

  def load_and_update_seat(seat, theater) do
    {history, map} = make_history(seat, theater)
    {%{seat | history: Enum.take(history, @kept_histories)}, {:ok, map}}
  end

  def diff_and_update_seat(
        %__MODULE__{flashes: flashes, version: sv, user_version: uv} = seat,
        %Theater{module: module, assigns: assigns, version: tv} = theater
      ) do
    case module.pre_render(flashes, assigns) do
      :ok ->
        {history, _map} = make_history(seat, theater)
        diff = diff_history(history, uv)
        {%{seat | from: nil, history: Enum.take(history, @kept_histories)}, {:ok, diff, tv, sv}}

      {:error, reason} ->
        {nil, {:error, reason}}

      {:redirect, url} ->
        {nil, {:redirect, url}}
    end
  end

  defp make_history(
         %__MODULE__{locale: locale, history: history} = seat,
         %Theater{module: module} = theater
       ) do
    assigns = build_assigns(theater, seat)

    map =
      locale
      |> Gettext.with_locale(fn -> module.render(assigns) end)
      |> add_theater_link(theater)

    history = push_history(history, {theater.version, seat.version}, Html.make_patch(map))
    {history, map}
  end

  defp build_assigns(
         %Theater{assigns: assigns} = theater,
         %__MODULE__{flashes: flashes} = seat
       ) do
    %{__theater: theater, __seat: seat}
    |> merge(assigns)
    |> merge(flashes)
  end

  defp push_history([], version, data), do: [{version, data}]

  defp push_history([{past_version, past_data} | tail], version, data) do
    [{version, data}, {past_version, Html.diff_list(data, past_data)} | tail]
  end

  defp diff_history([{_top_version, top_data} | rest], version) do
    diff_history_rec(rest, version, []) || top_data
  end

  defp diff_history_rec([], _versioon, _acc), do: nil

  defp diff_history_rec([{version, this_diff} | _rest], version, acc) do
    Html.merge_list(this_diff, acc)
  end

  defp diff_history_rec([{_this_version, this_diff} | rest], version, acc) do
    diff_history_rec(rest, version, Html.merge_list(this_diff, acc))
  end

  defp merge(map, nil), do: map
  defp merge(map, struct), do: Map.merge(map, Map.delete(struct, :__struct__))

  defp add_theater_link(map, theater) do
    head = Map.get(map, "_head")
    head = [Theater.theater_link(theater) | List.wrap(head)]
    Map.put(map, "_head", head)
  end
end
