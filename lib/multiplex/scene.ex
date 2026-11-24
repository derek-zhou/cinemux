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
  @callback handle_load(arg :: term, params :: map, token :: binary, session :: map) ::
              {:ok, map} | {:redirect, String.t()} | {:error, term}

  @doc """
  handle a post from the user
  return
  {:ok, data} to send a html patch
  {:redirect, url} for an redirect
  {:error, reason}
  """
  @callback handle_post(params :: map, token :: binary, session :: map) ::
              {:ok, map} | {:redirect, String.t()} | {:error, term}

  @doc """
  render the specific scene with assigns,
  return a HTML AST for base layer or a map of HTML AST for upper layer
  """
  @callback render(assigns :: map) :: term | map

  @doc """
  return the previous layer module, or nil
  """
  @callback previous() :: atom

  defmacro __using__(_) do
    quote do
      alias Multiplex.Scene
      import Plug.Conn
      @behaviour Plug
      @behaviour Scene

      @impl Plug
      def init(opts), do: opts

      @impl Plug
      def call(
            %Plug.Conn{
              private: %{
                theater_session_token: token,
                theater_access_type: :load,
                plug_session: session
              },
              params: params
            } = conn,
            arg
          ) do
        __MODULE__
        |> Scene.fresh_load(arg, token, session, params)
        |> Multiplex.Controller.handle_load(conn)
      end

      @impl Plug
      def call(
            %Plug.Conn{
              private: %{
                theater_session_token: token,
                theater_access_type: :action,
                plug_session: session
              },
              params: params
            } = conn,
            _arg
          ) do
        __MODULE__
        |> Scene.post(token, session, params)
        |> Multiplex.Controller.handle_update(conn)
      end

      @impl Plug
      def call(conn, _arg), do: Multiplex.Controller.handle_load({:error, :bad_request}, conn)

      @impl Scene
      def previous(), do: nil

      @impl Scene
      def handle_load(_arg, _params, _token, _session), do: {:ok, nil}

      @impl Scene
      def handle_post(_params, _token, _session) do
        {:error, "Posting not supported"}
      end

      defoverridable Scene
    end
  end

  @doc """
  load the scene, including all layers of scenes underneath
  """
  def fresh_load(module, arg, token, session, params) do
    with {:ok, ast} <- recursive_load(module.previous(), token, session, params),
         {:ok, top} <- load(module, arg, token, session, params) do
      {:ok, if(ast, do: Html.patch_ast(ast, top), else: top)}
    else
      ret -> ret
    end
  end

  @doc """
  load the scene as the base, including all layers of scenes underneath
  """
  def recursive_load(nil, _token, _session, _params), do: {:ok, nil}

  def recursive_load(module, token, session, params) do
    fresh_load(module, nil, token, session, params)
  end

  defp load(module, arg, token, session, params) do
    case module.handle_load(arg, params, token, session) do
      {:ok, data} -> {:ok, module.render(data)}
      ret -> ret
    end
  end

  @doc """
  form post to the scene
  :ok for no action
  {:ok, data} for html patch
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def post(module, token, session, params) do
    case module.handle_post(params, token, session) do
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      error -> error
    end
  end
end
