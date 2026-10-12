defmodule Multiplex.Session do
  @moduledoc """
  behaviour module for session managements
  """

  @doc """
  the cookie key for session token
  """
  @callback session_cookie_key() :: binary

  @doc """
  create a new token
  """
  @callback new_token() :: binary

  @doc ~S"""
  for each of the {key, value} pair in the keyword list, update the session.
  If the value is nil, delete the key. If the key is :user, also update the db
  """
  @callback update(token :: binary, keywords :: Keyword.t()) :: :ok

  @doc ~S"""
  fetch all the key/value pair associated with the token,
  return a keyword list of {key, value}, or {new_token, keyword} where new token should replace
  the passed in token
  """
  @callback fetch(token :: binary) :: Keyword.t() | {new_token :: binary, Keyword.t()}
end
