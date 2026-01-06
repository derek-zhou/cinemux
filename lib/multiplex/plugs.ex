defmodule Multiplex.Plugs do
  @moduledoc """
  collections of plugs to be used in router and elsewhere
  """
  import Plug.Conn
  alias Multiplex.{Controller, Session}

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
  def make_session(conn, _opts) do
    case get_token(conn) do
      nil ->
        conn
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, %{})

      token ->
        session =
          token
          |> Session.get_or_load()
          |> Enum.map(fn {_token, key, value} -> {key, value} end)

        # flashs are used once
        Session.remove(token, [:flash_info, :flash_error])

        # unlike in regular plug, we put all session into assigns directly
        session
        |> Enum.reduce(conn, fn {key, value}, conn -> assign(conn, key, value) end)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, Map.new(session))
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

  defp origin_allowed?(conn, uri) do
    uri.host == conn.host and
      uri.scheme == Atom.to_string(conn.scheme) and
      uri.port == conn.port
  end

  @doc """
  set cors header
  """
  def permit_cors(conn, _opts), do: put_resp_header(conn, "access-control-allow-origin", "*")

  @doc """
  make sure there is a token and fetch the session
  """
  def enforce_token_session(conn, _opts) do
    case get_token(conn) do
      nil ->
        token = new_token()

        conn
        |> put_resp_cookie(@session_key, token, max_age: @max_age)
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, %{})

      token ->
        session =
          token
          |> Session.get_or_load()
          |> Enum.map(fn {_token, key, value} -> {key, value} end)
          |> Map.new()

        conn
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, session)
    end
  end

  defp get_token(conn) do
    case Map.fetch(conn.cookies, @session_key) do
      :error -> nil
      {:ok, token} -> token
    end
  end

  defp new_token(), do: Base.encode64(:crypto.strong_rand_bytes(96))

  defp get_or_make_token(conn) do
    case get_token(conn) do
      nil ->
        token = new_token()
        {put_resp_cookie(conn, @session_key, token, max_age: @max_age), token}

      token ->
        {conn, token}
    end
  end

  @doc """
  stash a value in both assign and session
  """
  def stash(conn, keywords) do
    {conn, token} = get_or_make_token(conn)
    Session.add(token, keywords)
    Enum.reduce(keywords, conn, fn {key, value}, conn -> assign(conn, key, value) end)
  end

  def stash(conn, key, value) do
    {conn, token} = get_or_make_token(conn)
    Session.add(token, [{key, value}])
    assign(conn, key, value)
  end

  @doc """
  delete keys from session
  """
  def unstash(conn, keys) do
    case get_token(conn) do
      nil -> :ok
      token -> Session.remove(token, keys)
    end

    conn
  end

  @doc """
  login a user
  """
  def login(conn, user) do
    {conn, token} = get_or_make_token(conn)
    Session.login(token, user)
    assign(conn, :user, user)
  end

  @doc """
  logout a user
  """
  def logout(conn) do
    case get_token(conn) do
      nil -> :ok
      token -> Session.logout(token)
    end

    unassign(conn, :user)
  end

  def unassign(conn, key), do: %{conn | assigns: Map.delete(conn.assigns, key)}

  def merge_assign(conn, map), do: %{conn | assigns: Map.merge(conn.assigns, map)}

  defmacro attend(path, plug) do
    import Phoenix.Router, only: [get: 4, post: 4]

    path = path <> "/:name"

    quote do
      get(unquote(path), Controller, unquote(plug), alias: false)
      post(unquote(path), Controller, unquote(plug), alias: false)
    end
  end
end
