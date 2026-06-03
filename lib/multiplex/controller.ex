defmodule Multiplex.Controller do
  @moduledoc """
  I am the plug adapter a Genserver that keep track of state and render into HTML of multiplex
  I support 4 kinds of access, each with possible outcomes

  1. initial page load (GET from the browser)
      1. success, render HTML
      2. redirect
      3. error

  2. polling (GET from js with version)
      1. success, render HTML
      2. error

  3. polling (GET from js, without version)
      1. success with no content
      2. success, render HTML
      3. redirect
      4. error

  4. file upload (POST from js with unfetched body params) same possible outcomes as above

  5. form posting (POST from js), same possible outcomes as above
  """

  import Plug.Conn
  alias Multiplex.{Html, Plugs}

  require Logger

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
        module
      ) do
    module
    |> load(path_info, token, session, params)
    |> handle_load(conn)
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :updating,
            theater_version: version
          },
          path_info: path_info
        } = conn,
        module
      ) do
    module
    |> module.kind().poll(path_info, token, version)
    |> handle_poll(conn)
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :updating
          },
          path_info: path_info,
          params: params
        } = conn,
        module
      ) do
    module
    |> module.kind().dispatch(path_info, token, params)
    |> handle_update(conn)
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            plug_session: session
          },
          body_params: %Plug.Conn.Unfetched{},
          path_info: path_info
        } = conn,
        module
      ) do
    {:ok, body, conn} = read_body(conn)
    attrs = get_upload_attrs(conn)

    module
    |> module.kind().upload(path_info, token, session, body, attrs)
    |> handle_update(conn)
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :action,
            plug_session: session
          },
          path_info: path_info,
          params: params
        } = conn,
        module
      ) do
    module
    |> module.kind().post(path_info, token, session, params)
    |> handle_update(conn)
  end

  def init(options) do
    # initialize options
    options
  end

  defp content_type(conn) do
    with [ct] <- get_req_header(conn, "content-type"),
         {:ok, type, subtype, _} <- Plug.Conn.Utils.content_type(ct) do
      {type, subtype}
    else
      _ -> {"application", "octet-stream"}
    end
  end

  defp file_name(conn) do
    with [name] <- get_req_header(conn, "x-upload-file-name"),
         {:ok, name} <- Base.decode64(name) do
      name
    else
      _ -> "default.bin"
    end
  end

  defp get_upload_attrs(conn) do
    {type, subtype} = content_type(conn)
    filename = file_name(conn)
    %{type: type, subtype: subtype, filename: filename}
  end

  defp handle_poll({:ok, data, major, minor}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> put_resp_header("x-theater-version", "#{major}.#{minor}")
    |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
  end

  defp handle_poll({:redirect, url}, conn) do
    conn
    |> put_resp_header("x-redirect-location", url)
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:no_content, "")
  end

  defp handle_poll({:error, reason}, conn) when is_atom(reason) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(reason, to_string(reason))
  end

  defp handle_poll({:error, reason}, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:bad_request, inspect(reason))
  end

  defp handle_poll(_, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:internal_server_error, "")
  end

  defp handle_update(:ok, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:no_content, "")
  end

  defp handle_update({:ok, data}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
  end

  defp handle_update({:redirect, url}, conn) do
    conn
    |> put_resp_header("x-redirect-location", url)
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:no_content, "")
  end

  defp handle_update({:error, reason}, conn) when is_atom(reason) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(reason, to_string(reason))
  end

  defp handle_update({:error, reason}, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:bad_request, inspect(reason))
  end

  defp handle_update(_, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:internal_server_error, "")
  end

  defp load(nil, _path_info, _token, _session, _params), do: {:ok, nil}

  defp load(module, path_info, token, session, params) do
    # possible returns see followed
    case load(module.previous(), path_info, token, session, params) do
      {:ok, ast} ->
        case module.kind().load(module, path_info, token, session, params) do
          {:ok, map} -> {:ok, Html.patch_ast(ast, map)}
          ret -> ret
        end

      ret ->
        ret
    end
  end

  defp handle_load({:ok, ast}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(ast))
  end

  defp handle_load({:redirect, url}, conn) do
    conn
    |> Plugs.update_session(referer: current_path(conn))
    |> put_resp_header("location", url)
    |> send_resp(:found, "")
  end

  defp handle_load({:error, reason}, conn) when is_atom(reason) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(reason, to_string(reason))
  end

  defp handle_load({:error, reason}, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:bad_request, inspect(reason))
  end

  defp handle_load(_, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:internal_server_error, "")
  end

  defp current_path(%Plug.Conn{request_path: path, query_string: nil}), do: path
  defp current_path(%Plug.Conn{request_path: path, query_string: ""}), do: path
  defp current_path(%Plug.Conn{request_path: path, query_string: query}), do: "#{path}?#{query}"
end
