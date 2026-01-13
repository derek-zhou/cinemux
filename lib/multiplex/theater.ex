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
            name: nil,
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
          name: term,
          version: integer,
          status: atom,
          show_pending?: boolean,
          assigns: term,
          seats: map
        }

  @doc """
  boot the specific theater with an argument, return {:ok, pid, name} or {:error, reason}
  """
  @callback boot(arg :: term) :: {:ok, pid, String.t()} | {:error, term}

  @doc """
  start the specific theater with a name only, return {:ok, pid} or {:error, reason}
  the theater callback module should have some way to lookup augument itself, such via db
  If it cannot, return {:error reason}
  """
  @callback start(name :: String.t()) :: {:ok, pid} | {:error, term}

  @doc """
  init the specific theater, return an user theater state to be used as assigns or error
  """
  @callback init(arg :: term) :: {:ok, term} | {:error, term}

  @doc """
  check the connecting client with static information and render the specific theater head
  return {:ok, head} or {:error, reason}
  """
  @callback preflight(params :: map, session :: map) :: {:ok, term} | {:error, term}

  @doc """
  render the specific theater body with assigns, return an HTML ast
  body is used in both initial rendering and incremental rendering with change tracking
  """
  @callback body(assigns :: map) :: term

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
  @callback handle_exit(from :: pid, reason :: term, assigns :: term) ::
              new_assigns :: term | {new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle messages from other Elixir processes.
  return new_assigns or {new_assigns, new_status}, new_assigns could be :unchanged
  """
  @callback handle_info(msg :: term, assigns :: term) ::
              new_assigns :: term | {new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to handle posts from user
  return {new_flashes, new_assigns} or {new_flashes, new_assigns, new_status}
  new_flashes and new_assigns could be :unchanged
  """
  @callback handle_post(params :: map, flashes :: term, assigns :: term) ::
              {new_flashes :: term, new_assigns :: term}
              | {new_flashes :: term, new_assigns :: term, new_status :: atom}

  @doc """
  Invoked to generate a black flash storage from the theater assigns
  """
  @callback init_flashes(assigns :: term) :: term

  @doc """
  Invoked before handle_post to clean up the flashes.
  """
  @callback reset_flashes(flashes :: term) :: term

  @doc """
  the list of keys to save in session
  """
  @callback session_keys() :: list

  @doc """
  start the theater on demand
  """
  def start(module, name) do
    case Registry.lookup(Theaters, {module, name}) do
      [{pid, _}] -> {:ok, pid}
      _ -> module.start(name)
    end
  end

  @doc """
  start the theater
  """
  def start(module, name, arg) do
    case DynamicSupervisor.start_child(
           TheaterSupervisor,
           {__MODULE__, %{module: module, name: name, arg: arg}}
         ) do
      {:ok, pid} -> {:ok, pid}
      :ignore -> {:error, "Ignored"}
      {:error, {:already_started, pid}} -> {:ok, pid}
      {:error, reason} -> {:error, reason}
    end
  end

  def child_spec(args) do
    %{
      id: {args[:module], args[:name]},
      start: {__MODULE__, :start_link, [args]},
      restart: :transient
    }
  end

  def start_link(%{module: module, name: name, arg: arg}) do
    GenServer.start_link(__MODULE__, {module, name, arg},
      name: {:via, Registry, {Theaters, {module, name}}}
    )
  end

  def preflight(module, params, session), do: module.preflight(params, session)

  @impl true
  def init({module, name, arg}) do
    Process.flag(:trap_exit, true)
    state = %__MODULE__{module: module, name: name}

    case module.init(arg) do
      {:error, reason} -> {:error, reason}
      {:ok, assigns} -> {:ok, %{state | assigns: assigns}, @running_timeout}
    end
  end

  @impl true
  def terminate(_reason, %__MODULE__{module: module, name: name, seats: seats}) do
    Enum.each(seats, fn {token, seat} ->
      Logger.debug("terminating seat #{token} for theater #{inspect(module)} #{name}")
      Seat.terminate(seat)
    end)
  end

  @impl true
  def handle_info(:timeout, %__MODULE__{module: module, name: name} = state) do
    Logger.info("Theater #{inspect(module)} #{name} closing")
    {:stop, :normal, state}
  end

  @impl true
  def handle_info(
        {:EXIT, from, reason},
        %__MODULE__{module: module, status: :open, seats: seats, assigns: assigns} = state
      ) do
    seats = Enum.map(seats, &Seat.exit(&1, from))
    state = from |> module.handle_exit(reason, assigns) |> handle(state)
    {:noreply, %{state | seats: seats}, timeout(state)}
  end

  @impl true
  def handle_info({:EXIT, _from, _reason}, state), do: {:noreply, state, timeout(state)}

  @impl true
  def handle_info(msg, %__MODULE__{status: :open, module: module, assigns: assigns} = state) do
    state = msg |> module.handle_info(assigns) |> handle(state)
    {:noreply, state, timeout(state)}
  end

  @impl true
  def handle_info(_msg, state), do: {:noreply, state, timeout(state)}

  @impl true
  def handle_call(
        {:poll, token, user_version},
        from,
        %__MODULE__{
          module: module,
          version: theater_version,
          assigns: assigns,
          seats: seats,
          status: status
        } = state
      ) do
    case Map.fetch(seats, token) do
      {:ok, seat} ->
        %Seat{version: seat_version} =
          seat = Seat.update(seat, user_version, from)

        case Seat.valid_from(seat, theater_version) do
          nil ->
            {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}

          _ ->
            {seat, diff} =
              Seat.diff_and_update_seat(seat, module, assigns, theater_version)

            {:reply, {:ok, theater_version, seat_version, diff, status},
             %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
        end

      :error ->
        {:reply, {:error, :conflict}, timeout(state)}
    end
  end

  @impl true
  def handle_call(
        {:load, token, session, params, locale},
        _from,
        %__MODULE__{
          module: module,
          name: name,
          assigns: assigns,
          seats: seats,
          status: status
        } = state
      ) do
    %Seat{flashes: flashes} =
      seat =
      case Map.fetch(seats, token) do
        {:ok, seat} ->
          Logger.debug("reinitializing seat #{token} for theater #{inspect(module)} #{name}")
          Seat.terminate(seat)
          Seat.init(seat.flashes, module.session_keys(), session, locale)

        :error ->
          Logger.debug("initializing seat #{token} for theater #{inspect(module)} #{name}")

          assigns
          |> module.init_flashes()
          |> Seat.init(module.session_keys(), session, locale)
      end

    # only run user code when the theater is still open. user code can modify assigns/status
    {%Seat{version: seat_version} = seat,
     %__MODULE__{status: status, assigns: assigns, version: theater_version} = state} =
      case status do
        :open ->
          params
          |> Map.put("action", "load")
          |> module.handle_post(flashes, assigns)
          |> handle(seat, state)

        _ ->
          {seat, state}
      end

    {seat, body} = Seat.load_and_update_seat(seat, module, assigns, theater_version)
    Seat.write_back(seat.flashes, module.session_keys(), session, token)

    {:reply, {:ok, theater_version, seat_version, body, status},
     %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
  end

  @impl true
  def handle_cast(:show, state) do
    state = state |> show_one() |> reshow()
    {:noreply, state, timeout(state)}
  end

  @impl true
  def handle_cast(
        {:post, token, session, params},
        %__MODULE__{
          status: :open,
          module: module,
          assigns: assigns,
          seats: seats
        } = state
      ) do
    case Map.fetch(seats, token) do
      :error ->
        Logger.warning("Ignoring post from unknown seat #{token}")
        {:noreply, state, @running_timeout}

      {:ok, %Seat{flashes: flashes} = seat} ->
        %Seat{flashes: flashes} = seat = Seat.flash(seat, module.reset_flashes(flashes))

        {seat, state} =
          params
          |> module.handle_post(flashes, assigns)
          |> handle(seat, state)

        Seat.write_back(seat.flashes, module.session_keys(), session, token)
        {:noreply, %{state | seats: Map.put(seats, token, seat)}, timeout(state)}
    end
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

  defp show_one(
         %__MODULE__{
           module: module,
           assigns: assigns,
           seats: seats,
           status: status,
           version: version
         } = state
       ) do
    state = %{state | show_pending?: false}

    # this loop will find the first occupied seat, show it, and halt setting show_pending? to true
    # If there is no seat to show, we just return ans show_pending? will be false
    # therefore, we can use this flag to decide whether to cast show message again
    # the loop is decoupled to let other messages in
    Enum.reduce_while(seats, state, fn {token, seat}, state ->
      case show_and_update_seat(seat, module, assigns, version, status) do
        false -> {:cont, state}
        seat -> {:halt, %{state | seats: Map.put(seats, token, seat), show_pending?: true}}
      end
    end)
  end

  defp show_and_update_seat(seat, module, assigns, theater_version, status) do
    case Seat.valid_from(seat, theater_version) do
      nil ->
        false

      from ->
        {%Seat{version: seat_version} = seat, diff} =
          Seat.diff_and_update_seat(seat, module, assigns, theater_version)

        GenServer.reply(from, {:ok, theater_version, seat_version, diff, status})
        seat
    end
  end

  defp timeout(%__MODULE__{status: :open}), do: @running_timeout
  defp timeout(_), do: @idle_timeout
end
