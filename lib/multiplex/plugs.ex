defmodule Multiplex.Plugs do
  @moduledoc """
  collections of plugs to be used in router and elsewhere
  """
  import Plug.Conn

  @unprotected_methods ~w(HEAD GET OPTIONS)
  @session_key "roastidious_client_token"
  # current chrome/firefox upper limit
  @max_age 400 * 24 * 3600
  @token_length 96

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

    with {:ok, session_key} <- Map.fetch(conn.cookies, @session_key),
         {:ok, token} <- Base.decode64(session_key),
         session when session != [] <- storage_module.fetch(token) do
      conn
      |> put_private(:theater_session_token, token)
      |> put_private(:plug_session_fetch, :done)
      |> put_private(:plug_session, Map.new(session))
      |> put_private(:plug_session_storage, storage_module)
    else
      _ ->
        token = :crypto.strong_rand_bytes(@token_length)

        conn
        |> put_private(:theater_session_token, token)
        |> put_private(:plug_session_fetch, :done)
        |> put_private(:plug_session, %{})
        |> put_private(:plug_session_storage, storage_module)
        |> register_before_send(&set_session_cookie/1)
    end
  end

  @doc """
  Validate that the required headers are there. A theater load could be:
  * initial load, GET from browser
  * subsequent polling, GET from XHR with a version in the header
  * subsequent getting, GET from XHR without a version in the header
  * client action, POST from XHR
  """
  def validate_theater(conn, _opts) do
    origin = conn |> get_req_header("origin") |> List.first()

    case List.first(get_req_header(conn, "x-requested-with")) do
      "XMLHttpRequest" ->
        cond do
          conn.method in @unprotected_methods ->
            case get_theater_version(conn) do
              nil ->
                put_private(conn, :theater_access_type, :getting)

              version ->
                conn
                |> put_private(:theater_access_type, :polling)
                |> put_private(:theater_version, version)
            end

          is_nil(origin) ->
            forbidden(conn)

          !origin_allowed?(conn, URI.parse(origin)) ->
            forbidden(conn)

          true ->
            put_private(conn, :theater_access_type, :action)
        end

      _ ->
        cond do
          conn.method in @unprotected_methods -> put_private(conn, :theater_access_type, :load)
          true -> forbidden(conn)
        end
    end
  end

  defp set_session_cookie(
         %Plug.Conn{
           private: %{
             plug_session_storage: storage_module,
             theater_session_token: token
           }
         } = conn
       ) do
    if storage_module.is_worthy?(token) do
      put_resp_cookie(conn, @session_key, Base.encode64(token), max_age: @max_age)
    else
      conn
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
    storage_module.update(token, session_diff)
    conn
  end

  @doc """
  set locale based on params and accept language
  """
  def set_locale(conn, opts) do
    supported = Keyword.get(opts, :supported_locales)

    case conn.params["locale"] do
      nil ->
        conn
        |> locales_from_accept_language()
        |> Enum.find_value(&validate_locale(&1, supported))
        |> case do
          nil -> :ok
          locale -> Gettext.put_locale(locale)
        end

      locale ->
        case validate_locale(locale, supported) do
          nil -> :ok
          locale -> Gettext.put_locale(locale)
        end
    end

    conn
  end

  # Accept-Language: en-US,en;q=0.9,zh-CN;q=0.8,zh;q=0.7
  defp locales_from_accept_language(conn) do
    case get_req_header(conn, "accept-language") do
      [value | _] ->
        values = String.split(value, ",")
        Enum.map(values, &resolve_locale_from_accept_language/1)

      _ ->
        []
    end
  end

  defp resolve_locale_from_accept_language(language) do
    language
    |> String.split(";")
    |> List.first()
    |> language_to_locale()
  end

  defp language_to_locale(language) do
    String.replace(language, "-", "_", global: false)
  end

  defp validate_locale(locale, supported) do
    if Enum.member?(supported, locale) do
      locale
    else
      case String.split(locale, "_") do
        [lang | _tail] -> if Enum.member?(supported, lang), do: lang
        _ -> nil
      end
    end
  end

  defp get_theater_version(conn) do
    with [str | _] <- get_req_header(conn, "x-theater-version"),
         [major, minor] <- String.split(str, "."),
         {major, ""} <- Integer.parse(major),
         {minor, ""} <- Integer.parse(minor) do
      {major, minor}
    else
      _ -> nil
    end
  end
end
