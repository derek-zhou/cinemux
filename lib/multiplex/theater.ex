defmodule Multiplex.Theater do
  @moduledoc """
  I am a Genserver that keep track of state and render into HTML
  """

  @running_timeout 600_000
  @idle_timeout 10_000

  alias Multiplex.{Theaters, TheaterSupervisor, Seat, Theater}

  require Logger
  use GenServer, restart: :transient

  defstruct module: nil,
            # current version of the state
            version: 0,
            status: :open,
            show_pending?: false,
            # state for rendering, o struct defined by the callback module
            assigns: nil,
            # token => seat, a seat is a map of
            # %{from: from, version: version, history: %{past_version => data}}
            # we need to keep a few past versions because user may drop and reconnect
            seats: %{}

  @type t :: %Theater{
          module: module,
          version: integer,
          status: atom,
          show_pending?: boolean,
          assigns: term,
          seats: map
        }

  @doc """
  start the specific theater with a path_info (list of path segments) only,
  return {:ok, pid} or {:error, reason}
  the theater callback module should have some way to lookup augument itself, such via db
  If it cannot, return {:error reason}
  """
  @callback start(path_info :: list) :: {:ok, pid} | {:error, term}

  @doc """
  init the specific theater, return an user theater state to be used as assigns or error
  """
  @callback init(arg :: term) :: {:ok, term} | {:error, term}

  @doc """
  terminate the specific theater, do all clean up for assigns.
  """
  @callback terminate(theater :: t()) :: :ok

  @doc """
  check the connecting client with static information and return :ok or {:error, reason}
  """
  @callback preflight(path_info :: list, session :: map) :: :ok | {:error, term}

  @doc """
  render the specific theater body with assigns, return an HTML ast
  body is used in both initial rendering and incremental rendering with change tracking
  """
  @callback body(assigns :: map) :: term

  @doc """
  render the specific theater head with assigns, return an HTML ast
  it is called only once in load
  """
  @callback head(assigns :: map) :: term

  @doc """
  send the error status and message as a page
  """
  @callback page_error(conn :: Plug.Conn.t(), status :: atom, message :: String.t()) ::
              Plug.Conn.t()

  @doc """
  send the error status and message as a flash
  """
  @callback flash_error(conn :: Plug.Conn.t(), status :: atom, message :: String.t()) ::
              Plug.Conn.t()

  @doc """
  Invoked to handle exit messages.
  return new_assigns or {new_assigns, new_status}, new_assigns could be :unchanged
  """
  @callback handle_exit(from :: pid, reason :: term, theater :: t()) ::
              new_assigns :: term | {new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle messages from other Elixir processes.
  return new_assigns or {new_assigns, new_status}, new_assigns could be :unchanged
  """
  @callback handle_info(msg :: term, theater :: t()) ::
              new_assigns :: term | {new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle posts from user
  return {new_flashes, new_assigns} or {new_flashes, new_assigns, new_status}
  new_flashes and new_assigns could be :unchanged
  """
  @callback handle_post(params :: map, seat :: Seat.t(), theater :: t()) ::
              {new_flashes :: term, new_assigns :: term}
              | {new_flashes :: term, new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle uploads from user
  return {new_flashes, new_assigns} or {new_flashes, new_assigns, new_status}
  new_flashes and new_assigns could be :unchanged
  """
  @callback handle_upload(data :: binary, attrs :: map, seat :: Seat.t(), theater :: t()) ::
              {new_flashes :: term, new_assigns :: term}
              | {new_flashes :: term, new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to generate a black flash storage from the theater assigns
  """
  @callback init_flashes(theater :: t(), params :: map) :: term

  @doc """
  Invoked before handle_post to clean up the flashes.
  """
  @callback reset_flashes(seat :: Seat.t()) :: term

  @doc """
  the list of keys to save in session
  """
  @callback session_keys() :: list

  @doc """
  start the theater
  """
  def start(module, path, arg) do
    case DynamicSupervisor.start_child(
           TheaterSupervisor,
           {__MODULE__, %{module: module, path: path, arg: arg}}
         ) do
      {:ok, pid} -> {:ok, pid}
      :ignore -> {:error, "Ignored"}
      {:error, {:already_started, pid}} -> {:ok, pid}
      {:error, reason} -> {:error, reason}
    end
  end

  def child_spec(args) do
    %{
      id: args[:path],
      start: {__MODULE__, :start_link, [args]},
      restart: :transient
    }
  end

  def start_link(%{module: module, path: path, arg: arg}) do
    GenServer.start_link(__MODULE__, {module, arg}, name: {:via, Registry, {Theaters, path}})
  end

  @doc """
  initial page load of the theater
  """
  def load(module, path_info, token, session, params) do
    with :ok <- module.preflight(path_info, session),
         {:ok, pid} <- join(module, path_info) do
      GenServer.call(pid, {:load, token, session, params, Gettext.get_locale()})
    else
      error -> error
    end
  end

  @doc """
  polling of the theater
  """
  def poll(module, path_info, token, session, version) do
    with :ok <- module.preflight(path_info, session),
         {:ok, pid} <- join(module, path_info) do
      GenServer.call(pid, {:poll, token, session, Gettext.get_locale(), version}, :infinity)
    else
      error -> error
    end
  end

  @doc """
  upload of opaque data to the theater
  """
  def upload(module, path_info, token, session, body, attrs) do
    with :ok <- module.preflight(path_info, session),
         {:ok, pid} <- join(module, path_info) do
      GenServer.cast(pid, {:upload, token, session, body, attrs, Gettext.get_locale()})
    else
      error -> error
    end
  end

  @doc """
  form post to the theater
  """
  def post(module, path_info, token, session, params) do
    with :ok <- module.preflight(path_info, session),
         {:ok, pid} <- join(module, path_info) do
      GenServer.cast(pid, {:post, token, session, params, Gettext.get_locale()})
    else
      error -> error
    end
  end

  defp join(module, path_info) do
    path =
      path_info
      |> Enum.map(&["/", &1])
      |> Enum.join()

    case Registry.lookup(Theaters, path) do
      [{pid, _}] -> {:ok, pid}
      _ -> module.start(path_info)
    end
  end

  @impl true
  def init({module, arg}) do
    Process.flag(:trap_exit, true)

    case module.init(arg) do
      {:error, reason} -> {:error, reason}
      {:ok, assigns} -> {:ok, %__MODULE__{module: module, assigns: assigns}, @running_timeout}
    end
  end

  @impl true
  def terminate(_reason, %__MODULE__{module: module, seats: seats} = state) do
    Enum.each(seats, fn {_token, seat} -> Seat.terminate(seat) end)
    module.terminate(state)
  end

  @impl true
  def handle_info(:timeout, %__MODULE__{module: module, assigns: assigns} = state) do
    Logger.info("Theater #{inspect(module)} #{assigns} closing")
    {:stop, :normal, state}
  end

  @impl true
  def handle_info(
        {:EXIT, from, reason},
        %__MODULE__{module: module, status: :open, seats: seats} = state
      ) do
    seats = Enum.map(seats, &Seat.exit(&1, from))
    state = from |> module.handle_exit(reason, state) |> handle(state)
    {:noreply, %{state | seats: seats}, timeout(state)}
  end

  @impl true
  def handle_info({:EXIT, _from, _reason}, state), do: {:noreply, state, timeout(state)}

  @impl true
  def handle_info(msg, %__MODULE__{status: :open, module: module} = state) do
    state = msg |> module.handle_info(state) |> handle(state)
    {:noreply, state, timeout(state)}
  end

  @impl true
  def handle_info(_msg, state), do: {:noreply, state, timeout(state)}

  @impl true
  def handle_call(
        {:poll, token, session, locale, user_version},
        from,
        %__MODULE__{seats: seats} = state
      ) do
    seat =
      case Map.fetch(seats, token) do
        {:ok, seat} -> Seat.update(seat, user_version, from)
        :error -> state |> new_seat(session, locale) |> Seat.update(user_version, from)
      end

    case Seat.valid_from(seat, state.version) do
      nil ->
        {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}

      _ ->
        {seat, diff} = Seat.diff_and_update_seat(seat, state)

        {:reply, {:ok, state.version, seat.version, diff, state.status},
         %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
    end
  end

  @impl true
  def handle_call(
        {:load, token, session, params, locale},
        _from,
        %__MODULE__{seats: seats, status: status, module: module} = state
      ) do
    seat =
      case Map.fetch(seats, token) do
        {:ok, seat} -> Seat.reload(seat, module.session_keys(), session, locale)
        :error -> new_seat(state, session, locale, params)
      end

    {seat, head, body} = Seat.load_and_update_seat(seat, state)

    {:reply, {:ok, state.version, seat.version, head, body, status},
     %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_cast(:show, state) do
    state = state |> show_one() |> reshow()
    {:noreply, state, timeout(state)}
  end

  @impl true
  def handle_cast(
        {:post, token, session, params, locale},
        %__MODULE__{status: :open, module: module, seats: seats} = state
      ) do
    seat =
      case Map.fetch(seats, token) do
        {:ok, seat} -> seat
        :error -> new_seat(state, session, locale)
      end

    seat = Seat.flash(seat, module.reset_flashes(seat))

    {seat, state} =
      params
      |> module.handle_post(seat, state)
      |> handle(seat, state)

    Seat.write_back(seat.flashes, module.session_keys(), session, token)
    {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_cast(
        {:upload, token, session, data, attrs, locale},
        %__MODULE__{status: :open, module: module, seats: seats} = state
      ) do
    seat =
      case Map.fetch(seats, token) do
        {:ok, seat} -> seat
        :error -> new_seat(state, session, locale)
      end

    seat = Seat.flash(seat, module.reset_flashes(seat))

    {seat, state} =
      data
      |> module.handle_upload(attrs, seat, state)
      |> handle(seat, state)

    Seat.write_back(seat.flashes, module.session_keys(), session, token)
    {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_cast(_msg, state), do: {:noreply, state, timeout(state)}

  defp handle({assigns, status}, state), do: force_assign(%{state | status: status}, assigns)
  defp handle(assigns, state), do: assign(state, assigns)

  defp handle({flashes, assigns}, seat, state) do
    {Seat.flash(seat, flashes), assign(state, assigns)}
  end

  defp handle({flashes, assigns, status}, seat, state) do
    {Seat.flash(seat, flashes), force_assign(%{state | status: status}, assigns)}
  end

  defp show(%__MODULE__{show_pending?: true} = state), do: state

  defp show(state) do
    GenServer.cast(self(), :show)
    %{state | show_pending?: true}
  end

  defp reshow(%__MODULE__{show_pending?: true} = state) do
    GenServer.cast(self(), :show)
    %{state | show_pending?: true}
  end

  defp reshow(state), do: state

  defp assign(state, :unchanged), do: show(state)

  defp assign(%__MODULE__{version: version} = state, assigns) do
    show(%{state | assigns: assigns, version: version + 1})
  end

  defp force_assign(%__MODULE__{version: version} = state, :unchanged) do
    show(%{state | version: version + 1})
  end

  defp force_assign(%__MODULE__{version: version} = state, assigns) do
    show(%{state | assigns: assigns, version: version + 1})
  end

  defp show_one(%__MODULE__{seats: seats} = state) do
    state = %{state | show_pending?: false}

    # this loop will find the first occupied seat, show it, and halt setting show_pending? to true
    # If there is no seat to show, we just return ans show_pending? will be false
    # therefore, we can use this flag to decide whether to cast show message again
    # the loop is decoupled to let other messages in
    Enum.reduce_while(seats, state, fn {token, seat}, state ->
      case show_and_update_seat(seat, state) do
        false -> {:cont, state}
        seat -> {:halt, %{state | seats: Map.put(seats, token, seat), show_pending?: true}}
      end
    end)
  end

  defp show_and_update_seat(seat, theater) do
    case Seat.valid_from(seat, theater.version) do
      nil ->
        false

      from ->
        {seat, diff} = Seat.diff_and_update_seat(seat, theater)
        GenServer.reply(from, {:ok, theater.version, seat.version, diff, theater.status})
        seat
    end
  end

  defp timeout(%__MODULE__{status: :open}), do: @running_timeout
  defp timeout(_), do: @idle_timeout

  defp new_seat(%__MODULE__{module: module} = state, session, locale, params \\ %{}) do
    state
    |> module.init_flashes(params)
    |> Seat.init(module.session_keys(), session, locale)
  end
end
