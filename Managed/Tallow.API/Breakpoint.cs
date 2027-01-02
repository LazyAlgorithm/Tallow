using System.Collections;
using System.ComponentModel;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;

namespace Tallow.Debugging;

/// <summary>What the editor's build puts before a line with a breakpoint. Not for games to call: use the margin of the
/// Scripts window, or F9.</summary>
[EditorBrowsable(EditorBrowsableState.Never)]
public static class Breakpoint
{
    private const string EditorOnly = "Only the editor's build calls it; exported games never do.";
    private const int MaxRows = 2000, MaxItems = 20;

    /// <summary>Whether the editor wants to stop there now.</summary>
    public static bool On(string file, string key) => !_reading && CSharpBreakpoints.Wanted(file, key);

    /// <summary>Someone is stepping: a field, as every statement asks.</summary>
    public static bool Stepping;

    private enum Step { None, Over, Into, Out }

    // Values are being read for the editor: the properties asked for them do not stop.
    private static bool _reading;
    private static Step _step;
    private static int _thread, _depth;
    private static long _frame;
    private static MethodBase? _method;

    /// <summary>Whether the step being made ends at the statement that asks.</summary>
    [RequiresUnreferencedCode(EditorOnly)]
    public static bool StepsHere()
    {
        if (_reading || Environment.CurrentManagedThreadId != _thread)
            return false;
        // Out of the script, back in the engine: play goes on.
        if (Time.FrameCount != _frame)
            return Stepping = false;
        var stack = new StackTrace(1, false);
        return _step == Step.Into || stack.FrameCount < _depth ||
            (_step == Step.Over && stack.FrameCount == _depth && stack.GetFrame(0)?.GetMethod() == _method);
    }

    /// <summary>Stops there, with the values shown in the editor, until it continues.</summary>
    [RequiresUnreferencedCode(EditorOnly)]
    public static void Hit(string file, int line, object? self, string[] names, object?[] values)
    {
        Stepping = false;
        _reading = true;
        var rows = new StringBuilder();
        int count = 0;
        for (int i = 0; i < names.Length; i++)
            Add(rows, ref count, names[i], values[i], 1);
        if (self != null)
            Add(rows, ref count, "this", self, 2);
        foreach (StackFrame frame in new StackTrace(1, true).GetFrames())
            if (frame.GetFileName() is { } source && frame.GetMethod() is { } method && source.EndsWith(".cs", StringComparison.Ordinal) &&
                
                method.DeclaringType is { } owner && owner.Assembly != typeof(Breakpoint).Assembly && owner.Namespace != "Tallow.ManagedRuntime")
                rows.Append("\x01").Append(Clean($"{method.DeclaringType?.Name}.{method.Name}")).Append('\t')
                    .Append(Path.GetFileName(source)).Append(':').Append(frame.GetFileLineNumber()).Append('\n');
        _reading = false;
        _step = (Step)CSharpBreakpoints.Stop(file, line, rows.ToString());
        if (_step == Step.None)
            return;
        var stack = new StackTrace(1, false);
        (_thread, _frame, _depth, _method) = (Environment.CurrentManagedThreadId, Time.FrameCount, stack.FrameCount, stack.GetFrame(0)?.GetMethod());
        Stepping = true;
    }

    [RequiresUnreferencedCode(EditorOnly)]
    private static void Add(StringBuilder rows, ref int count, string path, object? value, int depth)
    {
        if (count++ >= MaxRows)
            return;
        rows.Append(path).Append('\t').Append(Clean(Text(value))).Append('\n');
        if (value == null || depth == 0 || value is string || value.GetType() is { IsPrimitive: true } or { IsEnum: true } || value is Delegate or Type or decimal)
            return;
        if (value is ICollection items)
        {
            int index = 0;
            foreach (object? item in items)
            {
                if (index >= MaxItems)
                    break;
                Add(rows, ref count, $"{path}[{index++}]", item, depth - 1);
            }
            return;
        }
        var seen = new HashSet<string>(StringComparer.Ordinal);
        const BindingFlags own = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly;
        for (Type? type = value.GetType(); type != null && type != typeof(object) && type != typeof(ValueType); type = type.BaseType)
        {
            // Of the engine's own types, what a game can see.
            bool inside = type.Assembly != typeof(Breakpoint).Assembly;
            foreach (FieldInfo field in type.GetFields(own))
                if ((inside || field.IsPublic) && !field.Name.Contains('<') && !field.FieldType.IsPointer && seen.Add(field.Name))
                    Add(rows, ref count, $"{path}.{field.Name}", Read(() => field.GetValue(value)), depth - 1);
            foreach (PropertyInfo property in type.GetProperties(own))
                if (property.GetMethod is { } get && (inside || get.IsPublic) && property.GetIndexParameters().Length == 0 &&
                    !property.PropertyType.IsByRef && !property.PropertyType.IsByRefLike && !property.PropertyType.IsPointer && seen.Add(property.Name))
                    Add(rows, ref count, $"{path}.{property.Name}", Read(() => property.GetValue(value)), depth - 1);
        }
    }

    private sealed record Problem(string Message)
    {
        public override string ToString() => Message;
    }

    private static object? Read(Func<object?> read)
    {
        try
        {
            return read();
        }
        catch (Exception exception)
        {
            return new Problem($"({(exception as TargetInvocationException)?.InnerException?.Message ?? exception.Message})");
        }
    }

    private static string Text(object? value)
    {
        try
        {
            return value switch
            {
                null => "null",
                string text => $"\"{text}\"",
                bool flag => flag ? "true" : "false",
                ICollection items => $"{Name(value.GetType())}, {items.Count} items",
                IFormattable number => number.ToString(null, CultureInfo.InvariantCulture),
                _ => value.ToString() is { } shown && shown != value.GetType().ToString() ? shown : Name(value.GetType())
            };
        }
        catch (Exception exception)
        {
            return $"({exception.Message})";
        }
    }

    private static string Name(Type type) => type.IsGenericType
        ? $"{type.Name.Split('`')[0]}<{string.Join(", ", type.GetGenericArguments().Select(Name))}>" : type.Name;

    /// <summary>On one line, and not endless.</summary>
    private static string Clean(string text)
    {
        if (text.Length > 300)
            text = text[..300] + "...";
        return text.Replace("\r", "").Replace("\n", "\\n").Replace("\t", "    ").Replace("\x01", "");
    }
}
