defmodule Multiplex.Controller do
  import Plug.Conn
  alias Multiplex.{Html, Theater}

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
    with {:ok, major, minor, head, body, status} <-
           Theater.load(module, path_info, token, session, params) do
      conn
      |> put_resp_header("content-type", "text/html")
      |> send_resp(:ok, wrap(head, body, major, minor, status))
    else
      {:error, :unauthorized} -> page_error(conn, module, :unauthorized)
      {:error, :not_found} -> page_error(conn, module, :not_found)
      {:error, reason} -> page_error(conn, module, :bad_request, inspect(reason))
      _ -> page_error(conn, module, :internal_server_error)
    end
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
    with {:ok, version} <- get_dom_version(conn),
         {:ok, major, minor, data, status} <-
           Theater.poll(module, path_info, token, session, version) do
      conn
      |> put_resp_header("x-dom-version", "#{major}.#{minor}")
      |> put_resp_header("x-theater-status", to_string(status))
      |> put_resp_header("content-type", "text/html")
      |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
    else
      {:error, :unauthorized} -> flash_error(conn, module, :unauthorized)
      {:error, :conflict} -> flash_error(conn, module, :conflict)
      {:error, :request_timeout} -> flash_error(conn, module, :request_timeout)
      {:error, :not_found} -> flash_error(conn, module, :not_found)
      {:error, reason} -> flash_error(conn, module, :bad_request, inspect(reason))
      _ -> flash_error(conn, module, :internal_server_error)
    end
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
    with {:ok, body, conn} <- read_body(conn),
         attrs <- get_upload_attrs(conn),
         :ok <- Theater.upload(module, path_info, token, session, body, attrs) do
      send_resp(conn, :no_content, "")
    else
      {:error, :unauthorized} -> flash_error(conn, module, :unauthorized)
      {:error, :conflict} -> flash_error(conn, module, :conflict)
      {:error, :request_timeout} -> flash_error(conn, module, :request_timeout)
      {:error, :not_found} -> flash_error(conn, module, :not_found)
      {:error, reason} -> flash_error(conn, module, :bad_request, inspect(reason))
      _ -> flash_error(conn, module, :internal_server_error)
    end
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
    with :ok <- Theater.post(module, path_info, token, session, params) do
      send_resp(conn, :no_content, "")
    else
      {:error, :unauthorized} -> flash_error(conn, module, :unauthorized)
      {:error, :conflict} -> flash_error(conn, module, :conflict)
      {:error, :request_timeout} -> flash_error(conn, module, :request_timeout)
      {:error, :not_found} -> flash_error(conn, module, :not_found)
      {:error, reason} -> flash_error(conn, module, :bad_request, inspect(reason))
      _ -> flash_error(conn, module, :internal_server_error)
    end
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
      {:ok, {major, minor}}
    else
      _ -> {:error, "missing DOM version"}
    end
  end

  defp page_error(conn, module, status, message \\ "") do
    if function_exported?(module, :page_error, 3) do
      conn
      |> put_status(status)
      |> module.page_error(status, message)
    else
      send_resp(conn, status, message)
    end
  end

  defp flash_error(conn, module, status, message \\ "") do
    if function_exported?(module, :flash_error, 3) do
      conn
      |> put_status(status)
      |> module.flash_error(status, message)
    else
      send_resp(conn, status, message)
    end
  end

  defp wrap(head, body, major, minor, status) do
    Html.export(
      {:html,
       [
         head: [head, theater_metas(major, minor, status)],
         body: body
       ], lang: "en"}
    )
  end

  defp theater_metas(major, minor, status) do
    [
      {:meta, nil, name: "x-dom-version", content: "#{major}.#{minor}"},
      {:meta, nil, name: "x-theater-status", content: to_string(status)}
    ]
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
end
