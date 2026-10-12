defmodule Multiplex.Plugs do
  @moduledoc """
  collections of plugs to be used in router and elsewhere
  """
  import Plug.Conn
  alias Multiplex.{Theater, Controller}

  @unprotected ~w(HEAD GET OPTIONS)
  # current chrome/firefox upper limit
  @max_age 400 * 24 * 3600

  defp forbidden(conn) do
    conn
    |> send_resp(:forbidden, "Forbidden")
    |> halt()
  end

  @doc """
  dispatch to the theater if there is one
  """
  def theater_dispatch(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :load,
            plug_session: session
          },
          params: params,
          path_info: path_info
        } = conn,
        opts
      ) do
    registry = Keyword.get(opts, :registry)
    path = path_info |> Enum.map(&["/", &1]) |> Enum.join()
    params = add_referer(conn, params)

    # load is defered to later stage of the plug pipeline
    case Registry.lookup(registry, path) do
      [{pid, module}] ->
        pid
        |> Theater.perform_load(module, token, session, params)
        |> Controller.handle_load(conn)
        |> halt()

      _ ->
        %{conn | params: params}
    end
  end

  def theater_dispatch(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :updating
          },
          path_info: path_info
        } = conn,
        opts
      ) do
    registry = Keyword.get(opts, :registry)
    path = path_info |> Enum.map(&["/", &1]) |> Enum.join()

    case Registry.lookup(registry, path) do
      [{pid, _}] ->
        pid
        |> Theater.perform_update(token, get_theater_version(conn))
        |> Controller.handle_update(conn)
        |> halt()

      _ ->
        conn
    end
  end

  def theater_dispatch(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :action
          },
          body_params: %Plug.Conn.Unfetched{},
          path_info: path_info
        } = conn,
        opts
      ) do
    registry = Keyword.get(opts, :registry)
    path = path_info |> Enum.map(&["/", &1]) |> Enum.join()

    case Registry.lookup(registry, path) do
      [{pid, _}] ->
        {:ok, body, conn} = read_body(conn)
        attrs = get_upload_attrs(conn)

        pid
        |> Theater.perform_upload(token, body, attrs)
        |> Controller.handle_update(conn)
        |> halt()

      _ ->
        conn
    end
  end

  def theater_dispatch(
        %Plug.Conn{
          private: %{
            theater_session_token: token,
            theater_access_type: :action
          },
          params: params,
          path_info: path_info
        } = conn,
        opts
      ) do
    registry = Keyword.get(opts, :registry)
    path = path_info |> Enum.map(&["/", &1]) |> Enum.join()

    case Registry.lookup(registry, path) do
      [{pid, _}] ->
        pid
        |> Theater.perform_post(token, params)
        |> Controller.handle_update(conn)
        |> halt()

      _ ->
        conn
    end
  end

  @doc """
  fetch session and put them into assigns
  """
  def make_session(conn, opts) do
    storage_module = Keyword.get(opts, :session_storage)
    session_cookie_key = storage_module.session_cookie_key()

    conn =
      conn
      |> put_private(:plug_session_fetch, :done)
      |> put_private(:plug_session_storage, storage_module)

    case Map.fetch(conn.cookies, session_cookie_key) do
      {:ok, session_key} ->
        case Base.decode64(session_key) do
          {:ok, token} ->
            case storage_module.fetch(token) do
              {new_token, session} ->
                conn
                |> put_private(:theater_session_token, new_token)
                |> put_private(:plug_session, Map.new(session))
                |> register_before_send(&set_session_cookie/1)

              session ->
                conn
                |> put_private(:theater_session_token, token)
                |> put_private(:plug_session, Map.new(session))
            end

          _ ->
            conn
            |> put_private(:theater_session_token, storage_module.new_token())
            |> put_private(:plug_session, %{})
            |> register_before_send(&set_session_cookie/1)
        end

      _ ->
        conn
        |> put_private(:theater_session_token, storage_module.new_token())
        |> put_private(:plug_session, %{})
        |> register_before_send(&set_session_cookie/1)
    end
  end

  @doc """
  Validate that the required headers are there. A theater load could be:
  * initial load, GET from browser
  * subsequent updating, GET from XHR with a version in the header
  * client action, POST from XHR
  """
  def validate_theater(conn, _opts) do
    origin = conn |> get_req_header("origin") |> List.first()

    case List.first(get_req_header(conn, "x-requested-with")) do
      "XMLHttpRequest" ->
        cond do
          conn.method in @unprotected -> put_private(conn, :theater_access_type, :updating)
          is_nil(origin) -> forbidden(conn)
          !origin_allowed?(conn, URI.parse(origin)) -> forbidden(conn)
          true -> put_private(conn, :theater_access_type, :action)
        end

      _ ->
        put_private(conn, :theater_access_type, :load)
    end
  end

  defp set_session_cookie(
         %Plug.Conn{
           private: %{
             theater_session_token: token,
             plug_session_storage: storage_module
           }
         } = conn
       ) do
    session_cookie_key = storage_module.session_cookie_key()
    put_resp_cookie(conn, session_cookie_key, Base.encode64(token), max_age: @max_age)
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

  defp add_referer(conn, params) do
    case get_req_header(conn, "referer") do
      [url | _] -> Map.put(params, "_referer", url)
      _ -> params
    end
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
end
