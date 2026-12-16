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

    try do
      if mode == :incremental, do: incremental(analysis), else: classic(analysis)
    after
      Process.group_leader(self(), leader)
      StringIO.close(io)
    end
  end

  # Incremental mode keeps the analysis of every module in one PLT, and analyzes
  # again only the modules that changed since the last run.
  defp incremental(analysis) do
    core_ebins = Enum.map(@erlang_apps ++ @elixir_apps, &ebin/1)
    iplt = Path.join(analysis.storage_path, "iplt-#{otp()}_elixir-#{System.version()}")

    :dialyzer.run(
      analysis_type: :incremental,
      files_rec: charlists(Enum.uniq(core_ebins ++ analysis.plt_ebins ++ analysis.project_ebins)),
      warning_files_rec: charlists(analysis.project_ebins),
      from: :byte_code,
      init_plt: String.to_charlist(iplt),
      warnings: analysis.flags
    )
  end

  # Dialyxir builds each PLT on top of the smaller ones, so it only analyzes the
  # dependencies again when they change.
  defp classic(analysis) do
    {:ok, _apps} = Application.ensure_all_started(:mix)
    prefix = Path.join(analysis.storage_path, "erlang-#{otp()}")
    erlang_plt = prefix <> ".plt"
    elixir_plt = "#{prefix}_elixir-#{System.version()}.plt"
    deps_plt = "#{prefix}_elixir-#{System.version()}_deps.plt"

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
