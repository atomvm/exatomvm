defmodule Mix.Tasks.Atomvm.PackbeamTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Atomvm.Packbeam

  @tag :tmp_dir
  test "lists the beams of a directory, leaving the Mix tasks out", %{tmp_dir: dir} do
    for file <- [
          "Elixir.MyApp.beam",
          "Elixir.MyApp.Mix.Tasks.beam",
          "Elixir.Mix.Tasks.MyApp.Chore.beam",
          "Elixir.Mix.Tasks.Compile.Custom.beam",
          "my_app_helper.beam",
          "notes.txt"
        ] do
      File.write!(Path.join(dir, file), "")
    end

    assert Packbeam.beam_files(dir) |> Enum.map(&Path.basename/1) |> Enum.sort() ==
             ["Elixir.MyApp.Mix.Tasks.beam", "Elixir.MyApp.beam", "my_app_helper.beam"]

    assert Packbeam.beam_files(dir) |> Enum.all?(&String.starts_with?(&1, dir))
  end

  describe "the start module" do
    test "--start names an Elixir module, with or without the Elixir. prefix" do
      for name <- ["MyApp.Main", "Elixir.MyApp.Main"] do
        {:ok, options} = Packbeam.parse_args(["--start", name])

        assert Packbeam.start_module(options, []) == {:ok, MyApp.Main}
      end
    end

    test "--start overrides the start module of the atomvm section" do
      {:ok, options} = Packbeam.parse_args(["--include_lines", "--start", "MyApp.Main"])

      assert Packbeam.start_module(options, start: MyApp) == {:ok, MyApp.Main}
    end

    test "without --start the start module comes from the atomvm section" do
      {:ok, options} = Packbeam.parse_args(["--include_lines"])

      assert Packbeam.start_module(options, start: MyApp) == {:ok, MyApp}
    end

    test "there is no start module when neither names one" do
      {:ok, options} = Packbeam.parse_args([])

      assert Packbeam.start_module(options, include_lines: true) == :error
    end
  end
end
