using System.Text;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;
using Microsoft.CodeAnalysis.Text;

namespace Tallow.ManagedBuild;

/// <summary>
/// The editor's breakpoints (.tallow-csharp/breakpoints.txt: a file under src, a tab, and a line or a graph node's
/// "#id"). With any set, the game's files are compiled from copies with a stop before each statement (Tallow.Debugging
/// .Breakpoint), on its own line so that line numbers stay: those with a breakpoint ask whether it is on, the rest only
/// whether someone is stepping. Only the editor's build does this (--breakpoints).
/// </summary>
internal static class Breakpoints
{
    /// <summary>The copies to compile, by the file each stands for.</summary>
    public static Dictionary<string, string> Write(string project, string generated, Func<CSharpCompilation> compile)
    {
        var copies = new Dictionary<string, string>(StringComparer.Ordinal);
        string list = Path.Combine(project, ".tallow-csharp", "breakpoints.txt");
        if (!File.Exists(list))
            return copies;
        string source = Path.Combine(project, "src");
        var wanted = File.ReadAllLines(list).Select(line => line.Split('\t')).Where(parts => parts.Length == 2)
            .ToLookup(parts => parts[0], parts => parts[1]);
        if (!wanted.Any(file => File.Exists(Path.Combine(source, file.Key))))
            return copies;
        CSharpCompilation compilation = compile();
        string root = Path.GetFullPath(source) + Path.DirectorySeparatorChar;
        foreach (SyntaxTree tree in compilation.SyntaxTrees.Where(tree => tree.FilePath.StartsWith(root, StringComparison.Ordinal)))
        {
            string path = tree.FilePath, name = Path.GetRelativePath(source, path).Replace('\\', '/');
            SemanticModel model = compilation.GetSemanticModel(tree);
            // Files with errors are left as they are but for the breakpoints, so that the errors point to the right place.
            string? text = Errors(model) == 0 ? Instrument(model, name, wanted[name], true) : null;
            if (text != null)
            {
                SyntaxTree changed = CSharpSyntaxTree.ParseText(text, (CSharpParseOptions)tree.Options, path);
                if (Errors(compilation.ReplaceSyntaxTree(tree, changed).GetSemanticModel(changed)) > 0)
                {
                    Console.WriteLine($"{name}: stepping goes over this file.");
                    text = null;
                }
            }
            text ??= Instrument(model, name, wanted[name], false);
            if (text == null)
                continue;
            string copy = Path.Combine(generated, "Breakpoints", name);
            Directory.CreateDirectory(Path.GetDirectoryName(copy)!);
            if (!File.Exists(copy) || File.ReadAllText(copy) != text)
                File.WriteAllText(copy, text);
            copies[path] = copy;
        }
        return copies;
    }

    private static int Errors(SemanticModel model) =>
        model.GetDiagnostics().Count(problem => problem.Severity == DiagnosticSeverity.Error);

    /// <summary>The file with its stops in (steps: before every statement), or null when there is no place for any.</summary>
    private static string? Instrument(SemanticModel model, string name, IEnumerable<string> keys, bool steps)
    {
        SyntaxTree tree = model.SyntaxTree;
        string text = tree.GetText().ToString();
        // Text to put in, by place; what was asked for last goes first at one place.
        var inserts = new List<(int At, int Order, string Text)>();
        var places = new Dictionary<SyntaxNode, string?>();
        foreach (string key in keys.Distinct())
        {
            int line = key.StartsWith('#')
                ? Array.FindIndex(text.Split('\n'), row => row.TrimEnd().EndsWith("// " + key, StringComparison.Ordinal))
                : int.TryParse(key, out int number) ? number - 1 : -1;
            if (line < 0 || line >= tree.GetText().Lines.Count || Place(tree, line) is not { } place)
                continue;
            places.TryAdd(place, key);
        }
        if (steps)
        {
            // A graph goes from node to node: the lines marked with one.
            bool graph = File.Exists(Path.ChangeExtension(tree.FilePath, ".tgraph"));
            SourceText source = tree.GetText();
            foreach (SyntaxNode node in tree.GetRoot().DescendantNodes().Where(node => Code(node) || IsBody(node)))
                if (!graph || source.Lines.GetLineFromPosition(node.SpanStart).ToString().Contains("// #", StringComparison.Ordinal))
                    places.TryAdd(node, null);
        }
        foreach ((SyntaxNode place, string? key) in places.OrderBy(item => item.Key.SpanStart).ThenByDescending(item => item.Key.Span.Length))
        {
            string stop = Stop(model, place, name, key, tree.GetLineSpan(place.Span).StartLinePosition.Line + 1);
            if (place is StatementSyntax statement)
            {
                bool alone = statement.Parent is BlockSyntax or SwitchSectionSyntax or GlobalStatementSyntax;
                inserts.Add((statement.SpanStart, inserts.Count, alone ? stop : "{ " + stop));
                if (!alone)
                    inserts.Add((statement.Span.End, -inserts.Count, " }"));
            }
            else if (place is ArrowExpressionClauseSyntax arrow)
            {
                int end = arrow.Parent!.ChildTokens().LastOrDefault(token => token.IsKind(SyntaxKind.SemicolonToken)).Span.End;
                bool property = arrow.Parent is PropertyDeclarationSyntax or IndexerDeclarationSyntax;
                string open = "{ " + (property ? "get { " : "") + stop + (Returns(model, arrow) ? "return " : "");
                // "=> value;" becomes "{ stop; return value; }".
                if (inserts.Any(other => other.At == arrow.SpanStart))
                    continue;
                inserts.Add((arrow.SpanStart, inserts.Count, open + "/*"));
                inserts.Add((arrow.Expression.SpanStart, inserts.Count, "*/"));
                inserts.Add((end, -inserts.Count, property ? " } }" : " }"));
            }
        }
        if (inserts.Count == 0)
            return null;
        var result = new StringBuilder(text);
        foreach (var insert in inserts.OrderByDescending(insert => insert.At).ThenByDescending(insert => insert.Order))
            result.Insert(insert.At, insert.Text);
        return $"#pragma warning disable nullable\n#line 1 \"{tree.FilePath}\"\n{result}";
    }

