defmodule Multiplex.Controller do
  @moduledoc """
  I provide utility functions for plug adapter for both Scene and Theater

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

  @doc """
  make proper AJAX reply to conn
  """
  def handle_update(:ok, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:no_content, "")
  end

  def handle_update({:ok, data}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
  end

  def handle_update({:ok, data, major, minor}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> put_resp_header("x-theater-version", "#{major}.#{minor}")
    |> send_resp(:ok, Html.export(Html.patch_to_templates(data)))
  end

  def handle_update({:redirect, url}, conn) do
    conn
    |> put_resp_header("x-redirect-location", url)
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:no_content, "")
  end

  def handle_update({:error, reason}, conn) when is_atom(reason) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(reason, to_string(reason))
  end

  def handle_update({:error, reason}, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:bad_request, inspect(reason))
  end

  def handle_update(arg, conn) do
    Logger.error("received unrecognized update: #{inspect(arg)}")

    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:internal_server_error, "")
  end

  @doc """
  make proper browser reply to conn
  """
  def handle_load({:ok, ast}, conn) do
    conn
    |> put_resp_header("content-type", "text/html")
    |> send_resp(:ok, Html.export(ast))
  end

  def handle_load({:redirect, url}, conn) do
    conn
    |> Plugs.update_session(referer: current_path(conn))
    |> put_resp_header("location", url)
    |> send_resp(:found, "")
  end

  def handle_load({:error, reason}, conn) when is_atom(reason) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(reason, to_string(reason))
  end

  def handle_load({:error, reason}, conn) do
    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:bad_request, inspect(reason))
  end

  def handle_load(arg, conn) do
    Logger.error("received unrecognized load: #{inspect(arg)}")

    conn
    |> put_resp_header("content-type", "text/plain")
    |> send_resp(:internal_server_error, "")
  end

  defp current_path(%Plug.Conn{request_path: path, query_string: nil}), do: path
  defp current_path(%Plug.Conn{request_path: path, query_string: ""}), do: path
  defp current_path(%Plug.Conn{request_path: path, query_string: query}), do: "#{path}?#{query}"
end
