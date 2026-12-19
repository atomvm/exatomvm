defmodule Mix.Tasks.Atomvm.Packbeam do
  use Mix.Task

  @shortdoc "Bundle the application into an AVM file"

  @moduledoc """
  Bundle an application into an AVM file that can be flashed to a micro-controller and (or directly on a unix host) executed by the AtomVM virtual machine.

  Modules under `Mix.Tasks`, the project's own tasks and those of its dependencies, are left
  out: they run on the build host, never on the device. A call into one of them from the code
  that is packed is reported by `atomvm.check` as not available on AtomVM.

  The `priv` files of the project and of its runtime dependencies are packed as `app/priv/...`,
  the names `atomvm:read_priv/2` looks up. Dependencies declared with `runtime: false` are left
  out, together with their `priv` files.

  > #### Info {: .info}
  >
  > Normally using this task manually is not required, it is called automatically by `atomvm.esp32.flash`, `atomvm.stm32.flash` and `atomvm.pico.flash`.

  ## Usage example

  Within your AtomVM mix project run

  `
  $ mix atomvm.packbeam
  `

  ## Configuration

  ExAtomVM can be configured from the mix.ex file and supports the following settings for the
  `atomvm.packbeam` task.

    * `:start` - The name of the module containing the start/0 entrypoint function. Only to be used to override the `:start` options defined in the the projects `mix.exs` This would not normally be needed, unless the user had an alternate mode of operation e.g like a client/server app that normally builds the client, but when building the server uses a different start module.
    * `:include_lines` - When `true`, line number information (the `Line` chunk) is kept in the packed BEAM files, so that stack traces on AtomVM carry line numbers, at the cost of a bigger AVM file. Defaults to `false`.

  ## Command line options

  Properties in the mix.exs file may be over-ridden on the command line using long-style flags (prefixed by --) by the same name
  as the [supported properties](#module-configuration)

  For example, you can use the `--start` option to specify or override the `start` property,
  or the `--include_lines` flag to enable the `include_lines` property.
  """

  alias ExAtomVM.PackBEAM
  alias ExAtomVM.TaskHelp
  alias Mix.Project
  alias Mix.Tasks.Atomvm.Check

  def run(args) do
    with {:check, {:ok, _}} <- {:check, Check.run(args)},
         {:args, {:ok, options}} <- {:args, parse_args(args)},
         config = Project.config(),
         {:atomvm, {:ok, avm_config}} <- {:atomvm, Keyword.fetch(config, :atomvm)},
         {:start, {:ok, start_module}} <-
           {:start, Map.get(options, :start, Keyword.fetch(avm_config, :start))},
         pack_opts = pack_opts(options, avm_config),
         :ok <- pack_avm_deps(pack_opts),
         :ok <- pack_priv(pack_opts),
         start_beam_file = "#{Atom.to_string(start_module)}.beam",
         :ok <-
           pack_beams(Project.compile_path(), start_beam_file, "#{config[:app]}.avm", pack_opts) do
      {:ok, []}
    else
      {:check, _} ->
        IO.puts("error: failed check, .beam files will not be packed.")
        :error

      {:atomvm, :error} ->
        IO.puts(TaskHelp.missing_config())
        :error

      {:start, :error} ->
        IO.puts(TaskHelp.missing_start())
        :error

      nil ->
        IO.puts("error: ATOMVM_INSTALL_PREFIX env var is not set.")
        :error

      error ->
        IO.puts("error: unexpected error: #{inspect(error)}.")
        :error
    end
  end

  defp pack_opts(options, avm_config) do
    [
      include_lines:
        Map.get(options, :include_lines, Keyword.get(avm_config, :include_lines, false))
    ]
  end

  defp pack_avm_deps(pack_opts) do
    dep_files = list_dep_beams() ++ list_dep_priv()

    case avm_deps_path() do
      {:ok, avm_path} ->
        dep_avms = list_dep_avms(avm_path)
        PackBEAM.make_avm(dep_files ++ dep_avms, "deps.avm", pack_opts)

      {:error, :no_avm_deps_path} ->
        PackBEAM.make_avm(dep_files, "deps.avm", pack_opts)
    end
  end

  # Each runtime dependency's priv files keep the `app/priv/...` names that
  # `atomvm:read_priv/2` looks up, as atomvm_rebar3_plugin packs them.
  defp list_dep_priv() do
    Mix.Dep.cached()
    |> runtime_deps()
    |> Enum.flat_map(fn build -> priv_inputs(Path.basename(build), Path.join(build, "priv")) end)
  end

  defp list_dep_avms(avm_path) do
    avm_path
    |> File.ls!()
    |> Enum.map(fn file -> {Path.join(avm_path, file), :avm} end)
  end

  defp list_dep_beams() do
    runtime_deps_beams()
    |> Enum.map(fn beam_file -> {beam_file, :beam} end)
  end

  def beam_files(path) do
    for file <- File.ls!(path), String.ends_with?(file, ".beam"), not mix_task?(file) do
      Path.join(path, file)
    end
  end

  defp mix_task?(file), do: String.starts_with?(file, "Elixir.Mix.Tasks.")

  defp pack_priv(pack_opts) do
    app = Project.config()[:app]

    app
    |> Atom.to_string()
    |> priv_inputs(Application.app_dir(app, "priv"))
    |> PackBEAM.make_avm("priv.avm", pack_opts)
  end

  defp priv_inputs(app, priv_dir_path) do
    if File.exists?(priv_dir_path) do
      priv_dir_path
      |> get_all_files()
      |> Enum.map(fn file ->
        {file, [file: Path.join([app, "priv", Path.relative_to(file, priv_dir_path)])]}
      end)
    else
      []
    end
  end

  defp get_all_files(dir) do
    all_files = Path.wildcard(Path.join(dir, "*"))

    regular_files =
      Enum.filter(all_files, fn path ->
        File.regular?(path)
      end)

    sub_dirs =
      Enum.filter(all_files, fn path ->
        File.dir?(path)
      end)

    sub_files =
      Enum.reduce(sub_dirs, [], fn sub_dir, accum ->
        get_all_files(sub_dir) ++ accum
      end)

    regular_files ++ sub_files
  end

  defp pack_beams(beams_path, start_beam_file, out, pack_opts) do
    start_beam = Path.join(beams_path, start_beam_file)

    beams_path
    |> beam_files()
    |> List.delete(start_beam)
    |> Enum.map(fn file -> {file, :beam} end)
    |> List.insert_at(0, {start_beam, :beam_start})
    |> Enum.concat([{"deps.avm", :avm}, {"priv.avm", :avm}])
    |> PackBEAM.make_avm(out, pack_opts)
  end

  defp avm_deps_path() do
    deps_path = Project.deps_path()

    with true <- String.ends_with?(deps_path, "/deps"),
         deps_len = String.length(deps_path),
         prj_path = String.slice(deps_path, 0, deps_len - 5),
         avm_deps_path = Path.join(prj_path, "/avm_deps"),
         true <- File.exists?(avm_deps_path) do
      {:ok, avm_deps_path}
    else
      _ ->
        with prefix when prefix != nil <- System.get_env("ATOMVM_INSTALL_PREFIX"),
             true <- File.exists?(prefix) do
          {:ok, Path.join(prefix, "lib/AtomVM/ebin/")}
        else
          _ ->
            IO.puts("No avm_deps directory found.")

            IO.puts(
              "This message can be safely ignored when standard libraries are already flashed to lib partition."
            )

            {:error, :no_avm_deps_path}
        end
    end
  end

  def runtime_deps(deps, is_runtime_dep \\ false) do
    Enum.reduce(deps, [], fn dep, acc ->
      if Keyword.get(dep.opts, :runtime, true) and
           (is_runtime_dep == true or dep.top_level == true) do
        [dep.opts[:build] | runtime_deps(dep.deps, true) ++ acc]
      else
        acc
      end
    end)
  end

  def runtime_deps_beams() do
    Mix.Dep.cached()
    |> runtime_deps()
    |> Enum.reduce([], fn build, acc -> beam_files(Path.join(build, "ebin")) ++ acc end)
  end

  defp parse_args(args) do
    parse_args(args, %{})
  end

  defp parse_args([], accum) do
    {:ok, accum}
  end

  defp parse_args([<<"--start">>, start | t], accum) do
    parse_args(t, Map.put(accum, :start, start))
  end

  defp parse_args([<<"--include_lines">> | t], accum) do
    parse_args(t, Map.put(accum, :include_lines, true))
  end

  defp parse_args([_ | t], accum) do
    parse_args(t, accum)
  end
end
