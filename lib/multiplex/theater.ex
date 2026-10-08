defmodule Multiplex.Theater do
  @moduledoc """
  I am a Genserver that keep track of state and render into HTML
  """

  # make polling timeout somewhat smaller than running timeout to keep theater running
  @polling_timeout 540_000

  alias Multiplex.{Seat, Theater, Html, Scene}

  require Logger
  use GenServer, restart: :transient

  defstruct module: nil,
            # the path I am registered with
            path: "",
            # current version of the state
            version: 0,
            show_pending?: false,
            # state for rendering, o struct defined by the callback module
            assigns: nil,
            # token => seat, a seat is a map of
            # %{from: from, version: version, history: %{past_version => data}}
            # we need to keep a few past versions because user may drop and reconnect
            seats: %{}

  @type t :: %Theater{
          module: module,
          path: String.t(),
          version: integer,
          show_pending?: boolean,
          assigns: term,
          seats: map
        }

  @doc """
  start the specific theater with a path_info (list of path segments) and a session.
  user module may refuse to start based on the session
  return {:ok, pid} or {:error, reason}
  the theater callback module should have some way to lookup augument itself, such via db
  If it cannot, return {:error reason}
  """
  @callback start(path_info :: list, session :: map, token :: binary) ::
              {:ok, pid} | {:error, term}

  @doc """
  boot the specific theater, return {:ok, path} to find the theater or an error
  at least one of boot and start should be supported per theater
  """
  @callback boot(arg :: term) :: {:ok, path :: String.t()} | {:error, term}

  @doc """
  init the specific theater, return an user theater state to be used as assigns or error
  """
  @callback init_assigns(arg :: term) :: {:ok, term} | {:continue, term} | {:error, term}

  @doc """
  clean up the specific theater, return :terminate or :hibernate
  """
  @callback cleanup(assigns :: term) :: :terminate | :hibernate

  @doc """
  render the specific theater with assigns, return :ok for rendering, or error or redirect
  error or redirect will delete he seat
  """
  @callback pre_render(flashes :: term, assigns :: term) ::
              :ok | {:error, term} | {:redirect, String.t()}

  @doc """
  render the specific theater with assigns, return a map of HTML ast
  """
  @callback render(assigns :: map) :: map

  @doc """
  Invoked to handle exit messages.
  return new_assigns
  """
  @callback handle_exit(from :: pid, reason :: term, assigns :: term) :: term

  @doc """
  Return the timeout delay in milliseconds
  """
  @callback timeout(assigns :: term) :: integer

  @doc """
  Invoked to handle messages from other Elixir processes.
  return new_assigns
  """
  @callback handle_info(msg :: term, assigns :: term) :: term

  @doc """
  Invoked to handle continuation of init.
  return new_assigns
  """
  @callback handle_continue(assigns :: term) :: term

  @doc """
  Invoked to handle posts from user
  return {new_flashes, new_assigns}
  """
  @callback handle_post(params :: map, flashes :: term, assigns :: term, token :: binary) ::
              {new_flashes :: term, new_assigns :: term}

  @doc """
  Invoked to handle uploads from user
  return {new_flashes, new_assigns}
  """
  @callback handle_upload(
              data :: binary,
              attrs :: map,
              flashes :: term,
              assigns :: term,
              token :: binary
            ) ::
              {new_flashes :: term, new_assigns :: term}

  @doc """
  Invoked to generate a blank flash storage from the theater assigns and the user session
  callback module can block unwanted user from entering
  """
  @callback init_flashes(
              assigns :: term,
              params :: map,
              session :: map,
              token :: binary
            ) ::
              {:ok, term} | {:error, term}

  @doc """
  return the previous layer module, must be a scene
  """
  @callback previous() :: atom

  @optional_callbacks handle_continue: 1

  defmacro __using__(_) do
    quote do
      alias Multiplex.{Theater, Seat}
      import Plug.Conn
      @behaviour Plug
      @behaviour Theater

      @impl Plug
      def init(opts), do: opts

      @impl Plug
      def call(
            %Plug.Conn{
              private: %{
                theater_session_token: token,
                theater_access_type: :load,
                plug_session: session,
                theater_pid: pid
              },
              params: params
            } = conn,
            _arg
          ) do
        __MODULE__
        |> Theater.reuse_load(pid, token, session, params)
        |> Multiplex.Controller.handle_load(conn)
      end

      @impl Plug
      def call(
            %Plug.Conn{
              private: %{
                theater_session_token: token,
                theater_access_type: :load,
                plug_session: session
              },
              path_info: path_info,
              params: params
            } = conn,
            _arg
          ) do
        __MODULE__
        |> Theater.fresh_load(path_info, token, session, params)
        |> Multiplex.Controller.handle_load(conn)
      end

      @impl Plug
      def call(conn, _arg), do: Multiplex.Controller.handle_load({:error, :bad_request}, conn)

      @impl Theater
      def cleanup(_assigns), do: :terminate

      @impl Theater
      def handle_exit(_pid, _reason, assigns), do: assigns

      @impl Theater
      def handle_info(_msg, assigns), do: assigns

      @impl Theater
      def handle_post(_params, flashes, assigns, _token), do: {flashes, assigns}

      @impl Theater
      def handle_upload(_data, _attrs, flashes, assigns, _token), do: {flashes, assigns}

      @impl Theater
      def boot(_arg), do: {:error, :bad_request}

      @impl Theater
      def start(_path_info, _session, _token), do: {:error, :not_found}

      @impl Theater
      def init_flashes(_assigns, _params, _session, _token), do: {:ok, nil}

      @impl Theater
      def pre_render(_flashes, _assigns), do: :ok

      @impl Theater
      def timeout(_assigns), do: Theater.default_timeout()

      defoverridable Theater
    end
  end

  def default_timeout(), do: 1_200_000

  @doc """
  do the update for this theater
  """
  def perform_update(pid, token, version) do
    try do
      GenServer.call(pid, {:dispatch, token, version}, @polling_timeout)
    catch
      :exit, {:timeout, _} -> {:error, :no_content}
      :exit, {:noproc, _} -> {:error, :gone}
      _kind, _value -> {:error, :internal_server_error}
    end
  end

  @doc """
  do the post for this theater
  """
  def perform_post(pid, token, params) do
    GenServer.cast(pid, {:post, token, params})
  end

  @doc """
  do the post for this theater
  """
  def perform_upload(pid, token, body, attrs) do
    GenServer.cast(pid, {:upload, token, body, attrs})
  end

  @doc """
  freshly load the theater, including all layers of scenes underneath
  """
  def fresh_load(module, path_info, token, session, params) do
    case Scene.recursive_load(module.previous(), nil, token, session, params) do
      {:ok, ast} ->
        case module.start(path_info, session, token) do
          {:ok, pid} ->
            case load(pid, token, session, params) do
              {:ok, map} -> {:ok, Html.patch_ast(ast, map)}
              ret -> ret
            end

          error ->
            error
        end

      ret ->
        ret
    end
  end

  @doc """
  reuse the existinf pid load the theater, including all layers of scenes underneath
  """
  def reuse_load(module, pid, token, session, params) do
    case Scene.recursive_load(module.previous(), nil, token, session, params) do
      {:ok, ast} ->
        case load(pid, token, session, params) do
          {:ok, map} -> {:ok, Html.patch_ast(ast, map)}
          ret -> ret
        end

      ret ->
        ret
    end
  end

  defp load(pid, token, session, params) do
    try do
      GenServer.call(pid, {:load, token, session, params, Gettext.get_locale()})
    catch
      :exit, {:noproc, _} -> {:error, :gone}
      _kind, _value -> {:error, :internal_server_error}
    end
  end

  @doc """
  start the theater
  """
  def start(module, path, arg, supervisor, registry) do
    case DynamicSupervisor.start_child(
           supervisor,
           {__MODULE__, [module: module, path: path, arg: arg, registry: registry]}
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

  def start_link(args) do
    path = args[:path]
    registry = args[:registry]
    GenServer.start_link(__MODULE__, args, name: {:via, Registry, {registry, path}})
  end

  @impl true
  def init(args) do
    module = args[:module]
    path = args[:path]
    arg = args[:arg]
    Process.flag(:trap_exit, true)

    case module.init_assigns(arg) do
      {:error, reason} ->
        {:error, reason}

      {:ok, assigns} ->
        {:ok, %__MODULE__{module: module, path: path, assigns: assigns}, module.timeout(assigns)}

      {:continue, assigns} ->
        {:ok, %__MODULE__{module: module, path: path, assigns: assigns}, {:continue, nil}}
    end
  end

  @impl true
  def handle_continue(_, %__MODULE__{module: module, assigns: assigns} = state) do
    {:noreply, %{state | assigns: module.handle_continue(assigns)}, module.timeout(assigns)}
  end

  @impl true
  def terminate(:normal, _state), do: :ok

  def terminate(_reason, %__MODULE__{module: module, assigns: assigns, seats: seats}) do
    Enum.each(seats, fn {_token, seat} -> Seat.terminate(seat) end)
    module.cleanup(assigns)
  end

  @impl true
  def handle_info(:timeout, %__MODULE__{module: module, assigns: assigns, seats: seats} = state) do
    Enum.each(seats, fn {_token, seat} -> Seat.terminate(seat) end)

    case module.cleanup(assigns) do
      :terminate -> {:stop, :normal, %{state | seats: %{}}}
      :hibernate -> {:noreply, %{state | seats: %{}}, :hibernate}
    end
  end

  @impl true
  def handle_info(
        {:EXIT, from, reason},
        %__MODULE__{module: module, assigns: assigns, seats: seats} = state
      ) do
    state = assign(state, module.handle_exit(from, reason, assigns))

    seats =
      seats
      |> Enum.map(fn {token, seat} -> {token, Seat.exit(seat, from)} end)
      |> Map.new()

    {:noreply, %{state | seats: seats}, module.timeout(state.assigns)}
  end

  @impl true
  def handle_info(msg, %__MODULE__{assigns: assigns, module: module} = state) do
    state = assign(state, module.handle_info(msg, assigns))
    {:noreply, state, module.timeout(state.assigns)}
  end

  @impl true
  def handle_call(
        {:dispatch, token, user_version},
        from,
        %__MODULE__{module: module, assigns: assigns, seats: seats} = state
      ) do
    timeout = module.timeout(assigns)

    case Map.fetch(seats, token) do
      {:ok, seat} ->
        if user_version do
          seat = Seat.update(seat, user_version, from)

          case Seat.valid_from(seat, state.version) do
            nil ->
              {:noreply, %{state | seats: update_map(seats, token, seat)}, timeout}

            _ ->
              {seat, ret} = Seat.diff_and_update_seat(seat, state)
              {:reply, ret, %{state | seats: update_map(seats, token, seat)}, timeout}
          end
        else
          {:reply, :ok, state, timeout}
        end

      :error ->
        {:reply, {:error, :gone}, state, timeout}
    end
  end

  @impl true
  def handle_call(
        {:load, token, session, params, locale},
        _from,
        %__MODULE__{module: module, assigns: assigns, seats: seats} = state
      ) do
    timeout = module.timeout(assigns)
    seats |> Map.get(token) |> Seat.terminate()

    case module.init_flashes(assigns, params, session, token) do
      {:ok, flashes} ->
        seat = Seat.init(flashes, locale)
        {seat, ret} = Seat.load_and_update_seat(seat, state)
        {:reply, ret, %{state | seats: update_map(seats, token, seat)}, timeout}

      error ->
        {:reply, error, state, timeout}
    end
  end

  @impl true
  def handle_cast(
        {:post, token, params},
        %__MODULE__{assigns: assigns, module: module, seats: seats} = state
      ) do
    case Map.fetch(seats, token) do
      {:ok, %Seat{flashes: flashes} = seat} ->
        {flashes, assigns} = module.handle_post(params, flashes, assigns, token)
        seat = Seat.flash(seat, flashes)
        state = assign(state, assigns)
        timeout = module.timeout(assigns)
        {:noreply, %{state | seats: update_map(seats, token, seat)}, timeout}

      :error ->
        Logger.error("Missing seat in theater #{inspect(module)}")
        {:noreply, state, module.timeout(assigns)}
    end
  end

  @impl true
  def handle_cast(
        {:upload, token, data, attrs},
        %__MODULE__{assigns: assigns, module: module, seats: seats} = state
      ) do
    case Map.fetch(seats, token) do
      {:ok, %Seat{flashes: flashes} = seat} ->
        {flashes, assigns} = module.handle_upload(data, attrs, flashes, assigns, token)
        seat = Seat.flash(seat, flashes)
        state = assign(state, assigns)
        timeout = module.timeout(assigns)
        {:noreply, %{state | seats: update_map(seats, token, seat)}, timeout}

      :error ->
        Logger.error("Missing seat in theater #{inspect(module)}")
        {:noreply, state, module.timeout(assigns)}
    end
  end

  @impl true
  def handle_cast(:show, %__MODULE__{assigns: assigns, module: module} = state) do
    state = state |> show_one() |> reshow()
    {:noreply, state, module.timeout(assigns)}
  end

  @doc """
  the link of this theater
  """
  def theater_link(%__MODULE__{path: path}), do: {:link, nil, rel: "theater", href: path}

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

  defp assign(%__MODULE__{assigns: assigns} = state, assigns), do: show(state)

  defp assign(%__MODULE__{version: version} = state, assigns) do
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
        seat -> {:halt, %{state | seats: update_map(seats, token, seat), show_pending?: true}}
      end
    end)
  end

  defp show_and_update_seat(seat, theater) do
    case Seat.valid_from(seat, theater.version) do
      nil ->
        false

      from ->
        {seat, ret} = Seat.diff_and_update_seat(seat, theater)
        GenServer.reply(from, ret)
        seat
    end
  end

  defp update_map(map, key, nil), do: Map.delete(map, key)
  defp update_map(map, key, value), do: Map.put(map, key, value)
end
