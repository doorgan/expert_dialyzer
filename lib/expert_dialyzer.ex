defmodule ExpertDialyzer do
  @moduledoc "Reports Dialyzer warnings after each build."

  alias Dialyxir.FilterMap
  alias Dialyxir.Formatter
  alias Dialyxir.Project
  alias ExpertDialyzer.Analysis

  Module.register_attribute(__MODULE__, :expert_extension, accumulate: true, persist: true)

  @expert_extension {:expert_extension_v1,
                     %{
                       facets: %{
                         did_compile: [%{handler: {__MODULE__, :analyze, 1}, delay: 10_000}]
                       }
                     }}

  @dialyzer_apps [:dialyzer, :compiler, :syntax_tools]

  def analyze(request) do
    build = make_ref()
    Application.put_env(:expert_dialyzer, :latest_build, build)

    # Runs write to the same PLT, so they take turns, and only the latest build matters.
    :global.trans({__MODULE__, self()}, fn ->
      if Application.get_env(:expert_dialyzer, :latest_build) == build, do: run(request)
    end)
  end

  defp run(request) do
    config = Keyword.get(request.config, :dialyzer, [])
    project_apps = Enum.map(request.apps, &String.to_atom(&1.app))
    plt_apps = plt_apps(config, project_apps)

    analysis = %{
      storage_path: request.storage_path,
      plt_apps: plt_apps,
      plt_ebins: Enum.flat_map(plt_apps, &ebin/1),
      project_ebins: Enum.map(request.apps, & &1.ebin),
      flags: Keyword.get(config, :flags, [])
    }

    ignore_file = Keyword.get(config, :ignore_warnings, ".dialyzer_ignore.exs")
    ensure_dialyzer()

    diagnostics =
      analysis
      |> Analysis.run()
      |> filter(Path.expand(ignore_file, request.root_path))
      |> diagnostics(request)

    %{diagnostics: diagnostics}
  end

  # Follows Dialyxir's `plt_apps`, `plt_add_apps`, `plt_add_deps`, and
  # `plt_ignore_apps`, reading the dependencies of each application from its
  # `.app` file instead of from Mix.
  defp plt_apps(config, project_apps) do
    apps =
      case Keyword.fetch(config, :plt_apps) do
        {:ok, apps} ->
          apps

        :error ->
          depth = if config[:plt_add_deps] in [true, :project, :apps_direct], do: 2, else: 100

          dependencies =
            if config[:plt_add_deps] == false, do: [], else: tree(project_apps, depth)

          Keyword.get(config, :plt_add_apps, []) ++ dependencies
      end

    Enum.uniq(apps) -- (project_apps ++ Keyword.get(config, :plt_ignore_apps, []))
  end

  defp tree(apps, depth, seen \\ MapSet.new())
  defp tree(_apps, 0, seen), do: MapSet.to_list(seen)
  defp tree([], _depth, seen), do: MapSet.to_list(seen)

  defp tree(apps, depth, seen) do
    loaded = Enum.filter(apps, &(not MapSet.member?(seen, &1) and load(&1)))
    next = Enum.flat_map(loaded, &(Application.spec(&1, :applications) || []))
    tree(next, depth - 1, Enum.into(loaded, seen))
  end

  defp load(app) do
    case Application.load(app) do
      :ok -> true
      {:error, {:already_loaded, ^app}} -> true
      {:error, _reason} -> false
    end
  end

  # Mix removes the OTP applications that the project doesn't use from the code path,
  # so they are looked up in the Erlang installation.
  defp ebin(app) do
    case :code.lib_dir(app) do
      {:error, :bad_name} ->
        :code.root_dir()
        |> to_string()
        |> Path.join("lib/#{app}-*/ebin")
        |> Path.wildcard()
        |> Enum.take(-1)

      dir ->
        [Path.join(to_string(dir), "ebin")]
    end
  end

  defp ensure_dialyzer do
    for app <- @dialyzer_apps, :code.lib_dir(app) == {:error, :bad_name}, path <- ebin(app) do
      Code.append_path(path)
    end
  end

  defp filter(warnings, ignore_file) do
    if String.ends_with?(ignore_file, ".exs") do
      filter_map = FilterMap.from_file(ignore_file, false, false)
      Enum.reject(warnings, &(&1 |> Project.filter_warning?(filter_map) |> elem(0)))
    else
      patterns =
        if File.exists?(ignore_file),
          do: ignore_file |> File.read!() |> String.split("\n", trim: true),
          else: []

      Enum.reject(warnings, fn warning ->
        formatted = Dialyxir.Formatter.Dialyxir.format(warning)
        Enum.any?(patterns, &String.contains?(formatted, &1))
      end)
    end
  end

  defp diagnostics(warnings, request) do
    warnings
    |> Enum.group_by(&path(&1, request))
    |> Enum.flat_map(fn {path, warnings} ->
      # Incremental mode keeps the warnings of unchanged modules, which can name a
      # file that was moved or deleted since.
      case File.read(path) do
        {:ok, text} ->
          lines = String.split(text, ["\r\n", "\n"])
          Enum.map(warnings, &diagnostic(&1, path, lines))

        {:error, _reason} ->
          []
      end
    end)
  end

  # Elixir records source files relative to the directory they were compiled in,
  # which is the child's directory in an umbrella.
  defp path({_tag, {file, _location}, _message}, request) do
    file = to_string(file)

    if Path.type(file) == :absolute do
      file
    else
      Enum.find_value(request.apps, Path.expand(file, request.root_path), fn app ->
        candidate = Path.expand(file, app.path)
        if File.exists?(candidate), do: candidate
      end)
    end
  end

  defp diagnostic({_tag, {_file, location}, _message} = warning, path, lines) do
    {line, column} =
      case location do
        {line, column} -> {line, column}
        line -> {line, 1}
      end

    line = line |> max(1) |> min(length(lines))
    width = lines |> Enum.at(line - 1) |> String.length()
    start = column |> max(1) |> min(width + 1)

    %{
      path: path,
      range: %{start: %{line: line, character: start}, end: %{line: line, character: width + 1}},
      message: message(warning),
      severity: :warning,
      source: "dialyzer"
    }
  end

  # Dialyxir prints the location on the first line and a rule under the message.
  defp message(warning) do
    [_location, message] = warning |> Formatter.Dialyxir.format() |> String.split("\n", parts: 2)
    message |> String.trim_trailing("_") |> String.trim()
  end
end
