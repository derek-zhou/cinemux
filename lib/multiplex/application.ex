defmodule Multiplex.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  def start(_type, _args) do
    children = [
      Multiplex.Session,
      # start the registry for theaters
      {Registry, keys: :unique, name: Multiplex.Theaters},
      # start the supervisor for theaters
      {DynamicSupervisor, strategy: :one_for_one, name: Multiplex.TheaterSupervisor}
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Multiplex.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
