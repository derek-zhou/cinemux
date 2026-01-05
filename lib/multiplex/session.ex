defmodule Multiplex.Session do
  @moduledoc """
  handle session managements in the ets
  """

  alias :ets, as: ETS
  @ets_sessions Multiplex.Sessions

  def init() do
    ETS.new(@ets_sessions, [:duplicate_bag, :named_table, :public])
  end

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
  get all the key/value pair associated with the token, return a list of 3 tuple:
  token, key, value
  """
  def get(token), do: ETS.lookup(@ets_sessions, token)

  @doc ~S"""
  get all the key/value pair associated with the token, return a list of 3 tuple:
  token, key, value. If token does not exist in ETS, call the backup and cache it
  """
  def get_or_load(token) do
    case get(token) do
      [] -> load(token)
      list -> list
    end
  end

  @doc ~S"""
  associate user with token
  """
  def login(token, user) do
    add(token, user: user)

    case Application.get_env(:multiplex, :session_storage) do
      nil -> :ok
      storage -> apply(storage[:module], storage[:login] || :login, [token, user])
    end
  end

  @doc ~S"""
  dis-associate the user from token
  """
  def logout(token) do
    remove(token, :user)

    case Application.get_env(:multiplex, :session_storage) do
      nil -> :ok
      storage -> apply(storage[:module], storage[:logout] || :logout, [token])
    end
  end

  defp load(token) do
    case Application.get_env(:multiplex, :session_storage) do
      nil ->
        []

      storage ->
        case apply(storage[:module], storage[:load_session] || :load_session, [token]) do
          [] ->
            ETS.insert(@ets_sessions, {token, :__place_holder, true})
            [{token, :__place_holder, true}]

          keywords ->
            Enum.each(keywords, fn {key, value} ->
              ETS.insert(@ets_sessions, {token, key, value})
            end)

            Enum.map(keywords, fn {key, value} -> {token, key, value} end)
        end
    end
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
end
