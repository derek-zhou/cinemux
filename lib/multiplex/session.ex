defmodule Multiplex.Session do
  @moduledoc """
  behaviour module for session managements
  """

  @doc """
  see if the session associated with the token is worthy to set as a cookie
  """
  @callback is_worthy?(token :: binary) :: boolean

  @doc ~S"""
  for each of the {key, value} pair in the keyword list, update the session.
  If the value is nil, delete the key. If the key is :user, also update the db
  """
  @callback update(token :: binary, keywords :: Keyword.t()) :: :ok

  @doc ~S"""
  fetch all the key/value pair associated with the token, return a keyword list of {key, value}
  """
  @callback fetch(token :: binary) :: Keyword.t()

  @doc ~S"""
  generate a brand new token
  """
  @callback new_token() :: binary
end
