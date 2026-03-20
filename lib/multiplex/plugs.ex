defmodule Multiplex.Plugs do
  @moduledoc """
  collections of plugs to be used in router and elsewhere
  """
  import Plug.Conn
  alias Multiplex.Session

  @unprotected_methods ~w(HEAD GET OPTIONS)
  @session_key "roastidious_client_token"
  @max_age 30 * 24 * 3600

  defp forbidden(conn) do
    conn
    |> send_resp(:forbidden, "Forbidden")
    |> halt()
  end

  @doc """
  fetch session and put them into assigns
  """
  def make_session(conn, opts) do
    storage_module = Keyword.get(opts, :session_storage)

    case Map.fetch(conn.cookies, @session_key) do
      :error ->
        token = new_token()

        conn
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, %{})
        |> put_private(:plug_session_storage, storage_module)
        |> register_before_send(&set_session_cookie/1)

      {:ok, token} ->
        session = token |> Session.get_or_load(storage_module) |> Map.new()

        # unlike in regular plug, we put all session into assigns directly
        conn
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, session)
        |> put_private(:plug_session_storage, storage_module)
    end
  end

  @doc """
  Validate that the required headers are there. A theater load could be:
  * initial load, GET from browser
  * subsequent polling, GET from XHR
  * client action, POST from XHR
  """
  def validate_theater(conn, _opts) do
    origin = conn |> get_req_header("origin") |> List.first()

    case List.first(get_req_header(conn, "x-requested-with")) do
      "XMLHttpRequest" ->
        cond do
          conn.method in @unprotected_methods -> put_private(conn, :theater_access_type, :polling)
          is_nil(origin) -> forbidden(conn)
          !origin_allowed?(conn, URI.parse(origin)) -> forbidden(conn)
          true -> put_private(conn, :theater_access_type, :action)
        end

      _ ->
        cond do
          conn.method in @unprotected_methods -> put_private(conn, :theater_access_type, :load)
          true -> forbidden(conn)
        end
    end
  end

  defp set_session_cookie(%Plug.Conn{private: %{theater_session_token: token}} = conn) do
    # only set session cookie when there is something in the session
    case Session.get(token) do
      [] ->
        conn

      _ ->
        Session.clean_up(token)
        put_resp_cookie(conn, @session_key, token, max_age: @max_age)
    end
  end

  defp origin_allowed?(conn, uri) do
    uri.host == conn.host and
      uri.scheme == Atom.to_string(conn.scheme) and
      uri.port == conn.port
  end

  @doc """
  set cors header
  """
  def permit_cors(conn, _opts), do: put_resp_header(conn, "access-control-allow-origin", "*")

  defp new_token(), do: Base.encode64(:crypto.strong_rand_bytes(96))

  @doc """
  update session with diff, return conn
  """
  def update_session(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            plug_session_storage: storage_module
          }
        } = conn,
        session_diff
      ) do
    Session.update(token, session_diff, storage_module)
    conn
  end
end
