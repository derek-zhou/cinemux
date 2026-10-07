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
  @callback handle_post(arg :: term, params :: map, token :: binary, session :: map) ::
              {:ok, map} | {:redirect, String.t()} | {:error, term}

  @doc """
  handle a upload from the user
  {:ok, data} to send a html patch
  {:redirect, url} for an redirect
  {:error, reason}
  """
  @callback handle_upload(
              arg :: term,
              data :: binary,
              attrs :: map,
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
              path_info: path_info,
              params: params
            } = conn,
            arg
          ) do
        params = Multiplex.Plugs.add_referer(conn, params)

        arg
        |> recursive_load(path_info, token, session, params)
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
              body_params: %Plug.Conn.Unfetched{}
            } = conn,
            arg
          ) do
        {:ok, body, conn} = read_body(conn)
        attrs = Multiplex.Plugs.get_upload_attrs(conn)

        __MODULE__
        |> Scene.upload(arg, token, session, body, attrs)
        |> Multiplex.Controller.handle_update(conn)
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
            arg
          ) do
        __MODULE__
        |> Scene.post(arg, token, session, params)
        |> Multiplex.Controller.handle_update(conn)
      end

      @impl Plug
      def call(conn, _arg), do: Multiplex.Controller.handle_load({:error, :bad_request}, conn)

      @impl Scene
      def previous(), do: nil

      @impl Scene
      def handle_load(_arg, _params, _token, _session), do: {:ok, nil}

      @impl Scene
      def handle_upload(_arg, _data, _attrs, _token, _session) do
        {:error, "Uploading not supported"}
      end

      @impl Scene
      def handle_post(_arg, _params, _token, _session) do
        {:error, "Posting not supported"}
      end

      defoverridable Scene

      def recursive_load(arg, path_info, token, session, params) do
        Scene.recursive_load(__MODULE__, arg, path_info, token, session, params)
      end
    end
  end

  @doc """
  return the previous layer of this scene
  """
  def recursive_load(module, arg, path_info, token, session, params) do
    case module.previous() do
      nil ->
        load(module, arg, token, session, params)

      prev ->
        case prev.recursive_load(arg, path_info, token, session, params) do
          {:ok, ast} ->
            case load(module, arg, token, session, params) do
              {:ok, map} -> {:ok, Html.patch_ast(ast, map)}
              ret -> ret
            end

          ret ->
            ret
        end
    end
  end

  @doc """
  initial page load of the scene
  return
  {:ok, data} for a html AST (base layer) or a html AST map
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def load(module, arg, token, session, params) do
    case module.handle_load(arg, params, token, session) do
      {:ok, data} -> {:ok, module.render(data)}
      ret -> ret
    end
  end

  @doc """
  upload of opaque data to the scene
  return
  :ok for no action
  {:ok, data} for html patch
  {:redirect, url} for a redirect to another url
  {:error, reason} for an error
  """
  def upload(module, arg, token, session, body, attrs) do
    case module.handle_upload(arg, body, attrs, token, session) do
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
  def post(module, arg, token, session, params) do
    case module.handle_post(arg, params, token, session) do
      {:ok, data} -> {:ok, Html.make_patch(module.render(data))}
      error -> error
    end
  end
end
