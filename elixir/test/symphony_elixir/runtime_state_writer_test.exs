defmodule SymphonyElixir.Runtime.StateWriterTest do
  use ExUnit.Case, async: true

  alias SymphonyElixir.Runtime.StateWriter

  test "writes completion-controller runtime-state with authored phase" do
    output =
      Path.join(
        System.tmp_dir!(),
        "symphony-runtime-state-#{System.unique_integer([:positive])}.json"
      )

    on_exit(fn -> File.rm(output) end)

    assert :ok =
             StateWriter.write_from_presenter_payload(
               %{
                 generated_at: "2026-05-03T12:00:00Z",
                 running: [
                   %{
                     issue_identifier: "LIE-121",
                     session_id: "thread-1",
                     last_event: "validation_started",
                     last_event_at: "2026-05-03T12:00:01Z"
                   }
                 ]
               },
               output: output
             )

    payload = output |> File.read!() |> Jason.decode!()

    assert payload["schema_version"] == 1
    assert payload["generated_at"] == "2026-05-03T12:00:00Z"
    assert payload["transition_at"]
    assert payload["ticket_store"] == "linear"
    assert [%{"ticket" => "LIE-121", "phase" => "validating"}] = payload["runs"]
  end

  test "redacts unsafe runtime identifiers before writing state" do
    output =
      Path.join(
        System.tmp_dir!(),
        "symphony-runtime-state-#{System.unique_integer([:positive])}.json"
      )

    on_exit(fn -> File.rm(output) end)

    assert :ok =
             StateWriter.write_from_presenter_payload(
               %{
                 running: [
                   %{
                     issue_identifier: "LIE-122",
                     session_id: "/Users/luke/secret/session",
                     last_event: "lin_api_abcdefghijklmnopqrstuvwxyz"
                   }
                 ]
               },
               output: output
             )

    payload = output |> File.read!() |> Jason.decode!()

    assert [%{"run_id" => "redacted", "last_handoff_event" => "redacted"}] = payload["runs"]
  end
end
