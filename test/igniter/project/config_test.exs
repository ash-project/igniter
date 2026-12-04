# SPDX-FileCopyrightText: 2024 igniter contributors <https://github.com/ash-project/igniter/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Igniter.Project.ConfigTest do
  use ExUnit.Case

  import Igniter.Test

  describe "configure/6" do
    test "it creates the config file if it does not exist" do
      test_project()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo, :bar], "baz")
      |> assert_creates("config/fake.exs", """
      import Config
      config :fake, foo: [bar: "baz"]
      """)
    end

    test "it creates nested config from quoted code" do
      test_project()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:foo, :bar],
        {:code, quote(do: :crypto.mac(:hmac, :sha256, "key", "salt"))}
      )
      |> assert_creates("config/fake.exs", """
      import Config
      config :fake, foo: [bar: :crypto.mac(:hmac, :sha256, "key", "salt")]
      """)
    end

    # Normalizing quoted code wraps a list in a `:__block__`; wrapping that again left the
    # keyword list double-wrapped, so it no longer formatted as a trailing keyword argument.
    @tag :regression
    test "it creates three argument config from a quoted keyword list" do
      test_project()
      |> Igniter.Project.Config.configure_new(
        "fake.exs",
        :fake,
        [Fake.Module],
        {:code,
         quote do
           [
             engine: Fake.Engine,
             queues: [default: 10],
             lifeline: [rescue_after: {2, :hours}],
             repo: Fake.Repo
           ]
         end}
      )
      |> assert_creates("config/fake.exs", """
      import Config

      config :fake, Fake.Module,
        engine: Fake.Engine,
        queues: [default: 10],
        lifeline: [rescue_after: {2, :hours}],
        repo: Fake.Repo
      """)
    end

    @tag :regression
    test "it updates nested keyword values in three argument config" do
      test_project()
      |> Igniter.create_new_file("config/dev.exs", """
      import Config
      config :demo, DemoWeb.Endpoint,
        http: [ip: {127, 0, 0, 1}, port: 4000],
        check_origin: false,
        code_reloader: true,
        debug_errors: true,
        secret_key_base: "A0DSgxjGCYZ6fCIrBlg6L+qC/cdoFq5Rmomm53yacVmN95Wcpl57Gv0sTJjKjtIp",
        watchers: [
          esbuild: {Esbuild, :install_and_run, [:default, ~w(--sourcemap=inline --watch)]},
          tailwind: {Tailwind, :install_and_run, [:default, ~w(--watch)]}
        ]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "dev.exs",
        :demo,
        [DemoWeb.Endpoint, :http, :port],
        {:code, Sourceror.parse_string!("4100")}
      )
      |> assert_has_patch("config/dev.exs", """
      4 - |  http: [ip: {127, 0, 0, 1}, port: 4000],
      4 + |  http: [ip: {127, 0, 0, 1}, port: 4100],
      """)
    end

    @tag :regression
    test "it only updates the matching config when another config has the same nested key" do
      test_project()
      |> Igniter.create_new_file("config/dev.exs", """
      import Config

      config :demo, OtherWeb.Endpoint,
        http: [ip: {127, 0, 0, 1}, port: 4000]

      config :demo, DemoWeb.Endpoint,
        http: [ip: {127, 0, 0, 1}, port: 4000]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "dev.exs",
        :demo,
        [DemoWeb.Endpoint, :http, :port],
        {:code, Sourceror.parse_string!("4100")}
      )
      |> assert_has_patch("config/dev.exs", """
      5 - |config :demo, DemoWeb.Endpoint, http: [ip: {127, 0, 0, 1}, port: 4000]
      5 + |config :demo, DemoWeb.Endpoint, http: [ip: {127, 0, 0, 1}, port: 4100]
      """)
    end

    test "it doesn't modify a file if the updater returns an error" do
      igniter =
        test_project(
          files: %{
            "config/config.exs" => """
            import Config

            config :my_app,
              foo: [
                bar: :baz
              ]
            """
          }
        )

      if Igniter.Project.Config.configures_key?(igniter, "config.exs", :my_app, :foo) do
        Igniter.Project.Config.configure(igniter, "config.exs", :my_app, :foo, nil,
          updater: fn _zipper -> :error end
        )
      else
        igniter
      end
      |> assert_unchanged()
    end

    test "it merges with 2 arg version of existing config" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, buz: [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo, :bar], "baz")
      |> assert_has_patch("config/fake.exs", """
      3 - |config :fake, buz: [:blat]
      3 + |config :fake, buz: [:blat], foo: [bar: "baz"]
      """)
    end

    @tag :regression
    test "it handles this final `if` statement while formatting modules" do
      test_project()
      |> Igniter.create_new_file("config/test.exs", """
        import Config

        if __DIR__ |> Path.join("dev.secret.exs") |> File.exists?(), do: import_config("dev.secret.exs")

        import_config "host.exs"
      """)
      |> apply_igniter!()
      |> Igniter.Project.Module.create_module(Foo.Bar, "def foo, do: 10")
      |> Igniter.format(nil)
    end

    @tag :regression
    test "it sets the spark formatter plugins" do
      test_project()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :spark,
        [:formatter, :"Ash.Resource"],
        [],
        updater: fn x ->
          x
        end
      )
      |> Igniter.Project.Config.configure("fake.exs", :spark, [:formatter, :"Ash.Domain"], [],
        updater: fn x ->
          x
        end
      )
      |> assert_creates("config/fake.exs", """
      import Config
      config :spark, formatter: ["Ash.Resource": [], "Ash.Domain": []]
      """)
    end

    @tag :regression
    test "it merges the spark formatter plugins" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
      import Config
      config :spark, formatter: ["Ash.Resource": []]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :spark,
        [:formatter, :"Ash.Resource", :section_order],
        [:section],
        updater: fn zipper ->
          case Igniter.Code.List.prepend_new_to_list(zipper, :section) do
            {:ok, zipper} -> {:ok, zipper}
            :error -> {:ok, zipper}
          end
        end
      )
      |> assert_has_patch("config/fake.exs", """
      2 - |config :spark, formatter: ["Ash.Resource": []]
      2 + |config :spark, formatter: ["Ash.Resource": [section_order: [:section]]]
      """)
    end

    test "it merges with 2 arg version of existing config with a single path item" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, buz: [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo], "baz")
      |> assert_has_patch(
        "config/fake.exs",
        """
        3   - |config :fake, buz: [:blat]
        3 + |config :fake, buz: [:blat], foo: "baz"
        """
      )
    end

    test "it chooses the 3 arg version when first item in path is not pretty" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [Foo.Bar, :bar], "baz")
      |> assert_has_patch("config/fake.exs", """
      2 + |config :fake, Foo.Bar, bar: "baz"
      """)
    end

    test "it doesn't add non-pretty keys to existing config" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config
        config :fake, foo: 10
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [Foo.Bar, :bar], "baz")
      |> assert_has_patch("config/fake.exs", """
      2 + |config :fake, Foo.Bar, bar: "baz"
      """)
    end

    test "it chooses the 3 arg version when first item in path is not pretty, and merges that way" do
      test_project()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [Foo.Bar, :bar], "baz")
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [Foo.Bar, :buz], "biz")
      |> assert_has_patch("config/fake.exs", """
      2   - |config :fake, Foo.Bar, bar: "baz"
      2 + |config :fake, Foo.Bar, bar: "baz", buz: "biz"
      """)
    end

    test "it merges with 3 arg version of existing config" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, :buz, [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo, :bar], "baz")
      |> assert_has_patch("config/fake.exs", """
      3 + |config :fake, foo: [bar: "baz"]
      3 4 |config :fake, :buz, [:blat]
      """)
    end

    @tag :regression
    test "it merges with 3 arg version of existing config with the config set to []" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :foo, SomeModule, []
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :foo,
        [SomeModule, :level1, :level2],
        :value
      )
      |> assert_has_patch("config/fake.exs", """
      3   - |config :foo, SomeModule, []
      3 + |config :foo, SomeModule, level1: [level2: :value]
      """)
    end

    @tag :regression
    test "it merges with 3 arg version of existing config with the config set to [] and the path is one level deeper than existing" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :foo, SomeModule, [level1: []]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :foo,
        [SomeModule, :level1, :level2, :level3],
        :value
      )
      |> assert_has_patch("config/fake.exs", """
      3 - |config :foo, SomeModule, level1: []
      3 + |config :foo, SomeModule, level1: [level2: [level3: :value]]
      """)
    end

    @tag :regression
    test "it merges with 2 arg version of existing config with the config set to [] and the path is one level deeper than existing" do
      test_project()
      |> Igniter.create_new_file(
        "config/fake.exs",
        """
          import Config

          config :level1,
            version: "1.0.0",
            level2: []
        """
      )
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :level1,
        [:level2, :level3],
        1
      )
      |> assert_has_patch(
        "config/fake.exs",
        """
        3 3 |config :level1,
        4 4 |  version: "1.0.0",
        5 - |  level2: []
        5 + |  level2: [level3: 1]
        """
      )
    end

    test "it merges with 3 arg version of existing config with a single path item" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, :buz, [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo], "baz")
      |> assert_has_patch("config/fake.exs", """
      3 + |config :fake, foo: "baz"
      3 4 |config :fake, :buz, [:blat]
      """)
    end

    test "present values can be updated" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, :buz, [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:buz], "baz",
        updater: fn list ->
          Igniter.Code.List.prepend_new_to_list(list, "baz")
        end
      )
      |> assert_has_patch("config/fake.exs", """
      3 - |config :fake, :buz, [:blat]
      3 + |config :fake, :buz, ["baz", :blat]
      """)
    end

    test "we merge configs even in large config files" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
      # this is too

      import Config

      # this is a comment

      config :fake, :buz, [:blat]

      # trailing comment
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:buz], "baz",
        updater: fn list ->
          Igniter.Code.List.prepend_new_to_list(list, "baz")
        end
      )
      |> assert_has_patch("config/fake.exs", """
      5  5   |# this is a comment
      6  6   |
      7    - |config :fake, :buz, [:blat]
         7 + |config :fake, :buz, ["baz", :blat]
      8  8   |
      9  9   |# trailing comment
      """)
    end

    test "integers can be used as values" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, :buz, [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:buz], 12)
      |> assert_has_patch("config/fake.exs", """
      3 - |config :fake, :buz, [:blat]
      3 + |config :fake, :buz, 12
      """)
    end

    @tag :regression
    test "arbitrary data structures can be used as values" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config
        config :level1, :level2, level3: [{"hello", "world"}]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :level1,
        [:level2, :level3],
        [
          {"hello1", "world1"}
        ]
      )
      |> assert_has_patch("config/fake.exs", """
      2   - |config :level1, :level2, level3: [{"hello", "world"}]
        2 + |config :level1, :level2, level3: [{"hello1", "world1"}]
      """)
    end

    @tag :regression
    test "quoted code can be used as values" do
      test_project()
      |> Igniter.create_new_file(
        "config/fake.exs",
        """
          import Config

          config :tailwind,
            version: "1.0.0",
            default: []
        """
      )
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :tailwind,
        [:default, :args],
        {:code,
         Sourceror.parse_string!("""
         ~w(--config=tailwind.config.js --input=css/app.css --output=../output/assets/app.css)
         """)}
      )
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :tailwind,
        [:default, :cd],
        {:code,
         Sourceror.parse_string!("""
         Path.expand("../assets", __DIR__)
         """)}
      )
      |> assert_creates("config/fake.exs", """
      import Config

      config :tailwind,
        version: "1.0.0",
        default: [
          args: ~w(--config=tailwind.config.js --input=css/app.css --output=../output/assets/app.css),
          cd: Path.expand("../assets", __DIR__)
        ]
      """)
    end

    test "present values can be updated by updating map keys" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, foo: %{"a" => ["a", "b"]}
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo], %{"b" => ["c", "d"]},
        updater: fn zipper ->
          Igniter.Code.Map.set_map_key(zipper, "b", ["c", "d"], fn zipper ->
            with {:ok, zipper} <- Igniter.Code.List.prepend_new_to_list(zipper, "c") do
              Igniter.Code.List.prepend_new_to_list(zipper, "d")
            end
          end)
        end
      )
      |> assert_has_patch("config/fake.exs", """
      3   - |config :fake, foo: %{"a" => ["a", "b"]}
        3 + |config :fake, foo: %{"a" => ["a", "b"], "b" => ["c", "d"]}
      """)
    end

    test "it presents users with instructions on how to update a malformed config" do
      assert {:ok, _igniter,
              %{
                warnings: [
                  """
                  Please set the following config in config/fake.exs:

                      config :fake, foo: %{"b" => ["c", "d"]}

                  A failure message!
                  """
                ]
              }} =
               test_project()
               |> Igniter.create_new_file("config/fake.exs", """
                 config :fake, foo: %{"a" => ["a", "b"]}
               """)
               |> apply_igniter!()
               |> Igniter.Project.Config.configure(
                 "fake.exs",
                 :fake,
                 [:foo],
                 %{"b" => ["c", "d"]},
                 failure_message: "A failure message!"
               )
               |> apply_igniter()
    end

    test "places code after last matching node" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
      import Config

      foo = 1
      foo = 2

      if System.get_env("PHX_SERVER") do
        config :fake, FakeWeb.Endpoint, server: true
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:foo],
        {:code, Sourceror.parse_string!("foo")},
        after: &match?({:=, _, [{:foo, _, _}, _]}, &1.node)
      )
      |> assert_has_patch("config/fake.exs", """
      4  4   |foo = 2
      5  5   |
         6 + |config :fake, foo: foo
         7 + |
      6  8   |if System.get_env("PHX_SERVER") do
      """)
    end

    test "places code into next config after matching node" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
      import Config

      foo = "bar"
      bar = "baz"

      config :fake, bar: [:baz]

      if System.get_env("PHX_SERVER") do
        config :fake, FakeWeb.Endpoint, server: true
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:foo],
        {:code, Sourceror.parse_string!("foo")},
        after: &match?({:=, _, [{:foo, _, _}, _]}, &1.node)
      )
      |> assert_has_patch("config/fake.exs", """
      4  4   |bar = "baz"
      5  5   |
      6    - |config :fake, bar: [:baz]
         6 + |config :fake, bar: [:baz], foo: foo
      """)
    end

    # Sourceror wraps a lone expression followed by comments in a special single-child
    # block; adding a second expression to that block crashed the formatter.
    @tag :regression
    test "it adds config to a file that only has `import Config` and comments" do
      test_project(
        files: %{
          "config/fake.exs" => """
          import Config

          # some comment
          # another comment
          """
        }
      )
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo, :bar], "baz")
      |> assert_content_equals("config/fake.exs", """
      import Config
      config :fake, foo: [bar: "baz"]

      # some comment
      # another comment
      """)
    end

    @tag :regression
    test "configure_new/6 adds config to a file that only has `import Config` and comments" do
      test_project(
        files: %{
          "config/fake.exs" => """
          import Config
          # some comment
          """
        }
      )
      |> Igniter.Project.Config.configure_new("fake.exs", :fake, [Fake.Module, :bar], "baz")
      |> assert_content_equals("config/fake.exs", """
      import Config
      config :fake, Fake.Module, bar: "baz"
      # some comment
      """)
    end

    test "respect mix.exs :config_path" do
      mix_exs = """
      defmodule Test.MixProject do
        use Mix.Project

        def project do
          [
            app: :test,
            config_path: "../../config/config.exs"
          ]
        end
      end
      """

      igniter =
        assert test_project()
               |> Igniter.create_or_update_elixir_file(
                 "mix.exs",
                 mix_exs,
                 &{:ok, Igniter.Code.Common.replace_code(&1, mix_exs)}
               )
               |> apply_igniter!()

      igniter
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:foo, :bar], "baz")
      |> assert_creates("../../config/fake.exs", """
      import Config
      config :fake, foo: [bar: "baz"]
      """)
    end

    test "creates configuration as a commented hint" do
      test_project()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:foo, :bar],
        "baz",
        commented?: true
      )
      |> assert_creates("config/fake.exs", """
      import Config
      # config :fake, foo: [bar: "baz"]
      """)
    end

    test "adding a commented hint preserves an existing active value" do
      igniter =
        test_project(
          files: %{
            "config/config.exs" => """
            import Config
            config :my_app, enabled: false
            """
          }
        )
        |> Igniter.Project.Config.configure(
          "config.exs",
          :my_app,
          [:enabled],
          true,
          commented?: true
        )

      source = Rewrite.source!(igniter.rewrite, "config/config.exs")
      content = Rewrite.Source.get(source, :content)

      assert Config.Reader.eval!(
               "config/config.exs",
               content,
               []
             )[:my_app][:enabled] == false

      assert content =~ "# config :my_app, enabled: true"
    end

    test "adding a commented hint preserves an existing module configuration" do
      igniter =
        test_project(
          files: %{
            "config/config.exs" => """
            import Config
            config :my_app, MyApp.Endpoint, enabled: false
            """
          }
        )
        |> Igniter.Project.Config.configure(
          "config.exs",
          :my_app,
          [MyApp.Endpoint, :enabled],
          true,
          commented?: true
        )

      source = Rewrite.source!(igniter.rewrite, "config/config.exs")
      content = Rewrite.Source.get(source, :content)

      assert Config.Reader.eval!(
               "config/config.exs",
               content,
               []
             )[:my_app][MyApp.Endpoint][:enabled] == false

      assert content =~ "# config :my_app, MyApp.Endpoint, enabled: true"
    end

    test "creates a commented hint with explanatory comments" do
      test_project()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:enabled],
        true,
        commented?: true,
        leading_comments: ["Uncomment to enable this feature."],
        trailing_comments: ["Restart after changing this."]
      )
      |> assert_creates("config/fake.exs", """
      import Config
      # Uncomment to enable this feature.
      # config :fake, enabled: true
      # Restart after changing this.
      """)
    end

    test "creates a commented hint with explanatory comments around uncommented config" do
      test_project()
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:enabled],
        true,
        leading_comments: ["Uncomment to enable this feature."],
        trailing_comments: ["Restart after changing this."]
      )
      |> assert_creates("config/fake.exs", """
      import Config
      # Uncomment to enable this feature.
      config :fake, enabled: true
      # Restart after changing this.
      """)
    end

    test "adds explanatory comments to active configuration in an existing file" do
      test_project(
        files: %{
          "config/fake.exs" => """
          import Config
          config :other, foo: :bar
          """
        }
      )
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:enabled],
        true,
        leading_comments: ["Enables the feature."],
        trailing_comments: ["Restart after changing this."]
      )
      |> assert_content_equals("config/fake.exs", """
      import Config
      # Enables the feature.
      config :fake, enabled: true
      # Restart after changing this.
      config :other, foo: :bar
      """)
    end

    test "does not duplicate explanatory comments on active configuration when run twice" do
      test_project()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:enabled], true,
        leading_comments: ["Enables the feature."]
      )
      |> apply_igniter!()
      |> Igniter.Project.Config.configure("fake.exs", :fake, [:enabled], true,
        leading_comments: ["Enables the feature."]
      )
      |> assert_unchanged()
    end

    test "does not duplicate a commented hint when run twice" do
      igniter =
        test_project()
        |> Igniter.Project.Config.configure(
          "fake.exs",
          :fake,
          [:enabled],
          true,
          commented?: true
        )
        |> apply_igniter!()

      igniter
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:enabled],
        true,
        commented?: true
      )
      |> assert_unchanged()
    end

    test "a hint in another scope does not prevent insertion" do
      igniter =
        test_project(
          files: %{
            "config/fake.exs" => """
            import Config

            if config_env() == :prod do
              # config :fake, enabled: true
            end
            """
          }
        )
        |> Igniter.Project.Config.configure(
          "fake.exs",
          :fake,
          [:enabled],
          true,
          commented?: true
        )

      source = Rewrite.source!(igniter.rewrite, "config/fake.exs")
      content = Rewrite.Source.get(source, :content)

      config =
        Config.Reader.eval!(
          "config/fake.exs",
          content,
          env: :dev
        )

      assert Keyword.get(config, :fake, []) == []

      assert length(
               Regex.scan(
                 ~r/^\s*# config :fake, enabled: true\s*$/m,
                 content
               )
             ) == 2
    end

    test "does not duplicate a commented hint in an environment scope" do
      igniter =
        test_project(
          files: %{
            "config/fake.exs" => """
            import Config

            if config_env() == :prod do
              config :fake, enabled: false
            end
            """
          }
        )
        |> Igniter.Project.Config.configure(
          "fake.exs",
          :fake,
          [:enabled],
          true,
          commented?: true,
          env: :prod
        )
        |> apply_igniter!()

      igniter
      |> Igniter.Project.Config.configure(
        "fake.exs",
        :fake,
        [:enabled],
        true,
        commented?: true,
        env: :prod
      )
      |> assert_unchanged()
    end
  end

  @tag :regression
  test "works with conditional import present in config file" do
    # this test just asserts no error is raised doing this
    test_project()
    |> Igniter.create_new_file("config/config.exs", """
    import Config
    config :foo, :bar, 10

    if Mix.target() == :host do
      import_config "host.exs"
    else
      import_config "target.exs"
    end
    """)
    |> apply_igniter!()
  end

  test "configures_root_key?/3" do
    igniter =
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
      import Config

      config :foo, key1: "key1"
      config Test, key2: "key2"
      """)
      |> apply_igniter!()

    assert Igniter.Project.Config.configures_root_key?(igniter, "fake.exs", :foo) == true
    assert Igniter.Project.Config.configures_root_key?(igniter, "fake.exs", :fooo) == false
    assert Igniter.Project.Config.configures_root_key?(igniter, "fake.exs", Test) == true
    assert Igniter.Project.Config.configures_root_key?(igniter, "fake.exs", Testt) == false
  end

  describe "configure_runtime_env/6" do
    test "present value is overwritten by default" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      if config_env() == :prod do
        config :fake, :buz, :blat
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure_runtime_env(:prod, :fake, [:buz], "baz")
      |> assert_has_patch("config/runtime.exs", """
      4 - |  config :fake, :buz, :blat
      4 + |  config :fake, :buz, "baz"
      """)
    end

    test "present multi-line value is overwritten with quoted code" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      if config_env() == :prod do
        config :fake,
          secret:
            :crypto.mac(
              :hmac,
              :sha256,
              System.get_env("SECRET_KEY_BASE"),
              "salt"
            )
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure_runtime_env(
        :prod,
        :fake,
        [:secret],
        {:code,
         quote do
           :crypto.mac(:hmac, :sha512, System.get_env("SECRET_KEY_BASE"), "salt")
         end}
      )
      |> assert_has_patch("config/runtime.exs", """
      5 + |    secret: :crypto.mac(:hmac, :sha512, System.get_env("SECRET_KEY_BASE"), "salt")
      """)
    end
  end

  describe "configure_runtime_env/6 with comments" do
    @describetag :regression

    test "it adds config to a file that only has comments" do
      test_project(
        files: %{
          "config/runtime.exs" => """
          # some comment

          # another comment
          """
        }
      )
      |> Igniter.Project.Config.configure_runtime_env(:prod, :fake, [:buz], "baz")
      |> assert_content_equals("config/runtime.exs", """
      # some comment

      # another comment
      if config_env() == :prod do
        config :fake, buz: "baz"
      end
      """)
    end

    test "it adds config to a file that only has `import Config` and comments" do
      test_project(
        files: %{
          "config/runtime.exs" => """
          import Config

          # some comment
          """
        }
      )
      |> Igniter.Project.Config.configure_runtime_env(:prod, :fake, [:buz], "baz")
      |> assert_content_equals("config/runtime.exs", """
      import Config

      if config_env() == :prod do
        config :fake, buz: "baz"
      end

      # some comment
      """)
    end
  end

  describe "configure/6 scoped options" do
    test "inserts config inside prod block with env: :prod" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      if config_env() == :prod do
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "postgres://localhost",
        env: :prod
      )
      |> assert_has_patch("config/runtime.exs", """
      4 + |  config :fake, database_url: "postgres://localhost"
      """)
    end

    test "inserts config inside reversed prod block with env: :prod" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      if :prod == config_env() do
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "postgres://localhost",
        env: :prod
      )
      |> assert_has_patch("config/runtime.exs", """
      4 + |  config :fake, database_url: "postgres://localhost"
      """)
    end

    test "updates existing key inside prod block without duplicating at top level" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      config :fake, other: true

      if config_env() == :prod do
        config :fake, database_url: "old"
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "new",
        env: :prod
      )
      |> assert_has_patch("config/runtime.exs", """
      6 - |  config :fake, database_url: "old"
      6 + |  config :fake, database_url: "new"
      """)
    end

    test "inserts config inside custom scope with in_scope:" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config

      if some_condition do
      end
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:key],
        "value",
        in_scope: [
          """
          if some_condition do
            __cursor__()
          end
          """
        ]
      )
      |> assert_has_patch("config/runtime.exs", """
      4 + |  config :fake, key: "value"
      """)
    end

    test "raises when both env and in_scope are provided" do
      assert_raise ArgumentError, ~r/cannot pass both :env and :in_scope/, fn ->
        test_project()
        |> apply_igniter!()
        |> Igniter.Project.Config.configure(
          "runtime.exs",
          :fake,
          [:key],
          "value",
          env: :prod,
          in_scope: ["if config_env() == :prod do\n__cursor__()\nend"]
        )
      end
    end

    test "warns when scope is missing by default" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "postgres://localhost",
        env: :prod
      )
      |> assert_unchanged()
      |> assert_has_warning(fn warning ->
        String.contains?(warning, "Could not find if config_env() == :prod")
      end)
    end

    test "skips when scope is missing and on_scope_missing: :skip" do
      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "postgres://localhost",
        env: :prod,
        on_scope_missing: :skip
      )
      |> assert_unchanged()
    end

    test "uses fallback when scope is missing" do
      patterns = [
        """
        if config_env() == :prod do
          __cursor__()
        end
        """
      ]

      test_project()
      |> Igniter.create_new_file("config/runtime.exs", """
      import Config
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure(
        "runtime.exs",
        :fake,
        [:database_url],
        "postgres://localhost",
        env: :prod,
        on_scope_missing: fn zipper ->
          case zipper
               |> Igniter.Code.Common.add_code("""
               if config_env() == :prod do
               end
               """)
               |> Igniter.Code.Common.move_to_cursor_match_in_scope(patterns) do
            {:ok, scoped_zipper} -> {:ok, scoped_zipper}
            :error -> :error
          end
        end
      )
      |> assert_has_patch("config/runtime.exs", """
      3 + |if config_env() == :prod do
      4 + |  config :fake, database_url: "postgres://localhost"
      5 + |end
      """)
    end
  end

  describe "configures_key?/3" do
    setup do
      %{
        igniter:
          test_project()
          |> Igniter.create_new_file("config/fake.exs", """
          import Config

          config :foo, key1: [key2: "key2"]
          config :bar, Test, key3: "key3"
          config :xyz, Test, key4: [key5: "key5"]
          """)
          |> apply_igniter!()
      }
    end

    test "works when the last argument is a single atom and config/2 is used", %{igniter: igniter} do
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :foo, :key1) == true
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :foo, :key2) == false
    end

    test "works when the path is empty, behaving like configures_root_key?", %{igniter: igniter} do
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :foo, []) == true
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :bar, []) == true
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :nope, []) == false
    end

    test "works when the last argument is a single atom and config/3 is used", %{igniter: igniter} do
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :bar, Test) == true
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :bar, Testt) == false
    end

    test "works when the last argument is a path in a keyword list and config/2 is used", %{
      igniter: igniter
    } do
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :foo, [:key1, :key2]) ==
               true

      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :foo, [:key1, :key3]) ==
               false
    end

    test "works when the last argument is a path in a keyword list and config/3 is used", %{
      igniter: igniter
    } do
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :bar, [Test, :key3]) ==
               true

      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :bar, [Test, :key4]) ==
               false

      # deeply nested
      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :xyz, [
               Test,
               :key4,
               :key5
             ]) ==
               true

      assert Igniter.Project.Config.configures_key?(igniter, "fake.exs", :xyz, [
               Test,
               :key4,
               :key6
             ]) ==
               false
    end
  end

  describe "modify_configuration_code/5" do
    test "replace existing config" do
      zipper =
        ~s"""
        import Config
        config :fake, foo: [bar: "baz"]
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      config =
        zipper
        |> Igniter.Project.Config.modify_config_code([:foo], :fake, true)
        |> elem(1)
        |> Igniter.Util.Debug.code_at_node()

      assert String.contains?(config, "config :fake, foo: true")
    end

    test "update existing config" do
      zipper =
        ~s"""
        import Config
        config :fake, foo: [bar: "baz"]
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      config =
        zipper
        |> Igniter.Project.Config.modify_config_code([:foo], :fake, true,
          updater: fn zipper ->
            Igniter.Code.Keyword.put_in_keyword(zipper, [:bar], true)
          end
        )
        |> elem(1)
        |> Igniter.Util.Debug.code_at_node()

      assert String.contains?(config, "config :fake, foo: [bar: true]")
    end

    test "update existing config twice" do
      zipper =
        ~s"""
        import Config
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      config =
        zipper
        |> Igniter.Project.Config.modify_config_code([:a], :app, 1)
        |> elem(1)
        |> Igniter.Project.Config.modify_config_code([:b], :app, 2)
        |> elem(1)
        |> Igniter.Util.Debug.code_at_node()

      assert String.contains?(config, "config :app, a: 1, b: 2")
    end
  end

  describe "configure_group" do
    test "adds configuration with a comment above it" do
      test_project()
      |> Igniter.Project.Config.configure_group(
        "config.exs",
        :foo,
        [:bar],
        [
          {:baz, :buz}
        ],
        comment: """
          Configures the foobar to
          accomplish the barbaz
        """
      )
      |> assert_creates("config/config.exs", """
      #  Configures the foobar to
      #  accomplish the barbaz
      import Config
      config :foo, bar: [baz: :buz]
      """)
    end

    test "alters configuration without adding a comment if the group is already configured" do
      test_project()
      |> Igniter.Project.Config.configure("config.exs", :foo, [:bar], [])
      |> apply_igniter!()
      |> Igniter.Project.Config.configure_group(
        "config.exs",
        :foo,
        [:bar],
        [
          {:baz, :buz}
        ],
        comment: """
          Configures the foobar to
          accomplish the barbaz
        """
      )
      |> assert_has_patch("config/config.exs", """
       - |config :foo, bar: []
       + |config :foo, bar: [baz: :buz]
      """)
    end

    test "works with an empty shared prefix when the root key is already configured via config/3" do
      test_project()
      |> Igniter.create_new_file("config/config.exs", """
      import Config

      config :foo, Some.Module, other: :thing
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.configure_group(
        "config.exs",
        :foo,
        [],
        [
          {[:bar], :baz},
          {[:nested, :key], :value}
        ]
      )
      |> assert_has_patch("config/config.exs", """
      + |config :foo, bar: :baz, nested: [key: :value]
      """)
    end
  end

  describe "configure_group with comments" do
    @tag :regression
    test "adds configuration to a file that only has `import Config` and comments" do
      test_project(
        files: %{
          "config/fake.exs" => """
          import Config

          # some comment
          """
        }
      )
      |> Igniter.Project.Config.configure_group(
        "fake.exs",
        :fake,
        [:foo],
        [{:bar, "baz"}, {:buz, "biz"}],
        comment: "Configures fake"
      )
      |> assert_content_equals("config/fake.exs", """
      import Config
      # Configures fake
      config :fake, foo: [bar: "baz", buz: "biz"]

      # some comment
      """)
    end
  end

  describe "remove_application_configuration/3" do
    test "it does not create the config file if it does not exist" do
      test_project()
      |> Igniter.Project.Config.remove_application_configuration("fake.exs", :fake)
      |> refute_creates("config/fake.exs")
    end

    test "it removes the applications configuration if it exists" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, buz: [:blat]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.remove_application_configuration("fake.exs", :fake)
      |> assert_has_patch("config/fake.exs", """
      3 - |config :fake, buz: [:blat]
      """)
    end

    test "it removes duplicate application configurations" do
      test_project()
      |> Igniter.create_new_file("config/fake.exs", """
        import Config

        config :fake, buz: [:blat]
        config :fake, bar: [:blot]
      """)
      |> apply_igniter!()
      |> Igniter.Project.Config.remove_application_configuration("fake.exs", :fake)
      |> assert_has_patch("config/fake.exs", """
      3 - |config :fake, buz: [:blat]
      4 - |config :fake, bar: [:blot]
      """)
    end
  end
end
