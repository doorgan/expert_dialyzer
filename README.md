# ExpertDialyzer

[Dialyzer](https://www.erlang.org/doc/apps/dialyzer/dialyzer.html) support for
[Expert](https://github.com/expert-lsp/expert), the Elixir language server.
Dialyzer's warnings show up in your editor after each build.

> [!IMPORTANT]
>
> ExpertDialyzer needs a version of Expert with extensions, which is not
> released yet. Use a [nightly build](https://github.com/expert-lsp/expert#nightly-builds)
> until then.

## Installation

Add `expert_dialyzer` to the dependencies of your project:

```elixir
defp deps do
  [
    {:expert_dialyzer, github: "doorgan/expert_dialyzer", only: :test, runtime: false}
  ]
end
```

Expert compiles projects in the `:test` environment, so the dependency is only
needed there.

If your project already depends on Dialyxir, its `:only` option must include
`:test`:

```elixir
{:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
```

The first analysis includes your dependencies, so it takes longer. Later ones
only analyze what changed. On Erlang/OTP 25, the whole project is analyzed each
time.

## Configuration

ExpertDialyzer reads these [Dialyxir](https://github.com/jeremyjh/dialyxir)
options from `:dialyzer` in `project/0` in your `mix.exs`: `:flags`,
`:ignore_warnings`, `:plt_apps`, `:plt_add_apps`, `:plt_add_deps` and
`:plt_ignore_apps`.

Dialyzer runs after each build. To run it once builds have stopped for some
time, set a delay in milliseconds:

```elixir
def project do
  [
    app: :my_app,
    deps: deps(),
    expert: [extensions: [expert_dialyzer: [did_compile: [delay: 5_000]]]]
  ]
end
```

## License

ExpertDialyzer is released under the Apache License 2.0. See [LICENSE](LICENSE).
