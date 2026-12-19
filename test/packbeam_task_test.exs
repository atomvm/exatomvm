defmodule Mix.Tasks.Atomvm.PackbeamTaskTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir
  @exatomvm Path.expand("..", __DIR__)

  test "packs the priv files of runtime dependencies under their app names", %{tmp_dir: dir} do
    write_project(Path.join(dir, "dep_lib"), :dep_lib, "[]", %{
      "priv/top.txt" => "dep top",
      "priv/sub/nested.txt" => "dep nested"
    })

    write_project(Path.join(dir, "host_only"), :host_only, "[]", %{
      "priv/tool.txt" => "build host only"
    })

    write_project(
      Path.join(dir, "app"),
      :pt_app,
      """
      [
        {:exatomvm, path: #{inspect(@exatomvm)}, runtime: false},
        {:dep_lib, path: "../dep_lib"},
        {:host_only, path: "../host_only", runtime: false}
      ]
      """,
      %{
        "priv/own.txt" => "own",
        "lib/pt_app.ex" => "defmodule PtApp do\n  def start, do: :ok\nend\n"
      },
      atomvm: "[start: PtApp]"
    )

    app_dir = Path.join(dir, "app")

    for args <- [["deps.get"], ["atomvm.packbeam"]] do
      {output, status} =
        System.cmd("mix", args, cd: app_dir, env: [{"MIX_ENV", "dev"}], stderr_to_stdout: true)

      assert status == 0, output
    end

    elements = :packbeam_api.list(to_charlist(Path.join(app_dir, "pt_app.avm")))
    files = for e <- elements, into: %{}, do: {name(e), contents(e)}

    assert files["dep_lib/priv/top.txt"] == "dep top"
    assert files["dep_lib/priv/sub/nested.txt"] == "dep nested"
    assert files["pt_app/priv/own.txt"] == "own"
    refute Map.has_key?(files, "host_only/priv/tool.txt")
  end

  defp name(element), do: IO.iodata_to_binary(:packbeam_api.get_element_name(element))

  # AVM file entries are a 32-bit size followed by the data, then NUL and padding.
  defp contents(element) do
    case :packbeam_api.get_element_data(element) do
      <<size::32, data::binary-size(size), _padding::binary>> -> data
      _beam -> nil
    end
  end

  defp write_project(path, app, deps, files, opts \\ []) do
    module = app |> Atom.to_string() |> Macro.camelize()
    atomvm = if opts[:atomvm], do: ", atomvm: #{opts[:atomvm]}", else: ""

    files =
      Map.put(files, "mix.exs", """
      defmodule #{module}.MixProject do
        use Mix.Project

        def project do
          [app: #{inspect(app)}, version: "0.1.0", deps: #{String.trim(deps)}#{atomvm}]
        end
      end
      """)

    for {file, content} <- files do
      File.mkdir_p!(Path.dirname(Path.join(path, file)))
      File.write!(Path.join(path, file), content)
    end
  end
end
