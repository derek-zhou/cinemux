defmodule Multiplex.Controller do
  import Plug.Conn
  alias Multiplex.{Html, Session}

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
    |> module.kind().load(path_info, token, session, params)
    |> handle_load(conn, module)
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :polling,
            plug_session: session
          },
          path_info: path_info
        } = conn,
        module
      ) do
    module
    |> module.kind().poll(path_info, token, session, get_dom_version(conn))
    |> handle_update(conn, module)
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
    |> handle_update(conn, module)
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
    |> handle_update(conn, module)
  end

  def init(options) do
    # initialize options
    options
  end

  defp get_dom_version(conn) do
    with [str | _] <- get_req_header(conn, "x-dom-version"),
         [major, minor] <- String.split(str, "."),
         {major, ""} <- Integer.parse(major),
         {minor, ""} <- Integer.parse(minor) do
      {major, minor}
    else
      _ ->
	Logger.error("Failed to get DOM version from headers")
	{0, 0}
    end
  end

  defp page_error(conn, module, status, message \\ "") do
    conn
    |> put_status(status)
    |> module.page_error(status, message)
  end

  defp flash_error(conn, module, status, message \\ "") do
    conn
    |> put_status(status)
    |> module.flash_error(status, message)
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
    case get_req_header(conn, "x-upload-file-name") do
      [name] -> name
      _ -> "_"
    end
  end

  defp get_upload_attrs(conn) do
    {type, subtype} = content_type(conn)
    filename = file_name(conn)
    %{type: type, subtype: subtype, filename: filename}
  end

  defp diff_map(new, old) do
    Enum.filter(new, fn {k, v} ->
      case Map.fetch(old, k) do
        {:ok, ^v} -> false
        _ -> true
      end
    end)
  end

  defp handle_update(:ok, conn, _module) do
    send_resp(conn, :no_content, "")
  end

  defp handle_update({:ok, data}, conn, _module) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
  end

  defp handle_update({:ok, data, session}, conn, module) do
    Session.add(conn.private.theater_session_token, diff_map(session, conn.private.plug_session))
    handle_update({:ok, data}, conn, module)
  end

  defp handle_update({:error, reason}, conn, module) when is_atom(reason) do
    flash_error(conn, module, reason)
  end

  defp handle_update({:error, reason}, conn, module) do
    flash_error(conn, module, :bad_request, inspect(reason))
  end

  defp handle_update(_, conn, module) do
    flash_error(conn, module, :internal_server_error)
  end

  defp handle_load({:ok, ast}, conn, _module) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(ast))
  end

  defp handle_load({:error, reason, session}, conn, module) do
    Session.add(conn.private.theater_session_token, diff_map(session, conn.private.plug_session))
    handle_load({:error, reason}, conn, module)
  end

  defp handle_load({:error, {:found, url}}, conn, module) do
    conn
    |> put_resp_header("location", url)
    |> page_error(module, :found, url)
  end

  defp handle_load({:error, reason}, conn, module) when is_atom(reason) do
    page_error(conn, module, reason)
  end

  defp handle_load({:error, reason}, conn, module) do
    page_error(conn, module, :bad_request, inspect(reason))
  end

  defp handle_load(_, conn, module) do
    page_error(conn, module, :internal_server_error)
  end
end
