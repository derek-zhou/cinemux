defmodule Multiplex.Session do
  @moduledoc """
  handle session managements in the ets
  """

  alias :ets, as: ETS
  use GenServer
  require Logger
  @ets_sessions Multiplex.Sessions
  @background_delay 3600

  defstruct stack: [], queue: []

  @doc """
  login the user to the token in the persistent storage
  """
  @callback login(token :: binary, user :: term) :: :ok

  @doc """
  logout the user from the token in the persistent storage
  """
  @callback logout(token :: binary) :: :ok

  @doc """
  load the user sessions as a keyword list from the persistent storage
  """
  @callback load(token :: binary) :: list

  # client

  @doc false
  def start_link(default) when is_list(default) do
    GenServer.start_link(__MODULE__, default, name: __MODULE__)
  end

  @impl true
  def init(_) do
    ETS.new(@ets_sessions, [:duplicate_bag, :named_table, :public])
    {:ok, %__MODULE__{}}
  end

  @impl true
  def handle_cast({:enqueue, token}, %__MODULE__{stack: stack} = state) do
    {:noreply, cancel_expired(%{state | stack: [{token, NaiveDateTime.utc_now()} | stack]})}
  end

  @doc """
  clean up untouched session, return :ok
  """
  def clean_up(token), do: GenServer.cast(__MODULE__, {:enqueue, token})

  @doc ~S"""
  add the key/value pair to be associated with the token
  """
  def put(token, key, value) do
    remove_key(token, key)
    ETS.insert(@ets_sessions, {token, key, value})
  end

  @doc ~S"""
  add the key/value pair to be associated with the token
  """
  def add(token, keywords) do
    remove_keys(token, Keyword.keys(keywords))
    Enum.each(keywords, fn {key, value} -> ETS.insert(@ets_sessions, {token, key, value}) end)
  end

  @doc ~S"""
  remove the key/value pair to be associated with the token
  """
  def remove(token, keys) when is_list(keys), do: remove_keys(token, keys)
  def remove(token, key), do: remove_key(token, key)

  @doc ~S"""
  remove all key/value pair associated with the token
  """
  def delete(token), do: ETS.delete(@ets_sessions, token)

  @doc ~S"""
  get all the key/value pair associated with the token, return a keyword list of {key, value}
  """
  def get(token) do
    @ets_sessions
    |> ETS.lookup(token)
    |> Enum.map(fn {_token, key, value} -> {key, value} end)
  end

  @doc ~S"""
  get all the key/value pair associated with the token, return a list of 3 tuple:
  token, key, value. If token does not exist in ETS, call the backup and cache it
  """
  def get_or_load(token, opts) do
    case get(token) do
      [] -> load(token, Keyword.get(opts, :session_storage))
      list -> list
    end
  end

  @doc ~S"""
  associate user with token
  """
  def login(token, user, storage_module) do
    add(token, user: user)
    if storage_module, do: storage_module.login(token, user), else: :ok
  end

  @doc ~S"""
  dis-associate the user from token
  """
  def logout(token, storage_module) do
    remove(token, :user)
    if storage_module, do: storage_module.logout(token), else: :ok
  end

  defp load(token, storage_module) do
    if storage_module do
      case storage_module.load(token) do
        [] ->
          []

        keywords ->
          Enum.each(keywords, fn {key, value} ->
            ETS.insert(@ets_sessions, {token, key, value})
          end)

          keywords
      end
    else
      []
    end
  end

  defp has_key?(token, key) do
    @ets_sessions
    |> ETS.lookup(token)
    |> Enum.any?(fn item -> elem(item, 1) == key end)
  end

  defp remove_key(token, key) do
    case ETS.lookup(@ets_sessions, token) do
      [] ->
        :ok

      old_sessions ->
        Enum.each(old_sessions, fn
          {_token, ^key, _value} = object -> ETS.delete_object(@ets_sessions, object)
          _ -> :ok
        end)
    end
  end

  defp remove_keys(token, keys) do
    case ETS.lookup(@ets_sessions, token) do
      [] ->
        :ok

      old_sessions ->
        set = MapSet.new(keys)

        Enum.each(old_sessions, fn object ->
          if MapSet.member?(set, elem(object, 1)) do
            ETS.delete_object(@ets_sessions, object)
          end
        end)
    end
  end

  defp cancel_expired(%__MODULE__{queue: [], stack: stack} = state) do
    %{state | queue: Enum.reverse(stack), stack: []}
  end

  defp cancel_expired(%__MODULE__{queue: [{token, time} | tail]} = state) do
    expire_date = NaiveDateTime.utc_now() |> NaiveDateTime.add(0 - @background_delay)

    if NaiveDateTime.diff(time, expire_date) < 0 do
      unless has_key?(token, :user), do: delete(token)
      cancel_expired(%{state | queue: tail})
    else
      state
    end
  end
end
