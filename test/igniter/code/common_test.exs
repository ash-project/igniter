# SPDX-FileCopyrightText: 2024 igniter contributors <https://github.com/ash-project/igniter/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule Igniter.Code.CommonTest do
  alias Igniter.Code.Common
  alias Sourceror.Zipper
  use ExUnit.Case
  require Igniter.Code.Function
  import ExUnit.CaptureLog
  doctest Igniter.Code.Common

  describe "move_to_last/2" do
    test "no matching nodes returns :error" do
      assert :error =
               """
               foo = 1
               """
               |> Sourceror.parse_string!()
               |> Sourceror.Zipper.zip()
               |> Igniter.Code.Common.move_to_last(&match?({:=, _, [{:bar, _, _}, _]}, &1.node))
    end

    test "move to the last matching node" do
      assert {:ok, zipper} =
               """
               foo = 1
               bar = 1
               foo = 2
               bar = 2
               """
               |> Sourceror.parse_string!()
               |> Sourceror.Zipper.zip()
               |> Igniter.Code.Common.move_to_last(&match?({:=, _, [{:foo, _, _}, _]}, &1.node))

      assert Igniter.Util.Debug.code_at_node(zipper) == "foo = 2"
    end
  end

  describe "topmost/1" do
    test "escapes subtrees using `within`" do
      """
      [
        [1, 2, 3],
        [4, 5, 6]
      ]
      """
      |> Sourceror.parse_string!()
      |> Sourceror.Zipper.zip()
      |> Sourceror.Zipper.down()
      |> Sourceror.Zipper.down()
      |> Igniter.Code.Common.within(fn zipper ->
        send(self(), {:zipper, Sourceror.Zipper.topmost(zipper)})

        {:ok, zipper}
      end)

      assert_received {:zipper, zipper}

      assert Igniter.Util.Debug.code_at_node(zipper) ==
               String.trim_trailing("""
               [
                 [1, 2, 3],
                 [4, 5, 6]
               ]
               """)
    end
  end

  describe "move_to_cursor_match_in_scope/1" do
    test "escapes subtrees using `within`" do
      pattern = """
      if config_env() == :prod do
        __cursor__()
      end
      """

      assert {:ok, zipper} =
               """
               foo = 10

               bar = 12

               if config_env() == :prod do
                 12
               end
               """
               |> Sourceror.parse_string!()
               |> Sourceror.Zipper.zip()
               |> Igniter.Code.Common.move_to_cursor_match_in_scope(pattern)

      assert Igniter.Util.Debug.code_at_node(zipper) == "12"
    end
  end

  describe "current_env/2" do
    test "knows about aliases" do
      zipper =
        """
        defmodule Foo do
          alias Foo.Bar.Baz

          [Baz]
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      with {:ok, zipper} <- Igniter.Code.Module.move_to_defmodule(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_right(zipper, &Igniter.Code.List.list?/1),
           {:ok, zipper} <- Igniter.Code.List.prepend_new_to_list(zipper, Foo.Bar.Baz) do
        assert zipper
               |> Sourceror.Zipper.top()
               |> Igniter.Util.Debug.code_at_node() ==
                 String.trim_trailing("""
                 defmodule Foo do
                   alias Foo.Bar.Baz

                   [Baz]
                 end
                 """)
      else
        _ ->
          flunk("Should not reach this case")
      end
    end

    test "uses existing aliases" do
      zipper =
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.Bar.Baz

          [Baz]
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      with {:ok, zipper} <- Igniter.Code.Module.move_to_defmodule(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_right(zipper, &Igniter.Code.List.list?/1),
           {:ok, zipper} <- Igniter.Code.List.prepend_new_to_list(zipper, Foo.Bar.Baz) do
        assert zipper
               |> Igniter.Code.Common.add_code("[Foo.Bar.Baz.Blart]")
               |> Sourceror.Zipper.top()
               |> Igniter.Util.Debug.code_at_node() ==
                 String.trim_trailing("""
                 defmodule Foo do
                   alias Foo.Bar
                   alias Foo.Bar.Baz

                   [Baz]
                   [Baz.Blart]
                 end
                 """)
      else
        _ ->
          flunk("Should not reach this case")
      end
    end

    test "doesn't use existing aliases with expand_env?: false" do
      zipper =
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.Bar.Baz

          [Baz]
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      with {:ok, zipper} <- Igniter.Code.Module.move_to_defmodule(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_right(zipper, &Igniter.Code.List.list?/1),
           {:ok, zipper} <- Igniter.Code.List.prepend_new_to_list(zipper, Foo.Bar.Baz) do
        assert zipper
               |> Igniter.Code.Common.add_code("[Foo.Bar.Baz.Blart]", expand_env?: false)
               |> Sourceror.Zipper.top()
               |> Igniter.Util.Debug.code_at_node() ==
                 String.trim_trailing("""
                 defmodule Foo do
                   alias Foo.Bar
                   alias Foo.Bar.Baz

                   [Baz]
                   [Foo.Bar.Baz.Blart]
                 end
                 """)
      else
        _ ->
          flunk("Should not reach this case")
      end
    end

    test "warns on deprecated placement argument" do
      zipper =
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.Bar.Baz

          [Baz]
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      with {:ok, zipper} <- Igniter.Code.Module.move_to_defmodule(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_right(zipper, &Igniter.Code.List.list?/1),
           {:ok, zipper} <- Igniter.Code.List.prepend_new_to_list(zipper, Foo.Bar.Baz) do
        log =
          capture_log(fn ->
            assert zipper
                   |> Igniter.Code.Common.add_code("[Foo.Bar.Baz.Blart]", :after)
                   |> Sourceror.Zipper.top()
                   |> Igniter.Util.Debug.code_at_node() ==
                     String.trim_trailing("""
                     defmodule Foo do
                       alias Foo.Bar
                       alias Foo.Bar.Baz

                       [Baz]
                       [Baz.Blart]
                     end
                     """)
          end)

        assert log =~
                 "Passing an atom as the third argument to `Igniter.Code.Common.add_code/3` is deprecated in favor of an options list."
      end
    end
  end

  describe "rightmost/1" do
    test "moves the zipper to the right most node with one element" do
      {:ok, zipper} =
        """
        defmodule RightmostTest do
          def foo do
            [a: 1, b: 2]
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()
        |> Igniter.Code.Function.move_to_def(:foo, 0)

      zipper = zipper |> Zipper.down() |> Igniter.Code.Common.rightmost()

      assert Igniter.Util.Debug.code_at_node(zipper) ==
               "[a: 1, b: 2]"
    end

    test "moves the zipper to the right most node with multiple elements" do
      {:ok, zipper} =
        """
        defmodule RightmostTest do
          def foo do
            opts = %{}

            [a: 1, b: 2]
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()
        |> Igniter.Code.Function.move_to_def(:foo, 0)

      zipper = zipper |> Zipper.down() |> Igniter.Code.Common.rightmost()

      assert Igniter.Util.Debug.code_at_node(zipper) ==
               "[a: 1, b: 2]"
    end
  end

  describe "replace_code" do
    test "quoted code can replace a keyword value from parsed source" do
      zipper =
        """
        foo(bar: baz(1, 2))
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      {:ok, zipper} =
        Igniter.Code.Function.update_nth_argument(zipper, 0, fn zipper ->
          Igniter.Code.Keyword.set_keyword_key(zipper, :bar, nil, fn zipper ->
            {:ok,
             Igniter.Code.Common.replace_code(
               zipper,
               quote(do: :crypto.mac(:hmac, :sha256, "key", a: 1, b: [2, 3]))
             )}
          end)
        end)

      assert zipper |> Zipper.topmost_root() |> Sourceror.to_string() ==
               ~s|foo(bar: :crypto.mac(:hmac, :sha256, "key", a: 1, b: [2, 3]))|
    end
  end

  describe "add_code" do
    test "adding a new do block uses block syntax" do
      zipper =
        """
        foo()
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      result =
        Igniter.Code.Common.replace_code(zipper, """
        foo do
          hello
        end
        """)
        |> Igniter.Util.Debug.code_at_node()

      assert String.trim_trailing("""
             foo do
               hello
             end
             """) == result
    end

    test "adding multiple blocks" do
      zipper =
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.Bar.Baz

          if foo do
            random = "what"
            url = "url"
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      with {:ok, zipper} <- Igniter.Code.Module.move_to_defmodule(zipper),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <-
             Igniter.Code.Function.move_to_function_call_in_current_scope(zipper, :if, 2),
           {:ok, zipper} <- Igniter.Code.Common.move_to_do_block(zipper),
           {:ok, zipper} <-
             Igniter.Code.Function.move_to_function_call(zipper, :=, 2, fn call ->
               Igniter.Code.Function.argument_matches_pattern?(
                 call,
                 0,
                 {:url, _, ctx} when is_atom(ctx)
               )
             end) do
        assert zipper
               |> Igniter.Project.Config.modify_config_code(
                 [Foo, :url],
                 :app,
                 {:url, [], nil}
               )
               |> elem(1)
               |> Sourceror.Zipper.top()
               |> Igniter.Util.Debug.code_at_node() ==
                 String.trim_trailing("""
                 defmodule Foo do
                   alias Foo.Bar
                   alias Foo.Bar.Baz

                   if foo do
                     random = "what"
                     url = "url"
                     config :app, Foo, url: url
                   end
                 end
                 """)
      else
        _ ->
          flunk("Should not reach this case")
      end
    end

    test "adds code as a comment when commented?: true" do
      result =
        "import Config"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      assert result ==
               """
               import Config
               # config :my_app, enabled: true
               """
               |> String.trim_trailing()
    end

    test "keeps commented code inside the enclosing block" do
      source = """
      if config_env() == :prod do
        # Keep this explanation.
        config :my_app, enabled: false
      end
      """

      {:ok, target} =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.move_to(&match?({:config, _, _}, &1.node))

      result =
        target
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      if config_env() == :prod do
        # Keep this explanation.
        config :my_app, enabled: false
        # config :my_app, enabled: true
      end
      """

      assert result == String.trim_trailing(expected)
    end

    test "places commented code after an entire do/end expression" do
      source = """
      if config_env() == :prod do
        config :my_app, enabled: false
      end
      """

      result =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      if config_env() == :prod do
        config :my_app, enabled: false
      end

      # config :my_app, enabled: true
      """

      assert result == String.trim_trailing(expected)
    end

    test "comments every line when inserting before an expression" do
      result =
        "import Config"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.add_code(
          "config :my_app, enabled: true\nconfig :other_app, retries: 3",
          commented?: true,
          placement: :before
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      # config :my_app, enabled: true
      # config :other_app, retries: 3
      import Config
      """

      assert result == String.trim_trailing(expected)
    end

    test "inserts commented code between expressions within a subtree" do
      source = """
      import Config
      config :my_app, enabled: false
      config :other_app, retries: 3
      """

      zipper =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()

      {:ok, updated} =
        Common.within(zipper, fn subtree ->
          {:ok, target} =
            Common.move_to(
              subtree,
              &match?({:config, _, [_, _]}, &1.node)
            )

          {:ok,
           Common.add_code(
             target,
             "config :my_app, enabled: true",
             commented?: true
           )}
        end)

      result =
        updated
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      import Config
      config :my_app, enabled: false
      # config :my_app, enabled: true
      config :other_app, retries: 3
      """

      assert result == String.trim_trailing(expected)
    end

    test "inserts commented code before a list node" do
      zipper =
        "[1, 2]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.maybe_move_to_single_child_block()

      result =
        zipper
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true,
          placement: :before
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      # config :my_app, enabled: true
      [1, 2]
      """

      assert result == String.trim_trailing(expected)
    end

    test "adds explanatory comments before commented code" do
      result =
        "import Config"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true,
          leading_comments: ["Uncomment to enable this feature."]
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      import Config
      # Uncomment to enable this feature.
      # config :my_app, enabled: true
      """

      assert result == String.trim_trailing(expected)
    end

    test "adds explanatory comments around commented code" do
      result =
        "import Config"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Common.add_code(
          "config :my_app, enabled: true",
          commented?: true,
          leading_comments: ["Uncomment to enable this feature."],
          trailing_comments: ["Restart the application after changing this."]
        )
        |> Zipper.root()
        |> Sourceror.to_string()

      expected = """
      import Config
      # Uncomment to enable this feature.
      # config :my_app, enabled: true
      # Restart the application after changing this.
      """

      assert result == String.trim_trailing(expected)
    end
  end

  describe "add_code with trailing comments" do
    @describetag :regression

    test "adds code after a lone expression that is followed by comments" do
      zipper =
        """
        foo()
        # comment
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      assert zipper
             |> Igniter.Code.Common.add_code("bar()")
             |> Sourceror.Zipper.topmost_root()
             |> Sourceror.to_string() == "foo()\nbar()\n# comment"
    end

    test "adds code before a lone expression that is followed by comments" do
      zipper =
        """
        foo()
        # comment
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      assert zipper
             |> Igniter.Code.Common.add_code("bar()", placement: :before)
             |> Sourceror.Zipper.topmost_root()
             |> Sourceror.to_string() == "bar()\nfoo()\n# comment"
    end

    test "adds code after the comments of a source that only has comments" do
      zipper =
        """
        # comment
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      assert zipper
             |> Igniter.Code.Common.add_code("bar()")
             |> Sourceror.Zipper.topmost_root()
             |> Sourceror.to_string() == "# comment\nbar()"
    end

    test "adds code before the comments of a source that only has comments" do
      zipper =
        """
        # comment
        """
        |> Sourceror.parse_string!()
        |> Sourceror.Zipper.zip()

      assert zipper
             |> Igniter.Code.Common.add_code("bar()", placement: :before)
             |> Sourceror.Zipper.topmost_root()
             |> Sourceror.to_string() == "bar()\n# comment"
    end
  end

  describe "remove_all_matches" do
    test "removes all matches" do
      source =
        """
        attributes do
          attribute :label, :string, required: true
          attribute :key, :string, :last_arg_seems_to_stick
          attribute :data, :villain
          attribute :key, :string, :another_one_that_sticks
          attribute :data, :villain
        end
        """

      zipper =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()

      zipper =
        Igniter.Code.Common.remove_all_matches(
          zipper,
          fn z ->
            Igniter.Code.Function.function_call?(z, :attribute, 2) &&
              Igniter.Code.Function.argument_equals?(z, 1, :villain)
          end
        )

      assert Sourceror.to_string(zipper.node) ==
               """
               attributes do
                 attribute(:label, :string, required: true)
                 attribute(:key, :string, :last_arg_seems_to_stick)
                 attribute(:key, :string, :another_one_that_sticks)
               end
               """
               |> String.trim_trailing()
    end
  end

  describe "update_all_matches" do
    test "code can be replaced" do
      source =
        """
        attributes do
          attribute :label, :string, required: true
          attribute :key, :string, :last_arg_seems_to_stick
          attribute :data, :villain
          attribute :key, :string, :another_one_that_sticks
          attribute :data, :villain
        end
        """

      zipper =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()

      {:ok, zipper} =
        Igniter.Code.Common.update_all_matches(
          zipper,
          fn z ->
            Igniter.Code.Function.function_call?(z, :attribute, 2) &&
              Igniter.Code.Function.argument_equals?(z, 1, :villain)
          end,
          fn zipper ->
            {:ok,
             Zipper.replace(
               zipper,
               quote do
                 testing(:code_insertion)
               end
             )}
          end
        )

      assert Sourceror.to_string(zipper.node) ==
               """
               attributes do
                 attribute(:label, :string, required: true)
                 attribute(:key, :string, :last_arg_seems_to_stick)
                 testing(:code_insertion)
                 attribute(:key, :string, :another_one_that_sticks)
                 testing(:code_insertion)
               end
               """
               |> String.trim_trailing()
    end

    test "code can be replaced with multi line replacement" do
      source =
        """
        listings do
          query %{status: :published, order: "asc sequence"}
          filters([
            [label: :name, filter: "name"],
            [label: :status, filter: "status"]
          ])
        end
        """

      zipper =
        source
        |> Sourceror.parse_string!()
        |> Zipper.zip()

      {:ok, zipper} =
        Igniter.Code.Common.update_all_matches(
          zipper,
          fn z ->
            Igniter.Code.Function.function_call?(z, :filters, 1)
          end,
          fn zipper ->
            {:ok,
             Igniter.Code.Common.replace_code(
               zipper,
               quote do
                 filter(:status)
                 filter(:order)
               end
             )}
          end
        )

      assert Sourceror.to_string(zipper.node) ==
               """
               listings do
                 query(%{status: :published, order: "asc sequence"})
                 filter(:status)
                 filter(:order)
               end
               """
               |> String.trim_trailing()
    end
  end

  describe "move_right/2" do
    test "moves a zipper to the right until a predicate matches" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()

      assert {:ok, %Zipper{node: {:__block__, _, [3]}}} =
               Common.move_right(zipper, fn
                 %Zipper{node: {:__block__, _, [3]}} -> true
                 _ -> false
               end)
    end

    test "can match the first node tested" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()

      assert {:ok, %Zipper{node: {:__block__, _, [0]}}} =
               Common.move_right(zipper, fn
                 %Zipper{node: {:__block__, _, [0]}} -> true
                 _ -> false
               end)
    end

    test "returns :error if the predicate never matches" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()

      assert Common.move_right(zipper, fn _ -> false end) == :error
    end

    test "moves a zipper to the right a given number of times" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()

      assert {:ok, %Zipper{node: {:__block__, _, [3]}}} = Common.move_right(zipper, 3)
    end

    test "returns :error if zipper cannot be moved right a given number of times" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()

      assert Common.move_right(zipper, 4) == :error
    end
  end

  describe "move_left/2" do
    test "moves a zipper to the left until a predicate matches" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()
        |> Common.rightmost()

      assert {:ok, %Zipper{node: {:__block__, _, [0]}}} =
               Common.move_left(zipper, fn
                 %Zipper{node: {:__block__, _, [0]}} -> true
                 _ -> false
               end)
    end

    test "can match the first node tested" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()
        |> Common.rightmost()

      assert {:ok, %Zipper{node: {:__block__, _, [3]}}} =
               Common.move_left(zipper, fn
                 %Zipper{node: {:__block__, _, [3]}} -> true
                 _ -> false
               end)
    end

    test "returns :error if the predicate never matches" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()
        |> Common.rightmost()

      assert Common.move_left(zipper, fn _ -> false end) == :error
    end

    test "moves a zipper to the left a given number of times" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()
        |> Common.rightmost()

      assert {:ok, %Zipper{node: {:__block__, _, [0]}}} = Common.move_left(zipper, 3)
    end

    test "returns :error if zipper cannot be moved right a given number of times" do
      zipper =
        "[0, 1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.down()
        |> Zipper.down()
        |> Common.rightmost()

      assert Common.move_left(zipper, 4) == :error
    end
  end

  describe "move_upwards/2" do
    test "moves a zipper upwards until a predicate matches" do
      {:ok, zipper} =
        """
        defmodule UpwardsTest do
          @foo 1
          def upwards_test do
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Igniter.Code.Function.move_to_def(:upwards_test, 0)

      assert {:ok, %Zipper{node: {:defmodule, _, _}}} =
               Common.move_upwards(zipper, &Igniter.Code.Function.function_call?(&1, :defmodule))
    end

    test "returns :error if the predicate never matches" do
      {:ok, zipper} =
        """
        defmodule UpwardsTest do
          @foo 1
          def upwards_test do
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Igniter.Code.Function.move_to_def(:upwards_test, 0)

      assert Common.move_upwards(zipper, fn _ -> false end) == :error
    end

    test "moves a zipper upwards a given number of times" do
      {:ok, zipper} =
        """
        defmodule UpwardsTest do
          @foo 1
          def upwards_test do
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Igniter.Code.Function.move_to_function_call(:def, 2)

      assert {:ok, %Zipper{node: {:defmodule, _, _}}} = Common.move_upwards(zipper, 4)
    end

    test "returns :error if zipper cannot be moved up a given number of times" do
      {:ok, zipper} =
        """
        defmodule UpwardsTest do
          @foo 1
          def upwards_test do
          end
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Igniter.Code.Function.move_to_function_call(:def, 2)

      assert Common.move_upwards(zipper, 5) == :error
    end
  end

  describe "expand_literal/1" do
    test "it resolves basic literals" do
      assert {:ok, :literal} = :literal |> Zipper.zip() |> Igniter.Code.Common.expand_literal()

      assert {:ok, {Module, []}} =
               {Module, []} |> Zipper.zip() |> Igniter.Code.Common.expand_literal()
    end

    test "it resolves literals that are the single child of a :__block__" do
      assert {:ok, :literal} =
               {:__block__, [], [:literal]}
               |> Zipper.zip()
               |> Igniter.Code.Common.expand_literal()
    end

    test "it returns an error when the node does not resolve to a literal" do
      assert :error =
               "@should_error"
               |> Sourceror.parse_string!()
               |> Zipper.zip()
               |> Igniter.Code.Common.expand_literal()
    end

    test "it can expand a tuple" do
      assert {:ok, {Module, []}} =
               "{Module, []}"
               |> Sourceror.parse_string!()
               |> Zipper.zip()
               |> Igniter.Code.Common.expand_literal()
    end
  end

  describe "replace_code/2" do
    test "replaces simple values" do
      zipper =
        "[1, 2, 3]"
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.search_pattern("2")
        |> Common.replace_code(":replaced")

      expected = "[1, :replaced, 3]"

      replaced = Common.replace_code(zipper, ":replaced")
      refute replaced.supertree
      assert {:__block__, _, [:replaced]} = replaced.node
      assert expected == replaced |> Zipper.topmost_root() |> Sourceror.to_string()

      subtree_replaced = zipper |> Zipper.subtree() |> Common.replace_code(":replaced")
      assert subtree_replaced.supertree
      assert {:__block__, _, [:replaced]} = subtree_replaced.node
      assert expected == subtree_replaced |> Zipper.topmost_root() |> Sourceror.to_string()
    end

    test "does not shorten the target of an alias using the aliases in scope" do
      zipper =
        """
        alias Ns.Bar
        :replace_me
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.find(&match?({:__block__, _, [:replace_me]}, &1))
        |> Common.replace_code("""
        alias Ns.Bar
        Ns.Bar.call()
        """)

      assert zipper |> Zipper.topmost_root() |> Sourceror.to_string() ==
               "alias Ns.Bar\nalias Ns.Bar\nBar.call()"
    end

    test "replaces in blocks" do
      zipper =
        """
        block do
          one()
          two()
          three()
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.search_pattern("two()")

      expected = """
      block do
        one()
        replaced()
        three()
      end\
      """

      replaced = Common.replace_code(zipper, "replaced()")
      refute replaced.supertree
      assert {:replaced, _, []} = replaced.node
      assert expected == replaced |> Zipper.topmost_root() |> Sourceror.to_string()

      subtree_replaced = zipper |> Zipper.subtree() |> Common.replace_code("replaced()")
      assert subtree_replaced.supertree
      assert {:replaced, _, []} = subtree_replaced.node
      assert expected == subtree_replaced |> Zipper.topmost_root() |> Sourceror.to_string()
    end

    test "extends in blocks" do
      zipper =
        """
        block do
          one()
          two()
          three()
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.search_pattern("two()")

      expected =
        """
        block do
          one()
          replaced1()
          replaced2()
          three()
        end\
        """

      replaced = zipper |> Common.replace_code("replaced1()\nreplaced2()\n")
      refute replaced.supertree
      assert {:replaced1, _, []} = replaced.node
      assert expected == replaced |> Zipper.topmost_root() |> Sourceror.to_string()

      subtree_replaced =
        zipper |> Zipper.subtree() |> Common.replace_code("replaced1()\nreplaced2()\n")

      assert subtree_replaced.supertree
      assert {:replaced1, _, []} = replaced.node
      assert expected == subtree_replaced |> Zipper.topmost_root() |> Sourceror.to_string()
    end

    test "keeps newlines" do
      zipper =
        """
        block do
          one()

          two()
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.search_pattern("one()")

      expected =
        """
        block do
          replaced1()
          replaced2()

          two()
        end\
        """

      replaced = zipper |> Common.replace_code("replaced1()\nreplaced2()\n")
      refute replaced.supertree
      assert {:replaced1, _, []} = replaced.node
      assert expected == replaced |> Zipper.topmost_root() |> Sourceror.to_string()

      subtree_replaced =
        zipper |> Zipper.subtree() |> Common.replace_code("replaced1()\nreplaced2()\n")

      assert subtree_replaced.supertree
      assert {:replaced1, _, []} = replaced.node
      assert expected == subtree_replaced |> Zipper.topmost_root() |> Sourceror.to_string()
    end

    test "handles comments" do
      zipper =
        """
        block do
          one()
        end
        """
        |> Sourceror.parse_string!()
        |> Zipper.zip()
        |> Zipper.search_pattern("one()")

      expected =
        """
        block do
          # commented()
          nil
        end
        """
        |> String.trim_trailing()

      replaced = Common.replace_code(zipper, "# commented()")
      refute replaced.supertree
      assert expected == replaced |> Zipper.topmost_root() |> Sourceror.to_string()

      subtree_replaced = zipper |> Zipper.subtree() |> Common.replace_code("# commented()")

      assert subtree_replaced.supertree
      assert expected == subtree_replaced |> Zipper.topmost_root() |> Sourceror.to_string()
    end
  end
end
