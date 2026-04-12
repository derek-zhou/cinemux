defmodule Multiplex.Theater do
  @moduledoc """
  I am a Genserver that keep track of state and render into HTML
  """

  # make polling timeout somewhat smaller than running timeout to keep theater running
  @running_timeout 600_000
  @polling_timeout 540_000
  @idle_timeout 10_000

  alias Multiplex.{Seat, Theater}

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
  render the specific theater with assigns, return a map of HTML ast
  """
  @callback render(assigns :: map) :: map

  @doc """
  Invoked to handle exit messages.
  return new_assigns or {new_assigns, new_status}, new_assigns could be :unchanged
  """
  @callback handle_exit(from :: pid, reason :: term, theater :: t()) ::
              new_assigns :: term | {new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle timeout messages.
  return new_assigns which could be :unchanged
  If :unchanged, the theater will terminate
  """
  @callback handle_timeout(theater :: t()) :: new_assigns :: term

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
  the list of keys to load from session
  """
  @callback read_session_keys() :: list

  @doc """
  the list of keys to save in session
  """
  @callback write_session_keys() :: list

  @doc """
  return the module Scene
  """
  @callback kind() :: atom

  @doc """
  return the previous layer module, must be a scene
  """
  @callback previous() :: atom

  @doc """
  return the supervisor to be used
  """
  @callback supervisor() :: atom

  @doc """
  return the registry to be used
  """
  @callback registry() :: atom

  @doc """
  start the theater
  """
  def start(module, path, arg) do
    case DynamicSupervisor.start_child(
           module.supervisor(),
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
    GenServer.start_link(__MODULE__, {module, arg},
      name: {:via, Registry, {module.registry(), path}}
    )
  end

  @doc """
  initial page load of the theater
  """
  def load(module, path_info, token, session, params) do
    with :ok <- module.preflight(path_info, session),
         {:ok, pid} <- join(module, path_info) do
      try do
        GenServer.call(pid, {:load, token, session, params, Gettext.get_locale()})
      catch
        :exit, {:noproc, _} -> {:error, :gone}
        _kind, _value -> {:error, :internal_server_error}
      end
    else
      error -> error
    end
  end

  @doc """
  polling of the theater
  """
  def poll(module, path_info, token, version) do
    with {:ok, pid} <- rejoin(module, path_info) do
      try do
        GenServer.call(pid, {:poll, token, version}, @polling_timeout)
      catch
        :exit, {:timeout, _} -> {:error, :no_content}
        :exit, {:noproc, _} -> {:error, :gone}
        _kind, _value -> {:error, :internal_server_error}
      end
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
      try do
        GenServer.call(pid, {:upload, token, session, body, attrs, Gettext.get_locale()})
      catch
        :exit, {:noproc, _} -> {:error, :gone}
        _kind, _value -> {:error, :internal_server_error}
      end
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
      try do
        GenServer.call(pid, {:post, token, session, params, Gettext.get_locale()})
      catch
        :exit, {:noproc, _} -> {:error, :gone}
        _kind, _value -> {:error, :internal_server_error}
      end
    else
      error -> error
    end
  end

  defp join(module, path_info) do
    path =
      path_info
      |> Enum.map(&["/", &1])
      |> Enum.join()

    case Registry.lookup(module.registry(), path) do
      [{pid, _}] -> {:ok, pid}
      _ -> module.start(path_info)
    end
  end

  defp rejoin(module, path_info) do
    path =
      path_info
      |> Enum.map(&["/", &1])
      |> Enum.join()

    case Registry.lookup(module.registry(), path) do
      [{pid, _}] -> {:ok, pid}
      _ -> {:error, :gone}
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
    registry = module.registry()

    registry
    |> Registry.keys(self())
    |> Enum.each(&Registry.unregister(registry, &1))

    Enum.each(seats, fn {_token, seat} -> Seat.terminate(seat) end)
    module.terminate(state)
  end

  @impl true
  def handle_info(:timeout, %__MODULE__{module: module, status: :open} = state) do
    # give user module a chance to cancel timeout
    case module.handle_timeout(state) do
      :unchanged -> {:stop, :normal, state}
      assigns -> {:noreply, assign(state, assigns), @running_timeout}
    end
  end

  @impl true
  def handle_info(:timeout, %__MODULE__{} = state) do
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
        {:poll, token, user_version},
        from,
        %__MODULE__{seats: seats} = state
      ) do
    case Map.fetch(seats, token) do
      {:ok, seat} ->
        seat = Seat.update(seat, user_version, from)

        case Seat.valid_from(seat, state.version) do
          nil ->
            {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}

          _ ->
            {seat, diff} = Seat.diff_and_update_seat(seat, state)
            {:reply, {:ok, diff}, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
        end

      :error ->
        {:reply, {:error, :gone}, state, timeout(state)}
    end
  end

  @impl true
  def handle_call(
        {:load, token, session, params, locale},
        _from,
        %__MODULE__{seats: seats} = state
      ) do
    seat = get_seat(state, token, session, locale, params)
    {seat, diff} = Seat.load_and_update_seat(seat, state)
    {:reply, {:ok, diff}, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_call(
        {:post, token, session, params, locale},
        _from,
        %__MODULE__{status: :open, module: module, seats: seats} = state
      ) do
    seat = get_seat(state, token, session, locale)

    {seat, state} =
      params
      |> module.handle_post(seat, state)
      |> handle(seat, state)

    session_diff = get_session_diff(module, seat.flashes)
    {:reply, {:ok, session_diff}, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_call(
        {:upload, token, session, data, attrs, locale},
        _from,
        %__MODULE__{status: :open, module: module, seats: seats} = state
      ) do
    seat = get_seat(state, token, session, locale)

    {seat, state} =
      data
      |> module.handle_upload(attrs, seat, state)
      |> handle(seat, state)

    session_diff = get_session_diff(module, seat.flashes)
    {:reply, {:ok, session_diff}, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_cast(:show, state) do
    state = state |> show_one() |> reshow()
    {:noreply, state, timeout(state)}
  end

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
        GenServer.reply(from, {:ok, diff})
        seat
    end
  end

  defp timeout(%__MODULE__{status: :open}), do: @running_timeout
  defp timeout(_), do: @idle_timeout

  defp get_seat(
         %__MODULE__{module: module, seats: seats} = state,
         token,
         session,
         locale,
         params \\ {}
       ) do
    case Map.fetch(seats, token) do
      {:ok, seat} ->
        Seat.reload(seat, module.read_session_keys(), session, locale)

      :error ->
        flashes = module.init_flashes(state, params)
        Seat.init(flashes, module.read_session_keys(), session, locale)
    end
  end

  defp get_session_diff(module, flashes) do
    Enum.map(module.write_session_keys(), fn key -> {key, Map.get(flashes, key)} end)
  end
end
