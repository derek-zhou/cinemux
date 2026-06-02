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
  {:redirect, url} for an redirect
  {:error, reason} for an error
  """
  @callback handle_load(params :: map, path_info :: list, token :: binary, session :: map) ::
              {:ok, map} | {:redirect, String.t()} | {:error, term}

  @doc """
  let callback module to decide the next url
  return
  :ok for no action
  {:redirect, url} for an redirect
  {:error, reason}
  """
  @callback dispatch(params :: map) :: :ok | {:redirect, String.t()} | {:error, term}

  @doc """
  handle a post from the user
  return
  {:ok, data} to send a html patch
  {:redirect, url} for an redirect
  {:error, reason}
  """
  @callback handle_post(params :: map, path_info :: list, token :: binary, session :: map) ::
              {:ok, map} | {:redirect, String.t()} | {:error, term}

  @doc """
  handle a upload from the user
  {:ok, data} to send a html patch
  {:redirect, url} for an redirect
  {:error, reason}
  """
  @callback handle_upload(
              data :: binary,
              attrs :: map,
              path_info :: list,
              token :: binary,
              session :: map
            ) ::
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
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def load(module, path_info, token, session, params) do
    case module.handle_load(params, path_info, token, session) do
      {:ok, data} -> {:ok, module.render(data)}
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
  :ok for no action
  {:ok, data} for html patch
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def upload(module, path_info, token, session, body, attrs) do
    case module.handle_upload(body, attrs, path_info, token, session) do
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      error -> error
    end
  end

  @doc """
  form post to the scene
  :ok for no action
  {:ok, data} for html patch
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def post(module, path_info, token, session, params) do
    case module.handle_post(params, path_info, token, session) do
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      error -> error
    end
  end

  @doc """
  use the scene to dispatch to a new location
  :ok for no action
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def dispatch(module, _path_info, _token, params), do: module.dispatch(params)
end
