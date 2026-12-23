defmodule Uitstalling.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        UitstallingWeb.Telemetry,
        repo_child(),
        {DNSCluster, query: Application.get_env(:uitstalling, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Uitstalling.PubSub},
        # Per-deck request workers, started on demand via DeckWorker.kick/1
        {Registry, keys: :unique, name: Uitstalling.Decks.Registry},
        {DynamicSupervisor, name: Uitstalling.Decks.WorkerSupervisor, strategy: :one_for_one},
        # Per-writing-project cache/serializer, started on demand
        # (Writing.ProjectServer.ensure/1)
        {Registry, keys: :unique, name: Uitstalling.Writing.Registry},
        {DynamicSupervisor, name: Uitstalling.Writing.ServerSupervisor, strategy: :one_for_one},
        # Token → generated-PDF handoff between LiveView and the download route
        Uitstalling.Decks.PdfStore
      ] ++
        chromic_child() ++
        [
          # Start to serve requests, typically the last entry
          UitstallingWeb.Endpoint
        ]

    # Ready-asset lookups, cached so serving an image needs no database
    # (Uitstalling.Assets.get/1).
    :ets.new(Uitstalling.Assets, [:named_table, :public, read_concurrency: true])

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Uitstalling.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Prod runs the Repo on demand (Repo.Gate) so an idle app holds no database
  # connections and the database can suspend. Nothing in this tree may query
  # at boot or on a timer — that would wake it with nobody there.
  defp repo_child do
    if Application.get_env(:uitstalling, :repo_on_demand, false),
      do: Uitstalling.Repo.Gate,
      else: Uitstalling.Repo
  end

  # Headless Chrome for PDF export. Configured in runtime.exs for dev/prod;
  # absent in test, where Decks.Pdf is stubbed by a fake.
  defp chromic_child do
    case Application.get_env(:uitstalling, :chromic_pdf) do
      nil -> []
      opts -> [{ChromicPDF, opts}]
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    UitstallingWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
