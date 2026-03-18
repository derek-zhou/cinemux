defmodule Multiplex.Scene do
  @moduledoc """
  I am the behaviour module for stackable scenes, which are state-less pages
  """

  require Logger
  alias Multiplex.Html

  @doc """
  handle a load from the user
  return
  {:ok, data} for a data to be used in redering
  {:redirect, url, session_diff} for an redirect and the diff to update session
  {:error, reason} for an error
  """
  @callback handle_load(params :: map, path_info :: list, session :: map) ::
              {:ok, map} | {:error, term} | {:redirect, String.t(), list}

  @doc """
  handle a post from the user
  return
  {:ok, session_diff}
  {:ok, data, rendering_func}
  {:ok, data, rendering_func, session_diff}
  {:error, reason}
  """
  @callback handle_post(params :: map, path_info :: list, session :: map) ::
              {:ok, list} | {:ok, map, fun} | {:ok, map, fun, list} | {:error, term}

  @doc """
  handle a upload from the user
  {:ok, session_diff}
  {:ok, data, rendering_func}
  {:ok, data, rendering_func, session_diff}
  {:error, reason}
  """
  @callback handle_upload(data :: binary, attrs :: map, path_info :: list, session :: map) ::
              {:ok, list} | {:ok, map, fun} | {:ok, map, fun, list} | {:error, term}

  @doc """
  render the specific theater with assigns,
  return a HTML AST for base layer or a map of HTML AST for upper layer
  """
  @callback render(assigns :: map) :: term | map

  @doc """
  the list of keys in session to be used in redering
  """
  @callback session_keys() :: list

  @doc """
  return the module Scene
  """
  @callback kind() :: atom

  @doc """
  return the previous layer module, or nil
  """
  @callback previous() :: atom

  @doc """
  initial page load of the scene
  return
  {:ok, data} for a html AST (base layer) or a html AST map
  {:redirect, url, session_diff} for a redirect to another url, with session diff
  {:error, reason} for an error
  """
  def load(module, path_info, _token, session, params) do
    case module.handle_load(params, path_info, session) do
      {:ok, data} ->
        map =
          module
          |> copy_session_keys(session)
          |> merge(data)
          |> module.render()

        {:ok, map}

      ret ->
        ret
    end
  end

  @doc """
  scene does not support polling
  """
  def poll(_, _, _), do: {:error, :not_acceptable}

  @doc """
  upload of opaque data to the scene
  return
  {:ok, session_diff}
  {:ok, data, session_diff}
  {:error, reason} for an error
  """
  def upload(module, path_info, _token, session, body, attrs) do
    case module.handle_upload(body, attrs, path_info, session) do
      {:ok, session_diff} ->
        {:ok, session_diff}

      {:ok, data, rendering_func} ->
        map =
          module
          |> copy_session_keys(session)
          |> merge(data)
          |> rendering_func.()

        {:ok, Html.make_patch(map), []}

      {:ok, data, rendering_func, session_diff} ->
        map =
          module
          |> copy_session_keys(session)
          |> merge(data)
          |> rendering_func.()

        {:ok, Html.make_patch(map), session_diff}

      error ->
        error
    end
  end

  @doc """
  form post to the scene
  {:ok, session_diff}
  {:ok, data, session_diff}
  {:error, reason} for an error
  """
  def post(module, path_info, _token, session, params) do
    case module.handle_post(params, path_info, session) do
      {:ok, session_diff} ->
        {:ok, session_diff}

      {:ok, data, rendering_func} ->
        map =
          module
          |> copy_session_keys(session)
          |> merge(data)
          |> rendering_func.()

        {:ok, Html.make_patch(map), []}

      {:ok, data, rendering_func, session_diff} ->
        map =
          module
          |> copy_session_keys(session)
          |> merge(data)
          |> rendering_func.()

        {:ok, Html.make_patch(map), session_diff}

      error ->
        error
    end
  end

  defp copy_session_keys(module, session) do
    Enum.reduce(module.session_keys(), %{}, fn key, assigns ->
      case Map.fetch(session, key) do
        {:ok, value} -> Map.put(assigns, key, value)
        :error -> Map.put(assigns, key, nil)
      end
    end)
  end

  defp merge(map, nil), do: map
  defp merge(map, struct), do: Map.merge(map, Map.delete(struct, :__struct__))
end
