defmodule ExpertDialyzerTest do
  use ExUnit.Case, async: false

  alias ExpertDialyzer.Analysis

  @moduletag :tmp_dir
  @moduletag timeout: :infinity

  setup %{tmp_dir: root} do
    ebin = compile(root, "sample.ex")

    request = %{
      event: :compile,
      root_path: root,
      storage_path: Path.join(Mix.Project.build_path(), "plts"),
      build_path: root,
      config: [],
      apps: [%{app: "sample", path: root, ebin: ebin}],
      dependencies: []
    }

    File.mkdir_p!(request.storage_path)
    {:ok, request: request, path: Path.join(root, "sample.ex"), ebin: ebin}
  end

  test "reports the warnings of the project", %{request: request, path: path} do
    assert %{diagnostics: [diagnostic]} = ExpertDialyzer.analyze(request)
    assert diagnostic.path == path
    assert diagnostic.range.start.line == 2
    assert diagnostic.severity == :warning
    assert diagnostic.message =~ "success typing"
  end

  test "finds the files of umbrella children", %{request: request} do
    child = Path.join(request.root_path, "apps/child")
    ebin = compile(child, "lib/child.ex")

    request = %{request | apps: [%{app: "child", path: child, ebin: ebin}]}
    assert %{diagnostics: [diagnostic]} = ExpertDialyzer.analyze(request)
    assert diagnostic.path == Path.join(child, "lib/child.ex")
  end

  test "keeps its PLT in the storage path", %{request: request} do
    ExpertDialyzer.analyze(request)
    assert [_ | _] = Path.wildcard(Path.join(request.storage_path, "*plt*"))
  end

  # Only incremental mode writes this PLT, and it needs Erlang/OTP 26.
  @tag skip: System.otp_release() < "26"
  test "ignores the PLT of a run that stopped while writing it", %{request: request} do
    ExpertDialyzer.analyze(request)
    [plt] = Path.wildcard(Path.join(request.storage_path, "iplt-*"))
    File.write!(plt <> ".new", "incomplete")

    for _run <- 1..2 do
      assert %{diagnostics: [_diagnostic]} = ExpertDialyzer.analyze(request)
    end
  end

  test "skips the warnings that the ignore file lists", %{request: request} do
    File.write!(Path.join(request.root_path, ".dialyzer_ignore.exs"), "[~r/invalid_contract/]")
    assert %{diagnostics: []} = ExpertDialyzer.analyze(request)
  end

  test "skips the builds that a later one replaces", %{request: request} do
    results =
      1..3
      |> Enum.map(fn _ -> Task.async(fn -> ExpertDialyzer.analyze(request) end) end)
      |> Task.await_many(:infinity)

    assert Enum.any?(results, &match?(%{diagnostics: [_]}, &1))
    assert nil in results
  end

  test "builds Dialyxir's PLTs without incremental mode", %{request: request, ebin: ebin} do
    assert [{:warn_contract_types, _location, {:invalid_contract, _arguments}}] =
             classic(request, ebin)

    assert [_ | _] = Path.wildcard(Path.join(request.storage_path, "erlang-*_deps.plt"))
  end

  test "builds Dialyxir's incomplete PLTs again", %{request: request, ebin: ebin} do
    classic(request, ebin)

    for plt <- Path.wildcard(Path.join(request.storage_path, "erlang-*.plt")) do
      File.write!(plt, "incomplete")
      assert [_warning] = classic(request, ebin)
    end
  end

  defp classic(request, ebin) do
    analysis = %{
      storage_path: request.storage_path,
      plt_apps: [],
      plt_ebins: [],
      project_ebins: [ebin],
      flags: []
    }

    Analysis.run(analysis, :classic)
  end

  defp compile(directory, file) do
    ebin = Path.join(directory, "ebin")
    File.mkdir_p!(ebin)
    File.mkdir_p!(Path.dirname(Path.join(directory, file)))

    # Incremental mode remembers modules across runs, so each test has its own.
    module = "ExpertDialyzerTest.Sample#{System.unique_integer([:positive])}"
    source = "defmodule #{module} do\n  @spec run() :: :ok\n  def run, do: :error\nend\n"
    File.write!(Path.join(directory, file), source)

    # Mix compiles tests without debug info, which Dialyzer reads.
    options = Code.compiler_options()
    Code.compiler_options(debug_info: true)
    on_exit(fn -> Code.compiler_options(options) end)

    # Elixir records the file relative to the directory it compiled in.
    File.cd!(directory, fn ->
      {:ok, [_module], _diagnostics} =
        Kernel.ParallelCompiler.compile_to_path([file], ebin, return_diagnostics: true)
    end)

    ebin
  end
end
