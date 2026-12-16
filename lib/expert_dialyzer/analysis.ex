defmodule ExpertDialyzer.Analysis do
  @moduledoc false

  @erlang_apps [:erts, :kernel, :stdlib, :crypto]
  @elixir_apps [:elixir]

  def run(analysis), do: run(analysis, if(otp() >= 26, do: :incremental, else: :classic))

  # Dialyxir reports its progress on the Mix shell, which prints through the group
  # leader.
  def run(analysis, mode) do
    {:ok, io} = StringIO.open("")
    leader = Process.group_leader()
    Process.group_leader(self(), io)

    warnings = if mode == :incremental, do: incremental(analysis), else: classic(analysis)

    Process.group_leader(self(), leader)
    StringIO.close(io)
    warnings
  end

  # Incremental mode keeps the analysis of every module in one PLT, and analyzes
  # again only the modules that changed since the last run.
  defp incremental(analysis) do
    core_ebins = Enum.map(@erlang_apps ++ @elixir_apps, &ebin/1)
    iplt = Path.join(analysis.storage_path, "iplt-#{otp()}_elixir-#{System.version()}")
    new_iplt = iplt <> ".new"
    File.rm(new_iplt)

    warnings =
      :dialyzer.run(
        analysis_type: :incremental,
        files_rec:
          charlists(Enum.uniq(core_ebins ++ analysis.plt_ebins ++ analysis.project_ebins)),
        warning_files_rec: charlists(analysis.project_ebins),
        from: :byte_code,
        init_plt: String.to_charlist(iplt),
        output_plt: String.to_charlist(new_iplt),
        warnings: analysis.flags
      )

    # Dialyzer can stop while it writes the PLT, and it can't read an incomplete one.
    if File.exists?(new_iplt), do: File.rename!(new_iplt, iplt)
    warnings
  end

  # Dialyxir builds each PLT on top of the smaller ones, so it only analyzes the
  # dependencies again when they change.
  defp classic(analysis) do
    {:ok, _apps} = Application.ensure_all_started(:mix)
    prefix = Path.join(analysis.storage_path, "erlang-#{otp()}")
    erlang_plt = prefix <> ".plt"
    elixir_plt = "#{prefix}_elixir-#{System.version()}.plt"
    deps_plt = "#{prefix}_elixir-#{System.version()}_deps.plt"

    # Dialyzer can stop while it writes a PLT, and Dialyxir raises for an incomplete one.
    for plt <- [erlang_plt, elixir_plt, deps_plt],
        match?({:error, :not_valid}, :dialyzer.plt_info(String.to_charlist(plt))),
        do: File.rm!(plt)

    Dialyxir.Plt.check([
      {deps_plt, analysis.plt_apps ++ @elixir_apps ++ @erlang_apps},
      {elixir_plt, @elixir_apps},
      {erlang_plt, @erlang_apps}
    ])

    :dialyzer.run(
      init_plt: String.to_charlist(deps_plt),
      files_rec: charlists(analysis.project_ebins),
      from: :byte_code,
      check_plt: false,
      warnings: analysis.flags
    )
  end

  defp otp, do: :otp_release |> :erlang.system_info() |> List.to_integer()

  defp ebin(app), do: app |> :code.lib_dir() |> to_string() |> Path.join("ebin")

  defp charlists(paths), do: Enum.map(paths, &String.to_charlist/1)
end
