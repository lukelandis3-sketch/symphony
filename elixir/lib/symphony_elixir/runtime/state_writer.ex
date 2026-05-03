defmodule SymphonyElixir.Runtime.StateWriter do
  @moduledoc """
  Writes the Node completion-controller runtime-state file from runtime-authored state.

  This is intentionally small and file-based so the existing Node controller can
  consume the same schema whether state came from the runtime or the legacy
  polling writer.
  """

  @schema_version 1
  @known_phases ~w(implementing validating handoff_required pr_ready blocked budget_held waiting unknown)

  @spec write_from_presenter_payload(map(), keyword()) :: :ok | {:error, term()}
  def write_from_presenter_payload(payload, opts \\ []) when is_map(payload) do
    output = Keyword.get(opts, :output) || System.get_env("SYMPHONY_RUNTIME_STATE_FILE")

    if is_nil(output) or output == "" do
      :ok
    else
      now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

      state = %{
        schema_version: @schema_version,
        generated_at: Map.get(payload, :generated_at) || Map.get(payload, "generated_at") || now,
        transition_at: now,
        ticket_store: "linear",
        runtime_api: %{
          request_status: "ok",
          url: "",
          status_code: 200
        },
        runs:
          payload
          |> Map.get(:running, Map.get(payload, "running", []))
          |> Enum.map(&run_payload/1)
      }

      write_atomic(output, state)
    end
  end

  defp run_payload(entry) when is_map(entry) do
    event = value(entry, :last_event)
    status = value(entry, :status) || value(entry, :state)

    %{
      ticket: safe_identifier(value(entry, :issue_identifier)),
      run_id: safe_identifier(value(entry, :session_id)),
      branch: "",
      pr_url: "",
      last_heartbeat_at: value(entry, :last_event_at),
      owner_status: safe_identifier(status),
      last_handoff_event: safe_identifier(event),
      phase: phase_for(entry),
      exit_at: ""
    }
  end

  defp value(entry, key) do
    Map.get(entry, key) || Map.get(entry, Atom.to_string(key)) || ""
  end

  defp phase_for(entry) do
    explicit = value(entry, :phase)

    cond do
      explicit in @known_phases ->
        explicit

      true ->
        text =
          [value(entry, :last_event), value(entry, :status), value(entry, :state), value(entry, :last_message)]
          |> Enum.join(" ")
          |> String.downcase()

        cond do
          Regex.match?(~r/(blocked|blocker|failed|failure|error|recovery|needs[_ -]?recovery)/, text) -> "blocked"
          Regex.match?(~r/(handoff|finalizer|review[_ -]?packet|pull request|pr[_ -]?ready|open[_ -]?pr|push)/, text) -> "handoff_required"
          Regex.match?(~r/(validate|validating|validation|test|testing|preflight|typecheck|build)/, text) -> "validating"
          Regex.match?(~r/(waiting|queued|idle|paused|rate[_ -]?limit|sleep)/, text) -> "waiting"
          Regex.match?(~r/(implement|implementing|coding|working|running|started|spawned|reasoning|in[_ -]?progress)/, text) -> "implementing"
          true -> "unknown"
        end
    end
  end

  defp write_atomic(output, state) do
    dir = Path.dirname(output)
    File.mkdir_p!(dir)
    tmp = "#{output}.#{System.unique_integer([:positive])}.tmp"

    case Jason.encode(state, pretty: true) do
      {:ok, json} ->
        write_file_0600(tmp, output, json <> "\n")

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp write_file_0600(tmp, output, contents) do
    with {:ok, file} <- File.open(tmp, [:write, :exclusive]),
         :ok <- File.chmod(tmp, 0o600),
         :ok <- IO.write(file, contents),
         :ok <- File.close(file),
         :ok <- File.rename(tmp, output),
         :ok <- File.chmod(output, 0o600) do
      :ok
    else
      {:error, _reason} = error ->
        File.rm(tmp)
        error

      other ->
        File.rm(tmp)
        {:error, other}
    end
  end

  defp safe_identifier(value) do
    raw = to_string(value || "")

    cond do
      raw == "" -> ""
      secret_like?(raw) -> "redacted"
      String.match?(raw, ~r/^[A-Za-z0-9_.:-]{1,120}$/) -> raw
      true -> "redacted"
    end
  end

  defp secret_like?(value) do
    Enum.any?(
      [
        ~r/lin_api_[A-Za-z0-9]+/,
        ~r/gh[pousr]_[A-Za-z0-9_]+/,
        ~r/sk-[A-Za-z0-9_-]{20,}/,
        ~r/postgres(?:ql)?:\/\/[^\s'")]+/i
      ],
      &Regex.match?(&1, value)
    )
  end
end
