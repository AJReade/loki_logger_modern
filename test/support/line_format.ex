defmodule LokiLoggerModern.LineFormat do
  @moduledoc false
  # A `format` function for the tests: it raises for every `:error` event.

  def fail_on_errors(:error, _message, _timestamp, _metadata), do: raise("format failure")
  def fail_on_errors(_level, message, _timestamp, _metadata), do: message
end
