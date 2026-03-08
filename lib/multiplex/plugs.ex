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
    case Map.fetch(conn.cookies, @session_key) do
      :error ->
        token = new_token()

        conn
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, %{})
        |> register_before_send(&set_session_cookie/1)

      {:ok, token} ->
        session = token |> Session.get_or_load(opts) |> Map.new()
        # flashs are used once
        Session.remove(token, [:flash_info, :flash_error])

        # unlike in regular plug, we put all session into assigns directly
        session
        |> Enum.reduce(conn, fn {key, value}, conn -> assign(conn, key, value) end)
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, session)
    end
  end

  @doc """
  Validate that the required headers are there. An action can be GET or POST from XHR
  """
  def validate_action(conn, _opts) do
    origin = conn |> get_req_header("origin") |> List.first()
    xrw = conn |> get_req_header("x-requested-with") |> List.first()

    cond do
      xrw != "XMLHttpRequest" -> forbidden(conn)
      conn.method in @unprotected_methods -> conn
      is_nil(origin) -> forbidden(conn)
      !origin_allowed?(conn, URI.parse(origin)) -> forbidden(conn)
      true -> conn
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
  stash a value in both assign and session
  """
  def stash(%Plug.Conn{private: %{theater_session_token: token}} = conn, keywords) do
    Session.add(token, keywords)
    Enum.reduce(keywords, conn, fn {key, value}, conn -> assign(conn, key, value) end)
  end

  def stash(%Plug.Conn{private: %{theater_session_token: token}} = conn, key, value) do
    Session.add(token, [{key, value}])
    assign(conn, key, value)
  end

  @doc """
  delete keys from session
  """
  def unstash(%Plug.Conn{private: %{theater_session_token: token}} = conn, keys) do
    Session.remove(token, keys)
    conn
  end

  @doc """
  login a user
  """
  def login(
        %Plug.Conn{private: %{theater_session_token: token}} = conn,
        user,
        storage_module \\ nil
      ) do
    Session.login(token, user, storage_module)
    assign(conn, :user, user)
  end

  @doc """
  logout a user
  """
  def logout(
        %Plug.Conn{private: %{theater_session_token: token}} = conn,
        storage_module \\ nil
      ) do
    Session.logout(token, storage_module)
    unassign(conn, :user)
  end

  def unassign(conn, key), do: %{conn | assigns: Map.delete(conn.assigns, key)}

  def merge_assign(conn, map), do: %{conn | assigns: Map.merge(conn.assigns, map)}

  def client_redirect(conn, location) do
    conn
    |> put_resp_header("x-redirect-location", location)
    |> send_resp(:no_content, "")
  end
end
