defmodule Multiplex.Scene do
  @moduledoc """
  I am the behaviour module for stackable scenes, which are state-less pages
  """

  require Logger
  alias Multiplex.Html

  @doc """
  handle a load from the user
  return
  {:ok, data, session_diff \\ []} for a data to be used in redering
  {:redirect, url, session_diff \\ []} for an redirect
  {:error, reason} for an error
  """
  @callback handle_load(params :: map, path_info :: list, session :: map) ::
              {:ok, map, list} | {:redirect, String.t(), list} | {:error, term}

  @doc """
  handle a post from the user
  return
  {:ok, data} to send a html patch only
  {:ok, data, session_diff} to send a html patch and update the session
  {:redirect, url, session_diff \\ []} for an redirect and the diff to update session
  {:error, reason}
  """
  @callback handle_post(params :: map, path_info :: list, session :: map) ::
              {:ok, map, list} | {:redirect, String.t(), list} | {:error, term}

  @doc """
  handle a upload from the user
  {:ok, data} to send a html patch only
  {:ok, data, session_diff} to send a html patch and update the session
  {:redirect, url, session_diff} for an redirect and the diff to update session
  {:error, reason}
  """
  @callback handle_upload(data :: binary, attrs :: map, path_info :: list, session :: map) ::
              {:ok, map, list} | {:redirect, String.t(), list} | {:error, term}

  @doc """
  render the specific scene with assigns,
  return a HTML AST for base layer or a map of HTML AST for upper layer
  """
  @callback render(assigns :: map) :: term | map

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
      {:ok, data} -> {:ok, module.render(data)}
      {:ok, data, session_diff} -> {:ok, module.render(data), session_diff}
      ret -> ret
    end
  end

  @doc """
  scene does not support polling
  """
  def poll(_, _, _, _), do: {:error, :not_acceptable}

  @doc """
  upload of opaque data to the scene
  return
  {:ok, session_diff}
  {:ok, data, session_diff}
  {:error, reason} for an error
  """
  def upload(module, path_info, _token, session, body, attrs) do
    case module.handle_upload(body, attrs, path_info, session) do
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      {:ok, data, session_diff} -> {:ok, Html.make_patch(module.render(data)), session_diff}
      error -> error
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
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      {:ok, data, session_diff} -> {:ok, Html.make_patch(module.render(data)), session_diff}
      error -> error
    end
  end
end
