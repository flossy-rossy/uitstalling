defmodule Uitstalling.Repo do
  use Ecto.Repo,
    otp_app: :uitstalling,
    adapter: Ecto.Adapters.Postgres

  # Ecto resolves these options before it looks the running Repo up, for
  # every operation — the one hook where the gate can start the Repo on
  # demand (or refuse). Repo.query/checkout bypass it; nothing uses them.
  @impl true
  def default_options(_operation) do
    Uitstalling.Repo.Gate.checkin()
    []
  end
end
