defmodule Multiplex.Scene do
  @moduledoc """
  I am the behaviour module for stackable scenes, which are state-less pages
  """

  require Logger
  alias Multiplex.Html

  @doc """
  handle a load from the user
  return
  {:ok, ast} for a base layer html ast
  {:ok, map} for a html patch as a map
  {:error, reason, new_session} for an error and the updated session
  {:error, reason} for an error
  """
  @callback handle_load(params :: map, path_info :: list, session :: map) ::
              {:ok, ast :: list, session_diff :: list} | {:error, term}

  @doc """
  handle a post from the user
  return
  {:ok, map, new_session} for a html patch as a map, and the updated session
  {:error, reason} for an error
  """
  @callback handle_post(params :: map, path_info :: list, session :: map) ::
              {:ok, data :: list, new_session :: map} | {:error, term}

  @doc """
  handle a upload from the user
  {:ok, map, new_session} for a html patch as a map, and the updated session
  {:error, reason} for an error
  """
  @callback handle_upload(data :: binary, attrs :: map, path_info :: list, session :: map) ::
              {:ok, data :: list, new_session :: map} | {:error, term}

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
  {:ok, ast, new_session} for a html AST
  {:error, reason} for an error
  """
  def load(module, path_info, token, session, params) do
    case module.previous() do
      nil ->
        module.handle_load(params, path_info, session)

      previous ->
        case load(previous, path_info, token, session, params) do
          {:ok, ast} ->
            case module.handle_load(params, path_info, session) do
              {:ok, map} -> {:ok, Html.patch_ast(ast, map)}
              ret -> ret
            end

          ret ->
            ret
        end
    end
  end

  @doc """
  scene does not support polling, stub to avoid error
  """
  def poll(module, _, _, _, _), do: {:error, "Polling not supported for #{inspect(module)}"}

  @doc """
  upload of opaque data to the scene
  return
  {:ok, data, session} for a html patch, and update the session
  {:error, reason} for an error
  """
  def upload(module, path_info, _token, session, body, attrs) do
    case module.handle_upload(body, attrs, path_info, session) do
      {:ok, map} -> {:ok, Html.make_patch(map)}
      {:ok, map, session} -> {:ok, Html.make_patch(map), session}
      error -> errlr
    end
  end

  @doc """
  form post to the scene
  return
  {:ok, data, session} for a html patch, and update the session
  {:error, reason} for an error
  """
  def post(module, path_info, _token, session, params) do
    case module.handle_post(params, path_info, session) do
      {:ok, map} -> {:ok, Html.make_patch(map)}
      {:ok, map, session} -> {:ok, Html.make_patch(map), session}
      error -> error
    end
  end
end
