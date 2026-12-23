defmodule Uitstalling.Repo.Gate do
  @moduledoc """
  Runs `Uitstalling.Repo` on demand so the database can scale to zero.

  A Repo in the supervision tree holds a connection pool for as long as the
  VM lives: every idle connection is pinged once a second, and whenever the
  database suspends, the pool reconnects and wakes it again. On Neon that is
  compute billed around the clock for an app nobody is using.

  So the Repo is NOT a static child where this gate runs (prod). The gate
  starts it on the first query and stops it — closing every connection —
  after `@idle` without one. `Uitstalling.Repo.default_options/1` calls
  `checkin/0` before each operation, so no call site knows about any of this.

  ## Who may wake the database

  Only a process that hasn't been `restrict/0`ed. The endpoint restricts
  every HTTP request; `UitstallingWeb.UserAuth` lifts that for a signed-in
  session and the auth controller for the passkey ceremonies. Everything
  else — an anonymous GET, which is all a crawler or scanner ever sends —
  stays restricted: it may read while the database happens to be awake, but
  it can neither wake it nor keep it awake, and gets a 503
  (`Uitstalling.Repo.AsleepError`) otherwise. LiveView sockets, workers and
  the remote console are separate processes and unrestricted.

  Where the gate isn't running (dev, test) the Repo is an ordinary static
  child and `checkin/0` is a no-op.
  """

  use GenServer

  require Logger

  alias Uitstalling.Repo

  @idle :timer.minutes(2)
  # A suspended Neon compute takes a moment to come back; hold the first
  # query until a connection is really up instead of letting it drop out of
  # the pool queue.
  @wake_deadline :timer.seconds(20)
  @restricted {__MODULE__, :restricted}

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Bar the calling process from waking the database."
  def restrict, do: Process.put(@restricted, true)

  @doc "Lift `restrict/0` for the calling process."
  def unrestrict, do: Process.delete(@restricted)

  @doc "Called before every Repo operation (see `Uitstalling.Repo`)."
  def checkin do
    cond do
      is_nil(Process.whereis(__MODULE__)) -> :ok
      !Process.get(@restricted) -> GenServer.call(__MODULE__, :wake, @wake_deadline + 10_000)
      Process.whereis(Repo) -> :ok
      true -> raise Uitstalling.Repo.AsleepError
    end
  end

  @impl true
  def init(_opts), do: {:ok, %{awake?: false}}

  @impl true
  def handle_call(:wake, _from, %{awake?: true} = state), do: {:reply, :ok, state, @idle}

  def handle_call(:wake, _from, state) do
    Logger.info("database: waking (first query after idle)")
    # Linked: if the Repo supervisor dies this gate restarts with it, asleep.
    {:ok, _pid} = Repo.start_link()
    await_connection(System.monotonic_time(:millisecond) + @wake_deadline)
    {:reply, :ok, %{state | awake?: true}, @idle}
  end

  @impl true
  def handle_info(:timeout, state) do
    Logger.info("database: idle for #{div(@idle, 1000)}s, closing connections")
    Supervisor.stop(Repo)
    {:noreply, %{state | awake?: false}}
  end

  # Straight through the adapter — Repo.query would re-enter checkin/0.
  defp await_connection(deadline) do
    case Ecto.Adapters.SQL.query(Repo, "SELECT 1", [], log: false) do
      {:ok, _result} ->
        :ok

      {:error, reason} ->
        if System.monotonic_time(:millisecond) < deadline do
          Process.sleep(250)
          await_connection(deadline)
        else
          # Let the caller's own query surface the failure.
          Logger.error("database: not reachable after wake: #{Exception.message(reason)}")
        end
    end
  end
end
