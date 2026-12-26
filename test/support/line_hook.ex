defmodule LokiLoggerModern.LineHook do
  @moduledoc false
  # `line_hook` functions for the tests. Each tells `test_pid` what it was called with.

  def answer(log_event, line, test_pid, answer) do
    send(test_pid, {:line_hook_called, log_event, line})
    answer
  end

  def skip_containing(log_event, line, test_pid, text) do
    answer(log_event, line, test_pid, if(line =~ text, do: :skip, else: :send))
  end

  def fail(log_event, line, test_pid, kind) do
    send(test_pid, {:line_hook_called, log_event, line})

    case kind do
      :raise -> raise "line hook failure"
      :throw -> throw(:line_hook_failure)
      :exit -> exit(:line_hook_failure)
    end
  end
end
