defmodule LokiLoggerModern do
  @moduledoc false
  # Implements the :logger handler callbacks. `@behaviour :logger_handler` is not declared
  # because that behaviour module only exists on OTP 27+.

  @internal_metadata_keys [:pid, :gl, :domain, :crash_reason, :ancestors, :callers]

  def adding_handler(handler_config) do
    {:ok, put_formatter(handler_config)}
  end

  def removing_handler(_handler_config) do
    :ok
  end

  # :logger replaces the whole `config` map on update, so merge it with the previous one
  # to keep options (e.g. `format`) that weren't part of the update.
  def changing_config(:update, %{config: old_config}, %{config: new_config} = new_handler_config) do
    config = old_config |> Map.delete(:formatter) |> Map.merge(new_config)
    {:ok, put_formatter(%{new_handler_config | config: config})}
  end

  def changing_config(:set, _old_handler_config, new_handler_config) do
    {:ok, put_formatter(new_handler_config)}
  end

  # Skip the library's own diagnostics (see LokiLoggerModern.Exporter) to avoid a feedback
  # loop, e.g. push failures being queued for another push while Loki is unreachable.
  # Elixir's Logger prefixes the domain with :elixir.
  def log(%{meta: %{domain: [:elixir, :loki_logger_modern | _]}}, _handler_config) do
    :ok
  end

  def log(%{meta: meta} = log_event, %{config: %{formatter: formatter} = config}) do
    case line_for(log_event, formatter) do
      {:ok, line} ->
        ts_nanos = meta.time * 1_000

        case ask_line_hook(config, log_event, line) do
          :send -> LokiLoggerModern.Buffer.add({ts_nanos, line})
          :skip -> :ok
        end

      # Losing one line is better than losing the handler
      :error ->
        :ok
    end
  end

  # An event that cannot be formatted gets a stand-in line, made by the same formatter, so it
  # keeps the configured format.
  defp line_for(log_event, formatter) do
    with :error <- format_line(log_event, formatter) do
      stand_in = {:string, "FORMAT ERROR: " <> inspect(log_event.msg)}
      format_line(%{log_event | msg: stand_in}, formatter)
    end
  end

  # :logger detaches a handler that crashes, so no fault in formatting may escape.
  defp format_line(%{meta: meta} = log_event, formatter) do
    event_to_format =
      case formatter.metadata do
        :all -> %{log_event | meta: Map.drop(meta, @internal_metadata_keys)}
        _keys -> log_event
      end

    # Formatted chardata can hold characters above 255 or bytes that are not UTF-8
    line =
      event_to_format
      |> Logger.Formatter.format(formatter)
      |> Logger.Formatter.prune()
      |> IO.chardata_to_string()

    {:ok, line}
  catch
    _kind, _reason -> :error
  end

  # Only an explicit :skip holds a line back: a faulty hook must neither lose logs nor crash
  # `log/2`, as :logger detaches a handler that crashes.
  defp ask_line_hook(%{line_hook: {module, function, extra_args}}, log_event, line) do
    case apply(module, function, [log_event, line | extra_args]) do
      :skip -> :skip
      _other -> :send
    end
  catch
    _kind, _reason -> :send
  end

  defp ask_line_hook(_config, _log_event, _line), do: :send

  defp build_formatter(format, metadata) do
    # Colors default to IO.ANSI.enabled?(), which is true when running in a terminal;
    # escape codes don't belong in lines stored in Loki.
    {Logger.Formatter, formatter_config} =
      Logger.Formatter.new(format: format, metadata: metadata, colors: [enabled: false])

    formatter_config
  end

  defp put_formatter(%{config: config} = handler_config) do
    format = Map.get(config, :format, "$time $metadata[$level] $message\n")
    metadata = Map.get(config, :metadata, :all)

    %{handler_config | config: Map.put(config, :formatter, build_formatter(format, metadata))}
  end
end
