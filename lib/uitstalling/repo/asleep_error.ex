defmodule Uitstalling.Repo.AsleepError do
  @moduledoc """
  A process that may not wake the database (`Uitstalling.Repo.Gate`) needed
  it while it was asleep. Rendered as a 503.
  """

  defexception message: "the database is asleep and this request may not wake it",
               plug_status: 503
end