    /// <summary>The statement (or "=> value" body) a stop on a line goes before.</summary>
    private static SyntaxNode? Place(SyntaxTree tree, int line)
    {
        int Start(SyntaxNode node) => tree.GetLineSpan(node.Span).StartLinePosition.Line;
        int End(SyntaxNode node) => tree.GetLineSpan(node.Span).EndLinePosition.Line;
        var nodes = tree.GetRoot().DescendantNodes().Where(node => node is StatementSyntax || IsBody(node)).ToArray();
        // One that begins there, else the innermost one it is in the middle of.
        if (nodes.FirstOrDefault(node => Code(node) && Start(node) == line) is { } begins)
            return begins;
        SyntaxNode? inside = nodes.LastOrDefault(node => Start(node) <= line && End(node) >= line);
        return inside is BlockSyntax block
            ? block.Statements.FirstOrDefault(statement => Code(statement) && Start(statement) > line)
            : inside != null && (Code(inside) || inside is ArrowExpressionClauseSyntax) ? inside : null;
    }

    private static bool Code(SyntaxNode node) =>
        node is StatementSyntax { Parent: not LabeledStatementSyntax } and not (BlockSyntax or LocalFunctionStatementSyntax or EmptyStatementSyntax);

    private static bool IsBody(SyntaxNode node) =>
        node is ArrowExpressionClauseSyntax { Expression: not (RefExpressionSyntax or ThrowExpressionSyntax) };

    private static bool Returns(SemanticModel model, ArrowExpressionClauseSyntax arrow)
    {
        ISymbol? symbol = model.GetDeclaredSymbol(arrow.Parent!);
        if (symbol is not IMethodSymbol method)
            return true;
        if (method.ReturnsVoid || method.MethodKind is MethodKind.Constructor or MethodKind.StaticConstructor or MethodKind.Destructor)
            return false;
        // "async Task F() => await G();" gives nothing back.
        return !(method.IsAsync && method.ReturnType is INamedTypeSymbol { IsGenericType: false });
    }

    private static string Stop(SemanticModel model, SyntaxNode place, string file, string? key, int line)
    {
        SyntaxNode flow = place is ArrowExpressionClauseSyntax arrow ? arrow.Expression : place;
        ISymbol? enclosing = model.GetEnclosingSymbol(flow.SpanStart);
        var assigned = (flow is ExpressionSyntax expression ? model.AnalyzeDataFlow(expression) : model.AnalyzeDataFlow((StatementSyntax)flow))
            is { Succeeded: true } data ? data.DefinitelyAssignedOnEntry : [];
        // The methods the place is in, from the innermost: a static one sees nothing of those around it.
        var methods = new List<IMethodSymbol>();
        for (ISymbol? at = enclosing; at is IMethodSymbol method; at = at.ContainingSymbol)
        {
            methods.Add(method);
            if (method.IsStatic)
                break;
        }
        var names = new List<string>();
        foreach (ISymbol symbol in model.LookupSymbols(flow.SpanStart))
        {
            (ITypeSymbol? type, RefKind kind) = symbol switch
            {
                ILocalSymbol { IsConst: false } local => (local.Type, local.RefKind),
                IParameterSymbol parameter => (parameter.Type, parameter.RefKind),
                _ => ((ITypeSymbol?)null, RefKind.None)
            };
            if (type == null || !assigned.Contains(symbol, SymbolEqualityComparer.Default) ||
                // Of a type that cannot be put in an object, or that only the real build knows.
                type.IsRefLikeType || type.TypeKind is TypeKind.Error or TypeKind.Pointer or TypeKind.FunctionPointer ||
                type is ITypeParameterSymbol { AllowsRefLikeType: true })
                continue;
            int depth = methods.FindIndex(method => SymbolEqualityComparer.Default.Equals(method, symbol.ContainingSymbol));
            if (depth < 0 || (depth > 0 && kind != RefKind.None))
                continue;
            names.Add(symbol.Name);
        }
        bool self = methods.Count > 0 && methods.TrueForAll(method => !method.IsStatic) &&
            enclosing?.ContainingType is { IsRefLikeType: false } owner && (owner.IsReferenceType || methods.Count == 1);
        const string stops = "global::Tallow.Debugging.Breakpoint";
        string on = key == null ? "" : $" || {stops}.On({Literal(file)}, {Literal(key)})";
        return $"if ({stops}.Stepping && {stops}.StepsHere(){on}) {stops}.Hit({Literal(file)}, {line}, {(self ? "this" : "null")}, " +
            $"new string[] {{ {string.Join(", ", names.Select(Literal))} }}, new object[] {{ {string.Join(", ", names.Select(local => "@" + local))} }}); ";
    }

    private static string Literal(string text) => SymbolDisplay.FormatLiteral(text, true);
}
