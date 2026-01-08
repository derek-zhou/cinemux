defmodule Multiplex.Controller do
  import Plug.Conn
  alias Multiplex.{Html, Theater, Theaters}

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :load,
            plug_session: session
          },
          params: %{"name" => name} = params
        } = conn,
        module
      ) do
    locale = Gettext.get_locale()

    try do
      with {:ok, head} <- Theater.preflight(module, params, session),
           {:ok, pid} <- Theater.start(module, name),
           {:ok, major, minor, body, status} <-
             GenServer.call(pid, {:load, token, session, params, locale}) do
        html(conn, wrap(head, body, major, minor, status))
      else
        {:error, :unauthorized} -> page_error(conn, :unauthorized)
        {:error, :not_found} -> page_error(conn, :not_found)
        {:error, reason} -> page_error(conn, :bad_request, inspect(reason))
        _ -> page_error(conn, :internal_server_error)
      end
    catch
      :exit, _ -> page_error(conn, :request_timeout)
    end
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :polling
          },
          params: %{"name" => name}
        } = conn,
        module
      ) do
    try do
      with {:ok, version} <- get_dom_version(conn),
           {:ok, major, minor, data, status} <-
             GenServer.call(
               {:via, Registry, {Theaters, {module, name}}},
               {:poll, token, version},
               :infinity
             ) do
        conn
        |> put_resp_header("x-dom-version", "#{major}.#{minor}")
        |> put_resp_header("x-theater-status", to_string(status))
        |> patch_html(data)
      else
        {:error, :conflict} -> flash_error(conn, :conflict)
        {:error, :request_timeout} -> flash_error(conn, :request_timeout)
        {:error, :not_found} -> flash_error(conn, :not_found)
        {:error, reason} -> flash_error(conn, :bad_request, inspect(reason))
        _ -> flash_error(conn, :internal_server_error)
      end
    catch
      :exit, _ -> flash_error(conn, :request_timeout)
    end
  end

  def call(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :action
          },
          params: %{"name" => name} = params
        } = conn,
        module
      ) do
    GenServer.cast({:via, Registry, {Theaters, {module, name}}}, {:post, token, params})
    send_resp(conn, :no_content, "")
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

  defp page_error(conn, status, message \\ "") do
    case Application.get_env(:multiplex, :page_controller) do
      nil -> send_resp(conn, status, message)
      c -> apply(c[:module], c[:page_error] || :page_error, [conn, status, message])
    end
  end

  defp flash_error(conn, status, message \\ "") do
    case Application.get_env(:multiplex, :action_controller) do
      nil -> send_resp(conn, status, message)
      c -> apply(c[:module], c[:flash_error] || :flash_error, [conn, status, message])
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

  defp patch_html(conn, patch) do
    html(conn, Html.export(Html.patch_to_templates(patch)))
  end

  defp html(conn, data) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, data)
  end
end
