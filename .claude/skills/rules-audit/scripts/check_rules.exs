# Flags candidates for the hand-checked CLAUDE.md style rules that Credo
# can't check. Every hit is a *candidate*: the skill decides which are real
# violations and which fall under a documented exception.
#
# Usage (from the project root):
#   elixir .claude/skills/rules-audit/scripts/check_rules.exs [--base REF] FILE...
#
# With --base, only hits on lines changed since REF (e.g. origin/main) are
# reported, plus everything in untracked files. Without it, whole files.
#
# Rules checked (names match the report):
#   nested-case      a `case` inside another case/with/if in the same function
#   nested-calls     f(g(x)) where x flows through each call's first argument
#   defp-order       a public def/defmacro after a defp in the same module
#   ecto-in-web      Repo / Ecto.Query / Ecto.Changeset in lib/*_web/
#   unaliased-module a multi-part module name written out in full 2+ times
#   inline-render    a LiveView in lib/*_web/live/ that defines render/1

defmodule RulesAudit do
  @not_calls ~w(|> & = when . __aliases__ @ {} %{} % <<>> fn case cond if unless with for
    assert refute assert_receive refute_receive assert_raise assert_received refute_received
    describe test setup def defp defmodule defmacro defmacrop do quote unquote :: and or not in
    == != === !== =~ < > <= >= + - * / <> ++ -- .. ! && || ^ \\\\ __block__ -> raise reraise try catch rescue
    import alias require use doc spec type typep opaque impl moduledoc field schema embedded_schema
    belongs_to has_many has_one many_to_many embeds_one embeds_many timestamps attr slot
    embed_templates on_mount live get post put patch delete pipe_through scope pipeline plug
    live_session forward live_dashboard)a

  @branching [:case, :with, :if, :unless]

  def run(argv) do
    {opts, paths, _} = OptionParser.parse(argv, strict: [base: :string])

    hits =
      paths
      |> Enum.flat_map(&check_file/1)
      |> only_changed(opts[:base])

    Enum.each(hits, fn {rule, path, line, detail} -> IO.puts("#{rule}\t#{path}:#{line}\t#{detail}") end)
    IO.puts(:stderr, "#{length(hits)} candidate(s) in #{length(paths)} file(s)")
  end

  defp only_changed(hits, nil), do: hits

  defp only_changed(hits, base) do
    changed = Map.new(Enum.uniq(Enum.map(hits, &elem(&1, 1))), &{&1, changed_lines(&1, base)})
    Enum.filter(hits, fn {_rule, path, line, _} -> changed[path] == :all or line in changed[path] end)
  end

  # Line numbers added or changed since `base`, or :all for untracked files.
  defp changed_lines(path, base) do
    {tracked, 0} = System.cmd("git", ["ls-files", "--", path])

    if tracked == "" do
      :all
    else
      {diff, _} = System.cmd("git", ["diff", "-U0", base, "--", path])

      ~r/^@@ -\S+ \+(\d+)(?:,(\d+))? @@/m
      |> Regex.scan(diff)
      |> Enum.flat_map(fn
        [_, start] -> [String.to_integer(start)]
        [_, _start, "0"] -> []
        [_, start, count] -> Enum.to_list(String.to_integer(start)..(String.to_integer(start) + String.to_integer(count) - 1))
      end)
    end
  end

  defp check_file(path) do
    case File.read(path) do
      {:ok, source} ->
        check_source(source, path)

      {:error, reason} ->
        IO.puts(:stderr, "skipping #{path}: #{:file.format_error(reason)}")
        []
    end
  end

  defp check_source(source, path) do
    case Code.string_to_quoted(source, columns: true) do
      {:ok, ast} ->
        nested_case(ast, path) ++
          nested_calls(ast, path) ++
          defp_order(ast, path) ++
          ecto_in_web(source, path) ++
          unaliased_modules(ast, path) ++
          inline_render(ast, path)

      {:error, _} ->
        [{"parse-error", path, 0, "could not parse"}]
    end
  end

  # --- nested-case -----------------------------------------------------------

  defp nested_case(ast, path) do
    {_ast, {_stack, hits}} = Macro.traverse(ast, {[], []}, &enter_branch/2, &leave_branch/2)

    Enum.map(Enum.reverse(hits), fn {line, outer} ->
      {"nested-case", path, line, "case inside #{outer}"}
    end)
  end

  defp enter_branch({kind, meta, _} = node, {stack, hits}) when kind in [:def, :defp, :fn] do
    {node, {[{:boundary, meta} | stack], hits}}
  end

  defp enter_branch({kind, meta, _} = node, {stack, hits}) when kind in @branching do
    hits =
      case {kind, enclosing_branch(stack)} do
        {:case, outer} when outer != nil -> [{meta[:line], outer} | hits]
        _ -> hits
      end

    {node, {[{kind, meta} | stack], hits}}
  end

  defp enter_branch(node, acc), do: {node, acc}

  defp leave_branch({kind, _, _} = node, {[_ | stack], hits})
       when kind in [:def, :defp, :fn] or kind in @branching,
       do: {node, {stack, hits}}

  defp leave_branch(node, acc), do: {node, acc}

  defp enclosing_branch(stack) do
    Enum.reduce_while(stack, nil, fn
      {:boundary, _}, _ -> {:halt, nil}
      {kind, _}, _ -> {:halt, kind}
    end)
  end

  # --- nested-calls ----------------------------------------------------------

  defp nested_calls(ast, path) do
    {_, hits} =
      Macro.prewalk(ast, [], fn node, acc ->
        with true <- call?(node),
             {outer, meta, [inner | _]} <- name_meta_args(node),
             true <- call?(inner),
             {inner_name, _, [value | _]} <- name_meta_args(inner),
             true <- data_value?(value) do
          {node, [{"nested-calls", path, meta[:line], "#{outer}(#{inner_name}(...), ...)"} | acc]}
        else
          _ -> {node, acc}
        end
      end)

    Enum.reverse(hits)
  end

  # A variable or field access (`auction.id`): data flowing through the calls.
  # Literals are excluded on purpose: builders called on literals are an
  # allowed exception in CLAUDE.md.
  defp data_value?({name, _, ctx}) when is_atom(name) and is_atom(ctx), do: true
  defp data_value?({{:., _, [_, field]}, meta, []}) when is_atom(field), do: Keyword.get(meta, :no_parens, false)
  defp data_value?(_), do: false

  defp name_meta_args({{:., _, [mod, fun]}, meta, args}), do: {"#{Macro.to_string(mod)}.#{fun}", meta, args}
  defp name_meta_args({name, meta, args}), do: {to_string(name), meta, args}

  # String interpolation compiles to a hidden Kernel.to_string/1 call.
  defp call?({{:., _, [_, fun]}, meta, args}) when is_atom(fun) and is_list(args),
    do: not Keyword.get(meta, :no_parens, false) and not Keyword.has_key?(meta, :from_interpolation)

  defp call?({name, _, args}) when is_atom(name) and is_list(args),
    do: name not in @not_calls and not String.starts_with?(Atom.to_string(name), "sigil_")

  defp call?(_), do: false

  # --- defp-order -------------------------------------------------------------

  defp defp_order(ast, path) do
    {_, hits} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _, [_, [do: body]]} = node, acc -> {node, acc ++ order_hits(body, path)}
        node, acc -> {node, acc}
      end)

    hits
  end

  defp order_hits({:__block__, _, exprs}, path) do
    {_, hits} =
      Enum.reduce(exprs, {false, []}, fn
        {:defp, _, _}, {_seen, hits} -> {true, hits}
        {:defmacrop, _, _}, {_seen, hits} -> {true, hits}
        {kind, meta, [head | _]}, {true, hits} when kind in [:def, :defmacro] ->
          {true, hits ++ [{"defp-order", path, meta[:line], "public #{fun_name(head)} after a defp"}]}

        _, acc ->
          acc
      end)

    hits
  end

  defp order_hits(_single, _path), do: []

  defp fun_name({:when, _, [head | _]}), do: fun_name(head)
  defp fun_name({name, _, args}) when is_atom(name), do: "#{name}/#{length(List.wrap(args))}"
  defp fun_name(_), do: "function"

  # --- ecto-in-web ------------------------------------------------------------

  @ecto_in_web ~r/\b(Repo\.|Ecto\.Query|Ecto\.Changeset|%Ecto\.Changeset\{)/

  defp ecto_in_web(source, path) do
    if web_file?(path) do
      source
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.filter(fn {line, _} -> Regex.match?(@ecto_in_web, line) and not comment?(line) end)
      |> Enum.map(fn {line, n} -> {"ecto-in-web", path, n, String.trim(line)} end)
    else
      []
    end
  end

  defp web_file?(path), do: String.match?(path, ~r{(^|/)lib/[a-z_]+_web(/|\.ex$)})
  defp comment?(line), do: String.match?(line, ~r/^\s*#/)

  # --- inline-render --------------------------------------------------------------

  # LiveView markup belongs in a .html.heex file next to the module.
  defp inline_render(ast, path) do
    if String.match?(path, ~r{(^|/)lib/[a-z_]+_web/live/}) do
      {_, hits} =
        Macro.prewalk(ast, [], fn
          {:def, meta, [{:render, _, [_]} | _]} = node, acc ->
            {node, [{"inline-render", path, meta[:line], "render/1 instead of a .html.heex file"} | acc]}

          node, acc ->
            {node, acc}
        end)

      Enum.reverse(hits)
    else
      []
    end
  end

  # --- unaliased-module ---------------------------------------------------------

  # Route targets in the router are scope-relative (`UserLive.Settings`), not
  # modules you'd alias.
  defp unaliased_modules(ast, path) do
    {uses, _} = if Path.basename(path) == "router.ex", do: {[], nil}, else: collect(ast, [])

    uses
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(fn {_name, lines} -> length(lines) >= 2 end)
    |> Enum.map(fn {name, lines} ->
      {"unaliased-module", path, Enum.min(lines), "#{name} written out #{length(lines)} times"}
    end)
  end

  # Walks the AST collecting multi-part module names, skipping the module's
  # own name, alias/import/use/require targets and quote blocks.
  defp collect({:defmodule, _, [_name, body]}, acc), do: collect(body, acc)
  defp collect({kind, _, _}, acc) when kind in [:alias, :import, :use, :require, :quote], do: {acc, nil}

  defp collect({:__aliases__, meta, parts}, acc) when is_list(parts) do
    if length(parts) >= 2 and Enum.all?(parts, &is_atom/1),
      do: {[{Enum.join(parts, "."), meta[:line]} | acc], nil},
      else: {acc, nil}
  end

  defp collect({left, _, right}, acc) do
    {acc, _} = collect(left, acc)
    collect(right, acc)
  end

  defp collect(list, acc) when is_list(list),
    do: Enum.reduce(list, {acc, nil}, fn item, {acc, _} -> collect(item, acc) end)

  defp collect({left, right}, acc) do
    {acc, _} = collect(left, acc)
    collect(right, acc)
  end

  defp collect(_other, acc), do: {acc, nil}
end

RulesAudit.run(System.argv())
