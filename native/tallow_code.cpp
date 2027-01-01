// Script editor widget for the Tallow editor: a thin C interface over ImGuiColorTextEdit
// (syntax colouring, bracket matching, line folding, find/replace, multi-cursor, undo/redo,
// identifier completion) styled after Visual Studio's dark theme.

#include "imgui.h"
#include "TextEditor.h"
#include "extras/TrieAutoComplete.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <string>
#include <unordered_map>
#include <vector>

#define TN_API extern "C"

namespace
{
	struct Document
	{
		TextEditor editor;
		TrieAutoComplete completion;
		std::string text;
		size_t savedUndoIndex = 0;
		size_t lastUndoIndex = 0;
		bool markup = false;
		// Which of the editor's code colour sets this document was last given (tn_code_set_palette).
		int paletteVersion = 0;
		int semanticRequest = 0;
		int semanticCursor = 0;
		std::string semanticHint;
		int stoppedLine = -1;
		int hintCursor = -1;
		std::string hintSource;
		std::string signature;
		int signatureCursor = -1;
		// Double-buffer to force recoloring when compiler-discovered
		// types change; TextEdit tracks language definition by pointer.
		TextEditor::Language csharpLanguages[2];
		int csharpLanguageSlot = 0;
		bool isCSharp = false;
		bool semanticNavigation = false;
		std::string semanticTypes;
		size_t semanticUndoIndex = 0;
		std::vector<std::string> cachedCompletions;
		std::string completionBefore, completionAfter, completionPrefix;
		int completionStart = 0;
		// The service sent its first items only (completion-more): narrowing must ask again.
		bool completionTruncated = false;
		std::string selectedName;
		int selectedEnd = -1;
		size_t selectedUndoIndex = 0;
		bool referencePending = false;
		double selectionChangedAt = 0;
	};

	// The code colours every document uses, set by the editor's theme (tn_code_set_palette); version 0 is the
	// built-in Visual Studio dark set.
	TextEditor::Palette s_palette;
	int s_paletteVersion = 0;

	// What the editor knows about the engine's and the project's code. The editor (ApiIndex.bf) fills it by reading
	// the source files themselves, so new engine features and the game's own scripts show up without anyone
	// maintaining a list here.
	struct ApiType
	{
		std::string base;
		std::vector<std::string> members;
	};
	std::unordered_map<std::string, ApiType> apiTypes;
	std::vector<std::string> apiWords;      // every type and member name, sorted, for completion away from a dot
	std::unordered_map<std::string, ApiType> apiPending;

	TextEditor::Language& BeefLanguageMutable()
	{
		// Beef is close to C# lexically; start from that definition and add what differs.
		static TextEditor::Language language = *TextEditor::Language::Cs();
		static bool ready = false;
		if (!ready)
		{
			language.name = "Beef";
			for (const char* word : { "let", "var", "scope", "defer", "mut", "append", "extension", "mixin", "where", "function", "delegate",
				"typealias", "comptype", "decltype", "rettype", "nullable", "repeat", "fallthrough", "when", "not", "alloctype",
				"concrete", "implicit", "explicit", "opaque", "offsetof", "strideof", "alignof", "isconst", "nameof", "Self" })
			{
				language.keywords.insert(word);
			}
			for (const char* word : { "int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64", "char8", "char16", "char32",
				"String", "StringView", "List", "Dictionary", "Span", "Result", "Vector2", "Vector3", "Vector4", "Quaternion", "Matrix4",
				"Color", "Component", "GameObject", "Transform", "Scene", "Time", "Input", "Mathf", "Log", "Rigidbody", "MeshRenderer",
				"Camera", "Light", "VoxelTerrain", "VoxelObject", "ParticleSystem", "NetworkBehaviour", "NetworkIdentity", "NetInput",
				"GUI", "Prefab", "KeyCode", "RaycastHit", "Bounds", "Ray",
                "ShowInInspector", "HideInInspector", "NonSerialized", "Range", "GraphNode", "GraphLibrary",
                "NavigationSurface", "NavigationAgent" })
			{
				language.declarations.insert(word);
			}
			ready = true;
		}
		return language;
	}

	const TextEditor::Language* BeefLanguage() { return &BeefLanguageMutable(); }

	// C# numeric literals, including the type suffixes (1f, 2.5d, 3m, 4UL),
	// digit separators, exponents, hexadecimal and binary forms. TextEdit's
	// bundled C# number pattern stops before the suffix, which left the "f"
	// of "1f" in the default text color.
	TextEditor::Iterator CSharpNumber(TextEditor::Iterator start, TextEditor::Iterator end)
	{
		auto digit = [](ImWchar c) { return c >= '0' && c <= '9'; };
		auto hex = [&](ImWchar c) { return digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); };
		auto lower = [](ImWchar c) { return (c >= 'A' && c <= 'Z') ? static_cast<ImWchar>(c + 32) : c; };
		auto integerSuffix = [&](TextEditor::Iterator i) {
			// u, l, ul or lu in any letter case.
			if (i != end && lower(*i) == 'u') { ++i; if (i != end && lower(*i) == 'l') ++i; }
			else if (i != end && lower(*i) == 'l') { ++i; if (i != end && lower(*i) == 'u') ++i; }
			return i;
		};
		auto i = start;
		if (i == end)
			return start;
		if (*i == '0')
		{
			auto next = i; ++next;
			if (next != end && (lower(*next) == 'x' || lower(*next) == 'b'))
			{
				const bool isHex = lower(*next) == 'x';
				auto body = next; ++body;
				auto j = body;
				while (j != end && (*j == '_' || (isHex ? hex(*j) : (*j == '0' || *j == '1')))) ++j;
				if (j != body)
					return integerSuffix(j);
			}
		}
		bool digits = false;
		while (i != end && (digit(*i) || (digits && *i == '_'))) { digits = true; ++i; }
		bool real = false;
		if (i != end && *i == '.')
		{
			// "1.ToString()" and "list.Count" are member access, not a fraction.
			auto fraction = i; ++fraction;
			if (fraction != end && digit(*fraction))
			{
				i = fraction;
				while (i != end && (digit(*i) || *i == '_')) ++i;
				digits = true;
				real = true;
			}
		}
		if (!digits)
			return start;
		if (i != end && lower(*i) == 'e')
		{
			auto exponent = i; ++exponent;
			if (exponent != end && (*exponent == '+' || *exponent == '-')) ++exponent;
			if (exponent != end && digit(*exponent))
			{
				i = exponent;
				while (i != end && (digit(*i) || *i == '_')) ++i;
				real = true;
			}
		}
		if (i != end && (lower(*i) == 'f' || lower(*i) == 'd' || lower(*i) == 'm'))
			return ++i;
		return real ? i : integerSuffix(i);
	}

	const TextEditor::Language* CSharpLanguage()
	{
		// Keep C# independent of Beef's lexical index. The authoritative
		// methods, inherited members and symbols come from Roslyn; this only
		// supplies immediate local syntax colors while Roslyn is resolving.
		static TextEditor::Language language = *TextEditor::Language::Cs();
		static bool ready = false;
		if (!ready)
		{
			language.name = "C#";
			language.getNumber = CSharpNumber;
			for (const char* word : {
				"record", "required", "init", "file", "global", "scoped", "field",
				"with", "when", "and", "or", "not", "is", "nameof", "nint", "nuint",
				"unmanaged", "notnull", "allows", "extension", "partial", "async",
				"await", "var", "dynamic", "yield", "where", "from", "select",
				"join", "group", "into", "let", "orderby", "ascending", "descending",
				"equals", "on", "by", "ref", "readonly", "stackalloc", "params",
				"unsafe", "checked", "unchecked", "lock", "operator", "explicit",
				"implicit", "interface", "delegate", "namespace", "base", "this",
				"override", "virtual", "abstract", "sealed", "internal", "public",
				"protected", "private", "static", "using", "get", "set", "add",
				"remove", "event", "switch", "case", "default", "true", "false",
				"null", "new", "sizeof", "typeof", "foreach", "try", "catch",
				"finally", "throw", "return", "struct", "class", "enum" })
				language.keywords.insert(word);
			for (const char* word : {
				"Script", "Component", "Sync", "Range", "GameObject", "Transform",
				"Engine", "TickInput", "InputButton", "IEngineBridge", "Vector2",
				"Vector3", "Vector4", "Quaternion", "Matrix3x2", "Matrix4x4",
				"Plane", "MathF", "Math", "Task", "Span", "ReadOnlySpan",
				"CancellationToken", "IEnumerable", "List", "Dictionary",
				"HashSet", "Nullable", "Action", "Func", "Console" })
				language.declarations.insert(word);
			ready = true;
		}
		return &language;
	}

	bool IsWordChar(char c) { return isalnum((unsigned char)c) || c == '_'; }

	// Each typed letter continues the current word of the name or starts a later one (CamelCase, after '_' or
	// a digit); the first must start the name. Matches the language service (RoslynCompletion.Humps).
	bool Humps(const std::string& typed, size_t t, std::string_view name, size_t c)
	{
		if (t == typed.size()) return true;
		for (size_t j = c; j < name.size(); j++)
		{
			const unsigned char ch = name[j], previous = j ? name[j - 1] : 0;
			const bool start = j == 0 || (std::isupper(ch) && !std::isupper(previous)) || !std::isalnum(previous) ||
				(bool)std::isdigit(previous) != (bool)std::isdigit(ch);
			if ((start || (j == c && t > 0)) && std::toupper(ch) == std::toupper((unsigned char)typed[t]) &&
				Humps(typed, t + 1, name, j + 1))
				return true;
			if (t == 0) return false;
		}
		return false;
	}

	// -1: no match; 0 exact-case prefix; 1 prefix ignoring case; 2 CamelCase humps ("gc" -> GetComponent).
	int CompletionMatch(const std::string& suggestion, const std::string& typed)
	{
		std::string_view name(suggestion);
		name = name.substr(0, name.find('\x1F'));
		if (typed.empty() || name.compare(0, typed.size(), typed) == 0) return 0;
		if (name.size() >= typed.size() && std::equal(typed.begin(), typed.end(), name.begin(),
			[](char a, char b) { return std::tolower((unsigned char)a) == std::tolower((unsigned char)b); }))
			return 1;
		return Humps(typed, 0, name, 0) ? 2 : -1;
	}

	// The items matching what is typed, best match kind first, otherwise in the service's order.
	// Whether C# source that ends here ends in the code between an interpolated string's braces: $"{here}", also in
	// verbatim ($@"") and raw ($$"""{{here}}""") strings and in strings inside the braces of others.
	bool EndsInInterpolation(const std::string& text)
	{
		struct Literal { size_t dollars, quotes; bool verbatim; int depth, parens; };
		std::vector<Literal> open;      // the strings around this place, the innermost last
		bool inText = false;            // in the last one's own text, not in its braces
		const size_t size = text.size();
		auto run = [&](size_t at, char c) { size_t n = 0; while (at + n < size && text[at + n] == c) n++; return n; };
		size_t i = 0;
		while (i < size)
		{
			const char c = text[i];
			if (inText)
			{
				const Literal& string = open.back();
				const bool raw = string.quotes >= 3;
				if (c == '"')
				{
					const size_t quotes = run(i, '"');
					if (string.verbatim && !raw && quotes >= 2) { i += 2; continue; }
					if (raw && quotes < string.quotes) { i += quotes; continue; }
					i += raw ? quotes : 1;
					open.pop_back();
					inText = false;
				}
				else if (c == '\\' && !raw && !string.verbatim) i += 2;
				else if (c == '\n' && !raw && !string.verbatim) { open.pop_back(); inText = false; i++; } // not closed
				else if (c == '{' && string.dollars > 0)
				{
					const size_t braces = run(i, '{');
					i += braces;
					// In a raw string as many braces as it has dollars begin code; in the others two are one brace.
					if (raw ? braces >= string.dollars : braces % 2 == 1) inText = false;
				}
				else i++;
				continue;
			}
			if (c == '/' && i + 1 < size && (text[i + 1] == '/' || text[i + 1] == '*'))
			{
				const bool line = text[i + 1] == '/';
				const size_t end = text.find(line ? "\n" : "*/", i + 2);
				if (end == std::string::npos) return false;
				i = end + (line ? 1 : 2);
				continue;
			}
			if (c == '\'')
			{
				size_t end = i + 1;
				while (end < size && text[end] != '\'' && text[end] != '\n') end += text[end] == '\\' ? 2 : 1;
				if (end >= size) return false;
				i = end + 1;
				continue;
			}
			if (c == '$' || c == '@' || c == '"')
			{
				size_t at = i, dollars = 0;
				bool verbatim = false;
				for (; at < size && (text[at] == '$' || text[at] == '@'); at++)
				{
					if (text[at] == '$') dollars++;
					else verbatim = true;
				}
				const size_t quotes = run(at, '"');
				if (quotes == 0) { i = at; continue; }
				if (quotes == 2) { i = at + 2; continue; } // empty
				const bool raw = quotes >= 3 && !verbatim;
				open.push_back({ dollars, raw ? quotes : 1, verbatim, 0, 0 });
				inText = true;
				i = at + (raw ? quotes : 1);
				continue;
			}
			if (!open.empty())
			{
				Literal& string = open.back();
				if (c == '{') string.depth++;
				else if (c == '(' || c == '[') string.parens++;
				else if (c == ')' || c == ']') string.parens--;
				else if (c == '}' && string.depth > 0) string.depth--;
				else if (c == '}')
				{
					inText = true;
					string.parens = 0;
					i += string.quotes >= 3 ? string.dollars : 1;
					continue;
				}
				else if (c == ':' && i + 1 < size && text[i + 1] == ':') i++;
				else if (c == ':' && string.depth == 0 && string.parens <= 0)
				{
					// A format, up to the closing brace.
					i = text.find('}', i);
					if (i == std::string::npos) return false;
					continue;
				}
			}
			i++;
		}
		return !inText && !open.empty();
	}

	std::vector<std::string> NarrowCompletions(const std::vector<std::string>& items, const std::string& typed)
	{
		std::vector<std::string> ranked[3];
		for (const auto& item : items)
		{
			const int rank = CompletionMatch(item, typed);
			if (rank >= 0) ranked[rank].push_back(item);
		}
		for (int i = 1; i < 3; i++) ranked[0].insert(ranked[0].end(), ranked[i].begin(), ranked[i].end());
		return ranked[0];
	}

	bool StartsWithNoCase(const std::string& word, const std::string& prefix)
	{
		if (prefix.size() > word.size()) return false;
		for (size_t i = 0; i < prefix.size(); i++)
			if (tolower((unsigned char)word[i]) != tolower((unsigned char)prefix[i])) return false;
		return true;
	}

	bool ContainsNoCase(const std::string& word, const std::string& part)
	{
		if (part.empty()) return true;
		for (size_t i = 0; i + part.size() <= word.size(); i++)
		{
			size_t k = 0;
			while (k < part.size() && tolower((unsigned char)word[i + k]) == tolower((unsigned char)part[k])) k++;
			if (k == part.size()) return true;
		}
		return false;
	}

	// Names starting with what was typed come first, then names that merely contain it.
	void Offer(std::vector<std::string>& out, const std::vector<std::string>& names, const std::string& term, size_t limit)
	{
		for (const auto& name : names)
			if (out.size() < limit && StartsWithNoCase(name, term) && std::find(out.begin(), out.end(), name) == out.end()) out.push_back(name);
		if (term.size() < 2) return;
		for (const auto& name : names)
			if (out.size() < limit && !StartsWithNoCase(name, term) && ContainsNoCase(name, term) && std::find(out.begin(), out.end(), name) == out.end()) out.push_back(name);
	}

	// A type's members followed by those of the types it is built on.
	void MembersOf(const std::string& type, std::vector<std::string>& out)
	{
		std::string current = type;
		for (int depth = 0; depth < 8 && !current.empty(); depth++)
		{
			auto found = apiTypes.find(current);
			if (found == apiTypes.end()) break;
			out.insert(out.end(), found->second.members.begin(), found->second.members.end());
			current = found->second.base;
		}
		std::sort(out.begin(), out.end());
		out.erase(std::unique(out.begin(), out.end()), out.end());
	}

	// Works out what type a variable is from how the script declares or assigns it:
	// "AudioSource radio", "let radio = GetComponent<AudioSource>()", "radio = new AudioSource()".
	std::string TypeOfVariable(const std::string& text, const std::string& name)
	{
		size_t at = 0;
		while ((at = text.find(name, at)) != std::string::npos)
		{
			const size_t end = at + name.size();
			const bool whole = (at == 0 || !IsWordChar(text[at - 1])) && (end >= text.size() || !IsWordChar(text[end]));
			if (whole)
			{
				// The word before it: a declaration names the type there.
				size_t k = at;
				while (k > 0 && (text[k - 1] == ' ' || text[k - 1] == '\t')) k--;
				size_t typeEnd = k;
				if (typeEnd > 0 && (text[typeEnd - 1] == '?' || text[typeEnd - 1] == '*')) typeEnd--;
				size_t typeStart = typeEnd;
				while (typeStart > 0 && IsWordChar(text[typeStart - 1])) typeStart--;
				if (typeEnd > typeStart && typeEnd < at)
				{
					const std::string before = text.substr(typeStart, typeEnd - typeStart);
					if (apiTypes.count(before)) return before;
				}
				// What it is assigned from: the first known type named on the rest of the line.
				size_t a = end;
				while (a < text.size() && (text[a] == ' ' || text[a] == '\t')) a++;
				if (a < text.size() && text[a] == '=' && a + 1 < text.size() && text[a + 1] != '=')
				{
					size_t lineEnd = text.find('\n', a);
					if (lineEnd == std::string::npos) lineEnd = text.size();
					size_t w = a + 1;
					while (w < lineEnd)
					{
						if (IsWordChar(text[w]) && !IsWordChar(text[w - 1]))
						{
							size_t e = w;
							while (e < lineEnd && IsWordChar(text[e])) e++;
							const std::string word = text.substr(w, e - w);
							if (apiTypes.count(word)) return word;
							w = e;
						}
						else w++;
					}
				}
			}
			at = end;
		}
		return "";
	}

	void CompleteBeef(TextEditor* editor, TextEditor::AutoCompleteState& state)
	{
		state.suggestions.clear();
		const std::string line = editor->GetLineText(state.searchTermStart.line);
		size_t start = std::min(state.searchTermStart.index, line.size());
		const std::string& term = state.searchTerm;
		if (start > 0 && line[start - 1] == '.')
		{
			// After a dot: the members of whatever is on the left.
			size_t end = start - 1;
			if (end > 0 && line[end - 1] == '?') end--;
			size_t begin = end;
			while (begin > 0 && IsWordChar(line[begin - 1])) begin--;
			const std::string owner = line.substr(begin, end - begin);
			if (!owner.empty() && isdigit((unsigned char)owner[0])) return;   // a number such as 1.5
			std::vector<std::string> members;
			if (apiTypes.count(owner))
				MembersOf(owner, members);
			else if (!owner.empty())
			{
				std::string type = TypeOfVariable(editor->GetText(), owner);
				// Things every component has without declaring them.
				if (type.empty() && owner == "Transform") type = "Transform";
				if (type.empty() && owner == "GameObject") type = "GameObject";
				if (type.empty() && owner == "Scene") type = "Scene";
				if (!type.empty()) MembersOf(type, members);
			}
			if (!members.empty())
			{
				Offer(state.suggestions, members, term, 200);
				return;
			}
			// Unknown owner: any member name that fits what has been typed so far.
			if (!term.empty()) Offer(state.suggestions, apiWords, term, 30);
			return;
		}
		if (term.empty()) return;
		std::vector<std::string> words;
		if (state.language != nullptr)
			for (const auto& word : state.language->keywords) words.push_back(word);
		editor->IterateIdentifiers([&](const std::string& identifier) { words.push_back(identifier); });
		words.insert(words.end(), apiWords.begin(), apiWords.end());
		std::sort(words.begin(), words.end());
		words.erase(std::unique(words.begin(), words.end()), words.end());
		// The word being typed is itself an identifier in the document; do not offer it back.
		words.erase(std::remove(words.begin(), words.end(), term), words.end());
		Offer(state.suggestions, words, term, 30);
	}

	// The markup used by UI documents: tags are keywords, attribute names are declarations.
	const TextEditor::Language* MarkupLanguage()
	{
		static TextEditor::Language language = *TextEditor::Language::Cs();
		static bool ready = false;
		if (!ready)
		{
			language.name = "HTML";
			language.preprocess = 0;
			language.singleLineComment = "";
			language.singleLineCommentAlt = "";
			language.commentStart = "<!--";
			language.commentEnd = "-->";
			language.hasSingleQuotedStrings = true;
			language.hasDoubleQuotedStrings = true;
			// Markup folds on its tags: any element that closes on a later line can be collapsed
			// (see tools/patch_textedit.py, which adds this to the editor widget).
			language.tagBlocks = true;
			language.keywords = { "panel", "text", "button", "image", "input", "bar", "style" };
			language.declarations = { "id", "class", "onclick", "onload", "bind", "src" };
			language.identifiers.clear();
			ready = true;
		}
		return &language;
	}

	// Stylesheets: property words are keywords, common values are declarations, element names are known identifiers.
	const TextEditor::Language* StyleLanguage()
	{
		static TextEditor::Language language = *TextEditor::Language::Cs();
		static bool ready = false;
		if (!ready)
		{
			language.name = "CSS";
			language.preprocess = 0;
			language.singleLineComment = "";
			language.singleLineCommentAlt = "";
			language.commentStart = "/*";
			language.commentEnd = "*/";
			language.hasSingleQuotedStrings = true;
			language.hasDoubleQuotedStrings = true;
			language.keywords = { "width", "height", "padding", "margin", "gap", "flex", "direction", "grow", "align", "items", "justify",
				"content", "background", "color", "font", "size", "border", "radius", "position", "left", "top", "right", "bottom", "display" };
			language.declarations = { "row", "column", "center", "start", "end", "stretch", "absolute", "none", "space", "between", "auto",
				"transparent", "white", "black", "red", "green", "blue", "yellow", "gray", "grey", "rgba", "rgb" };
			language.identifiers = { "panel", "text", "button", "image", "input", "bar" };
			ready = true;
		}
		return &language;
	}

	// Shader files: GLSL, plus the words a .tshader or .tcompute file adds and the names the engine provides.
	const TextEditor::Language* ShaderLanguage()
	{
		static TextEditor::Language language = *TextEditor::Language::Glsl();
		static bool ready = false;
		if (!ready)
		{
			language.name = "Shader";
			for (const char* word : { "property", "surface", "vertex", "compute", "precision", "high", "color", "vector", "texture" })
				language.keywords.insert(word);
			for (const char* word : { "albedo", "alpha", "metallic", "roughness", "emissive", "uv", "worldPosition", "worldNormal", "vertexColor", "time", "position", "normal",
				"mainTexture", "texture1", "texture2", "result", "pixel", "size", "previous", "texture2D", "texture2DLod", "vec2_splat", "vec3_splat", "vec4_splat", "mul" })
				language.identifiers.insert(word);
			ready = true;
		}
		return &language;
	}

	const TextEditor::Palette& VisualStudioDark()
	{
		static TextEditor::Palette palette = TextEditor::GetDarkPalette();
		static bool ready = false;
		if (!ready)
		{
			auto set = [&](TextEditor::Color color, int r, int g, int b, int a = 255) { palette[(size_t)color] = IM_COL32(r, g, b, a); };
			set(TextEditor::Color::text, 212, 212, 212);
			set(TextEditor::Color::keyword, 86, 156, 214);
			set(TextEditor::Color::declaration, 78, 201, 176);
			set(TextEditor::Color::number, 181, 206, 168);
			set(TextEditor::Color::string, 206, 145, 120);
			set(TextEditor::Color::punctuation, 212, 212, 212);
			set(TextEditor::Color::preprocessor, 197, 134, 192);
			set(TextEditor::Color::identifier, 156, 220, 254);
			set(TextEditor::Color::knownIdentifier, 220, 220, 170);
			set(TextEditor::Color::comment, 106, 153, 85);
			set(TextEditor::Color::background, 30, 30, 30);
			set(TextEditor::Color::cursor, 174, 175, 173);
			set(TextEditor::Color::selection, 38, 79, 120);
			set(TextEditor::Color::whitespace, 64, 64, 64);
			set(TextEditor::Color::matchingBracketBackground, 62, 62, 66);
			set(TextEditor::Color::matchingBracketActive, 255, 215, 0);
			set(TextEditor::Color::matchingBracketLevel1, 255, 215, 0);
			set(TextEditor::Color::matchingBracketLevel2, 218, 112, 214);
			set(TextEditor::Color::matchingBracketLevel3, 23, 159, 255);
			set(TextEditor::Color::matchingBracketError, 244, 71, 71);
			set(TextEditor::Color::lineNumber, 133, 133, 133);
			set(TextEditor::Color::currentLineNumber, 198, 198, 198);
			set(TextEditor::Color::currentLineHighlight, 42, 42, 44);
			set(TextEditor::Color::currentLineHighlightBorder, 54, 54, 58);
			set(TextEditor::Color::semanticMethod, 220, 220, 170);
			set(TextEditor::Color::semanticMember, 156, 220, 254);
			set(TextEditor::Color::semanticVariable, 204, 213, 218);
			set(TextEditor::Color::semanticNamespace, 78, 201, 176);
			set(TextEditor::Color::semanticConstant, 79, 193, 255);
			set(TextEditor::Color::semanticTypeParameter, 78, 201, 176);
			set(TextEditor::Color::semanticParameter, 191, 159, 206);
			set(TextEditor::Color::semanticPrivateMember, 97, 166, 220);
			set(TextEditor::Color::semanticStaticMember, 176, 209, 185);
			set(TextEditor::Color::semanticPrivateStaticMember, 157, 154, 165);
			ready = true;
		}
		return palette;
	}

}

TN_API void tn_imgui_push_mono_font();

// The colours of every code editor: TextEditor::Color::count colours (text, keyword, ... currentLineHighlightBorder,
// in that order) as 0xAABBGGRR, from the editor's theme (EditorTheme.CodeColors).
TN_API void tn_code_set_palette(const uint32_t* colors, int count)
{
	if (count != (int)TextEditor::Color::count) return;
	for (int i = 0; i < count; i++) s_palette[i] = colors[i];
	s_paletteVersion++;
}

// The colours last set (for the editor's tests): false when none were.
TN_API bool tn_code_get_palette(uint32_t* colors, int count)
{
	if (count != (int)TextEditor::Color::count || s_paletteVersion == 0) return false;
	for (int i = 0; i < count; i++) colors[i] = s_palette[i];
	return true;
}

// Markup convenience: typing the '>' that ends an opening tag writes the matching closing tag
// after the cursor, so "<panel>" becomes "<panel>|</panel>".
static void CloseTypedTag(Document* document)
{
	TextEditor& editor = document->editor;
	const size_t undoIndex = editor.GetUndoIndex();
	const bool typed = undoIndex > document->lastUndoIndex;
	document->lastUndoIndex = undoIndex;
	if (!typed) return;

	const TextEditor::DocPos cursor = editor.GetMainCursorPosition();
	const std::string line = editor.GetLineText(cursor.line);
	if (cursor.index == 0 || cursor.index > line.size() || line[cursor.index - 1] != '>') return;
	const size_t open = line.rfind('<', cursor.index - 1);
	if (open == std::string::npos) return;
	const std::string tag = line.substr(open + 1, cursor.index - open - 2);
	// Closing tags, comments, self-closed tags and tags broken by an earlier '>' are left alone.
	if (tag.empty() || tag[0] == '/' || tag[0] == '!' || tag.back() == '/' || tag.find('>') != std::string::npos) return;
	size_t nameEnd = 0;
	while (nameEnd < tag.size() && (isalnum((unsigned char)tag[nameEnd]) || tag[nameEnd] == '-' || tag[nameEnd] == '_')) nameEnd++;
	if (nameEnd == 0) return;
	const std::string name = tag.substr(0, nameEnd);
	// Elements that never have content are written without a closing tag.
	if (name == "input" || name == "bar" || name == "image") return;
	const std::string closer = "</" + name + ">";
	if (line.compare(cursor.index, closer.size(), closer) == 0) return;
	editor.ReplaceSectionText(cursor, cursor, closer);
	editor.SetCursor(cursor);
	document->lastUndoIndex = editor.GetUndoIndex();
}

// language: 0 generated graph source, 1 UI markup, 2 stylesheet, 3 shaders, 4 C# gameplay, 5 assembly definition JSON
TN_API void* tn_code_create(const char* text, int language)
{
	Document* document = new Document();
	TextEditor& editor = document->editor;
	if (language == 4)
	{
		document->isCSharp = true;
		document->csharpLanguages[0] = *CSharpLanguage();
		editor.SetLanguage(&document->csharpLanguages[0]);
	}
	else
		editor.SetLanguage(language == 1 ? MarkupLanguage() : (language == 2 ? StyleLanguage() : (language == 3 ? ShaderLanguage() : (language == 5 ? TextEditor::Language::Json() : BeefLanguage()))));
	document->markup = language == 1;
	editor.SetPalette(VisualStudioDark());
	editor.SetTabSize(4);
	editor.SetInsertSpacesOnTabs(false);
	editor.SetShowLineNumbersEnabled(true);
	editor.SetShowMatchingBrackets(true);
	editor.SetLineFoldingEnabled(true);
	editor.SetCompletePairedGlyphs(true);
	editor.SetAutoIndentEnabled(true);
	editor.SetShowCurrentLineHighlightEnabled(true);
	editor.SetShowScrollbarMiniMapEnabled(true);
	editor.SetShowWhitespacesEnabled(false);
	editor.SetText(std::string_view(text != nullptr ? text : ""));
	editor.SetTextContextMenuCallback([document](TextEditor::PopupData& data)
	{
		TextEditor& code = document->editor;
		const bool editable = !code.IsReadOnlyEnabled();
		const bool selected = code.AnyCursorHasSelection();
		if (ImGui::MenuItem("Undo", "Ctrl+Z", false, editable && code.CanUndo())) code.Undo();
		if (ImGui::MenuItem("Redo", "Ctrl+Y", false, editable && code.CanRedo())) code.Redo();
		ImGui::Separator();
		if (ImGui::MenuItem("Cut", "Ctrl+X", false, editable && selected)) code.Cut();
		if (ImGui::MenuItem("Copy", "Ctrl+C", false, selected)) code.Copy();
		if (ImGui::MenuItem("Paste", "Ctrl+V", false, editable)) code.Paste();
		if (ImGui::MenuItem("Select All", "Ctrl+A")) code.SelectAll();
		if (document->semanticNavigation && (code.GetLanguageName() == "Beef" || code.GetLanguageName() == "C#"))
		{
			ImGui::Separator();
			const int cursor = (int)code.GetSectionText(TextEditor::DocPos(0, 0), data.pos).size();
			if (ImGui::MenuItem("Go to Definition", "F12"))
			{
				document->semanticRequest = 4;
				document->semanticCursor = cursor;
			}
			if (ImGui::MenuItem("Find All References", "Shift+F12"))
			{
				document->semanticRequest = 7;
				document->semanticCursor = cursor;
			}
			if (ImGui::MenuItem("Symbol / Parameters"))
			{
				document->semanticRequest = 5;
				document->semanticCursor = cursor;
			}
			if (ImGui::MenuItem("Rename Symbol", "F2", false, editable))
			{
				document->semanticRequest = 6;
				document->semanticCursor = cursor;
			}
		}
	});
	if (language == 4)
	{
		// The margin: a click turns a breakpoint on or off; an arrow is where a script waits at one.
		editor.SetLineDecorator(2, [document](TextEditor::Decorator& row)
		{
			TextEditor& code = document->editor;
			const ImVec2 at = ImGui::GetCursorScreenPos();
			const bool on = code.GetUserData(row.line) != nullptr;
			if (ImGui::InvisibleButton("breakpoint", ImVec2(row.width, row.height)))
				code.SetUserData(row.line, on ? nullptr : (void*)1);
			const bool hovered = ImGui::IsItemHovered();
			if (hovered) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
			const float size = row.height * 0.32f;
			const ImVec2 middle(at.x + row.width * 0.5f, at.y + row.height * 0.5f);
			if (on || hovered)
				ImGui::GetWindowDrawList()->AddCircleFilled(middle, size, on ? IM_COL32(220, 70, 65, 255) : IM_COL32(220, 70, 65, 90));
			if ((int)row.line == document->stoppedLine)
				ImGui::GetWindowDrawList()->AddTriangleFilled(ImVec2(middle.x - size, middle.y - size), ImVec2(middle.x + size, middle.y),
					ImVec2(middle.x - size, middle.y + size), IM_COL32(250, 205, 70, 255));
		});
	}
	if (language == 0 || language == 4)
	{
		TextEditor::AutoCompleteConfig config;
		config.suggestionWidth = 64;
		if (language == 4)
			config.codeInString = EndsInInterpolation;
		config.callback = [document](TextEditor::AutoCompleteState& state)
		{
			state.suggestions.clear();
			const std::string source = document->editor.GetText();
			const size_t start = document->editor.GetSectionText(TextEditor::DocPos(0, 0), state.searchTermStart).size();
			const size_t end = document->editor.GetSectionText(TextEditor::DocPos(0, 0), state.searchTermEnd).size();
			const std::string prefix = source.substr(start, end - start);
			// Reuse only a narrower prefix on the identical receiver and unchanged surrounding source.
			if (!document->cachedCompletions.empty() && !document->completionTruncated &&
				source.substr(0, start) == document->completionBefore &&
				source.substr(end) == document->completionAfter && prefix.rfind(document->completionPrefix, 0) == 0)
			{
				state.suggestions = NarrowCompletions(document->cachedCompletions, prefix);
				state.suggestionsPromise = false;
				document->semanticRequest = 0;
				return;
			}
			state.suggestionsPromise = true;
			document->completionStart = (int)start;
			document->semanticRequest = 1;
			document->semanticCursor = (int)end;
		};
		editor.SetAutoCompleteConfig(&config);
		editor.SetTextHoverCallback([document](TextEditor::PopupData& data)
		{
			const int cursor = (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), data.pos).size();
			const std::string source = document->editor.GetText();
			if (cursor == document->hintCursor && source == document->hintSource)
			{
				if (!document->semanticHint.empty())
					ImGui::TextUnformatted(document->semanticHint.c_str());
			}
			else if (document->semanticRequest == 0)
			{
				document->semanticRequest = 2;
				document->semanticCursor = cursor;
			}
		});
	}
	else
		document->completion.Connect(&editor);
	document->savedUndoIndex = editor.GetUndoIndex();
	document->lastUndoIndex = document->savedUndoIndex;
	return document;
}

// The editor describes the code it found: begin, one call per type (members separated by newlines), end.
TN_API void tn_code_api_begin() { apiPending.clear(); }

TN_API void tn_code_api_type(const char* name, const char* base, const char* members)
{
	if (name == nullptr || name[0] == 0) return;
	ApiType& type = apiPending[name];
	if (base != nullptr && base[0] != 0 && type.base.empty()) type.base = base;
	const char* at = members != nullptr ? members : "";
	while (*at != 0)
	{
		const char* end = strchr(at, '\n');
		const size_t length = end != nullptr ? (size_t)(end - at) : strlen(at);
		if (length > 0) type.members.emplace_back(at, length);
		if (end == nullptr) break;
		at = end + 1;
	}
}

TN_API void tn_code_api_end()
{
	apiTypes.swap(apiPending);
	apiPending.clear();
	apiWords.clear();
	TextEditor::Language& language = BeefLanguageMutable();
	for (auto& entry : apiTypes)
	{
		std::sort(entry.second.members.begin(), entry.second.members.end());
		entry.second.members.erase(std::unique(entry.second.members.begin(), entry.second.members.end()), entry.second.members.end());
		apiWords.push_back(entry.first);
		apiWords.insert(apiWords.end(), entry.second.members.begin(), entry.second.members.end());
		language.declarations.insert(entry.first);   // types are coloured as types
	}
	std::sort(apiWords.begin(), apiWords.end());
	apiWords.erase(std::unique(apiWords.begin(), apiWords.end()), apiWords.end());
}

// What completion would offer for a script with the cursor at the end of the given text. For tests.
TN_API const char* tn_code_api_complete(const char* text)
{
	static std::string result;
	Document document;
	document.editor.SetLanguage(BeefLanguage());
	document.editor.SetText(std::string_view(text != nullptr ? text : ""));
	const std::string all = text != nullptr ? text : "";
	const size_t lineStart = all.rfind('\n') == std::string::npos ? 0 : all.rfind('\n') + 1;
	const size_t lineIndex = (size_t)std::count(all.begin(), all.end(), '\n');
	size_t termStart = all.size();
	while (termStart > lineStart && IsWordChar(all[termStart - 1])) termStart--;
	TextEditor::AutoCompleteState state;
	state.searchTerm = all.substr(termStart);
	state.searchTermStart = TextEditor::DocPos(lineIndex, termStart - lineStart);
	state.searchTermEnd = TextEditor::DocPos(lineIndex, all.size() - lineStart);
	state.language = BeefLanguage();
	CompleteBeef(&document.editor, state);
	result.clear();
	for (const auto& suggestion : state.suggestions) { result += suggestion; result += '\n'; }
	return result.c_str();
}

// Recolours an open script after the known types changed.
TN_API void tn_code_refresh(void* handle)
{
	Document* document = (Document*)handle;
	if (document == nullptr || document->markup || document->editor.GetLanguageName() != "Beef") return;
	document->editor.SetLanguage(nullptr);
	document->editor.SetLanguage(BeefLanguage());
}

TN_API void tn_code_destroy(void* handle)
{
	Document* document = (Document*)handle;
	if (document == nullptr) return;
	document->completion.Disconnect();
	delete document;
}

TN_API const char* tn_code_get_text(void* handle)
{
	Document* document = (Document*)handle;
	document->text = document->editor.GetText();
	return document->text.c_str();
}

// The selected completion's remaining suffix is presentation only. Tab/Enter and Escape use TextEdit's
// normal acceptance/dismissal, preserving its selection, undo history and multi-choice popup.
// Signature help text is one overload per line, the best first, the parameter at the caret between \x01 and \x02.
// The completion popup's header takes the first line without the marks.
static std::string SignatureHeader(const std::string& signature)
{
	std::string first = signature.substr(0, signature.find('\n'));
	first.erase(std::remove_if(first.begin(), first.end(), [](char c) { return c == '\x01' || c == '\x02'; }), first.end());
	return first;
}

// Signature help above the caret's line while no completion list is open: the best overload with the argument
// being typed highlighted, then how many other overloads there are.
static void DrawSignatureHelp(Document* document)
{
	if (document->signature.empty() || document->editor.IsAutoCompleteActive() ||
		!ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows))
		return;
	const std::string& all = document->signature;
	const size_t end = all.find('\n');
	const std::string first = all.substr(0, end);
	int others = 0;
	for (size_t at = end; at != std::string::npos && at + 1 < all.size(); at = all.find('\n', at + 1))
		others++;
	const ImVec2 caret = document->editor.DocPos2ScreenPos(document->editor.GetMainCursorPosition());
	const ImGuiStyle& style = ImGui::GetStyle();
	const float height = ImGui::GetTextLineHeight() + style.WindowPadding.y * 2;
	ImGui::SetNextWindowPos(ImVec2(caret.x, caret.y - height - 2));
	ImGui::SetNextWindowBgAlpha(0.95f);
	const ImGuiWindowFlags flags = ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize |
		ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoFocusOnAppearing | ImGuiWindowFlags_NoNav |
		ImGuiWindowFlags_NoInputs | ImGuiWindowFlags_Tooltip;
	if (ImGui::Begin("##signatureHelp", nullptr, flags))
	{
		const ImVec4 active = ImGui::GetStyleColorVec4(ImGuiCol_PlotHistogram);
		size_t at = 0;
		bool sameLine = false;
		while (at < first.size())
		{
			const size_t open = first.find('\x01', at);
			const size_t stop = open == std::string::npos ? first.size() : open;
			if (stop > at)
			{
				if (sameLine) ImGui::SameLine(0, 0);
				ImGui::TextUnformatted(first.c_str() + at, first.c_str() + stop);
				sameLine = true;
			}
			if (open == std::string::npos)
				break;
			const size_t close = first.find('\x02', open);
			const size_t last = close == std::string::npos ? first.size() : close;
			if (sameLine) ImGui::SameLine(0, 0);
			ImGui::TextColored(active, "%.*s", (int)(last - open - 1), first.c_str() + open + 1);
			sameLine = true;
			at = close == std::string::npos ? first.size() : close + 1;
		}
		if (others > 0)
		{
			ImGui::SameLine();
			ImGui::TextDisabled("(+%d overload%s)", others, others == 1 ? "" : "s");
		}
	}
	ImGui::End();
}

static std::string InlineSuffix(Document* document)
{
	const std::string selected = document->editor.GetAutoCompletePreview();
	const auto start = document->editor.GetAutoCompleteStart();
	const auto cursor = document->editor.GetMainCursorPosition();
	if (selected.empty() || cursor < start) return "";
	const std::string prefix = document->editor.GetSectionText(start, cursor);
	if (!StartsWithNoCase(selected, prefix)) return "";
	return selected.substr(prefix.size());
}

static bool IdentifierByte(unsigned char c)
{
	return std::isalnum(c) || c == '_' || c >= 0x80;
}

static void SetReferenceOffsets(Document* document, std::vector<std::pair<size_t, size_t>> offsets)
{
	const std::string source = document->editor.GetText();
	std::sort(offsets.begin(), offsets.end());
	std::vector<TextEditor::DocSelection> highlights;
	TextEditor::DocPos pos(0, 0);
	size_t byte = 0;
	auto advance = [&](size_t end)
	{
		while (byte < end)
		{
			if (source[byte] == '\n') { pos.line++; pos.index = 0; }
			else if (((unsigned char)source[byte] & 0xc0) != 0x80) pos.index++;
			byte++;
		}
		return pos;
	};
	for (const auto& [start, length] : offsets)
	{
		if (start < byte || length == 0 || start > source.size() || length > source.size() - start ||
			source.compare(start, length, document->selectedName) != 0) continue;
		const auto from = advance(start);
		const auto to = advance(start + length);
		if (from.line == to.line) highlights.emplace_back(from, to);
	}
	document->editor.SetReferenceHighlights(std::move(highlights));
}

static void UpdateReferenceSelection(Document* document)
{
	TextEditor& editor = document->editor;
	std::string name;
	int end = -1;
	if (editor.MainCursorHasSelection())
	{
		const auto selection = editor.GetMainCursorSelection();
		if (selection.start.line == selection.end.line)
		{
			name = editor.GetSectionText(selection);
			if (!name.empty() && name.size() <= 128 &&
				std::all_of(name.begin(), name.end(), [](unsigned char c) { return IdentifierByte(c); }))
			{
				const std::string source = editor.GetText();
				const size_t start = editor.GetSectionText(TextEditor::DocPos(0, 0), selection.start).size();
				const size_t finish = start + name.size();
				if ((start == 0 || !IdentifierByte((unsigned char)source[start - 1])) &&
					(finish == source.size() || !IdentifierByte((unsigned char)source[finish])))
					end = (int)finish;
			}
		}
	}
	if (end < 0) name.clear();
	if (document->selectedName == name && document->selectedEnd == end && document->selectedUndoIndex == editor.GetUndoIndex()) return;
	document->selectedName = name;
	document->selectedEnd = end;
	document->selectedUndoIndex = editor.GetUndoIndex();
	document->referencePending = document->isCSharp && end >= 0;
	document->selectionChangedAt = ImGui::GetTime();
	std::vector<std::pair<size_t, size_t>> matches;
	if (end >= 0)
	{
		const std::string source = editor.GetText();
		for (size_t at = 0; (at = source.find(name, at)) != std::string::npos; at += name.size())
			if ((at == 0 || !IdentifierByte((unsigned char)source[at - 1])) &&
				(at + name.size() == source.size() || !IdentifierByte((unsigned char)source[at + name.size()])))
				matches.emplace_back(at, name.size());
	}
	SetReferenceOffsets(document, std::move(matches));
}

TN_API void tn_code_render(void* handle, const char* id, float width, float height)
{
	Document* document = (Document*)handle;
	if (document->paletteVersion != s_paletteVersion)
	{
		document->editor.SetPalette(s_palette);
		document->paletteVersion = s_paletteVersion;
	}
	// Display parameter signatures inside the suggestion popup when it is open,
	// instead of creating a second tooltip at exactly the same caret position.
	document->editor.SetAutoCompleteSignature(SignatureHeader(document->signature));
	tn_imgui_push_mono_font();
	document->editor.Render(id, ImVec2(width, height));
	UpdateReferenceSelection(document);
	DrawSignatureHelp(document);
	const std::string suffix = InlineSuffix(document);
	if (!suffix.empty() && ImGui::IsItemVisible())
		document->editor.DrawInlineText(document->editor.GetMainCursorPosition(), suffix.c_str(), ImGui::GetColorU32(ImGuiCol_TextDisabled));
	ImGui::PopFont();
	if (document->markup) CloseTypedTag(document);
	if (document->editor.GetLanguageName() == "Beef" || document->editor.GetLanguageName() == "C#")
	{
		const size_t revision = document->editor.GetUndoIndex();
		const int caret = (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetMainCursorPosition()).size();
		if (revision == document->semanticUndoIndex && caret != document->signatureCursor) document->signature.clear();
		document->signatureCursor = caret;
		if (revision != document->semanticUndoIndex)
		{
			document->semanticUndoIndex = revision;
			const auto cursor = document->editor.GetMainCursorPosition();
			const std::string before = document->editor.GetSectionText(TextEditor::DocPos(0, 0), cursor);
			if (!before.empty() && (before.back() == '(' || before.back() == ','))
			{
				// Parameter hints are not completion lists: keep the active suggestion popup intact.
				if (document->semanticRequest != 1)
				{
					document->semanticRequest = 3;
					document->semanticCursor = (int)before.size();
				}
			}
			if (!before.empty() && (before.back() == ')' || before.back() == ';')) document->signature.clear();
		}
		// The completion header shows the best overload; DrawSignatureHelp shows them all when no list is open.
		document->editor.SetAutoCompleteSignature(SignatureHeader(document->signature));
	}
}

// Match the compiler worker's resolved absolute paths, including projects reached through symlinks.
TN_API const char* tn_code_canonical_path(const char* path)
{
	static thread_local std::string result;
	std::error_code error;
	#if defined(__cpp_char8_t)
	const std::filesystem::path input((const char8_t*)(path ? path : ""));
#else
	const auto input = std::filesystem::u8path(path ? path : "");
#endif
	const auto resolved = std::filesystem::weakly_canonical(input, error);
	if (error) result = path ? path : "";
	else
	{
		const auto utf8 = resolved.generic_u8string();
		result.assign((const char*)utf8.data(), utf8.size());
	}
	return result.c_str();
}

// Semantic requests and results are transferred on the UI thread; the compiler runs in a separate process.
TN_API int tn_code_take_semantic_request(void* handle, int* cursor)
{
	Document* document = (Document*)handle;
	const int request = document->semanticRequest;
	*cursor = document->semanticCursor;
	document->semanticRequest = 0;
	return request;
}

TN_API void tn_code_invalidate_semantics(void* handle)
{
	Document* document = (Document*)handle;
	document->cachedCompletions.clear();
	document->hintSource.clear();
	document->signature.clear();
	document->referencePending = !document->selectedName.empty();
	document->editor.SetAutoCompleteSignature("");
}

// Drop a stale response without leaving an unresolved popup behind. A visible completion retries at the current cursor.
TN_API void tn_code_discard_semantic_results(void* handle, bool retry)
{
	Document* document = (Document*)handle;
	document->cachedCompletions.clear();
	const bool pending = retry && document->editor.IsAutoCompleteActive();
	document->editor.ClearAutoCompleteSuggestions(pending);
	if (pending)
	{
		document->completionStart = (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetAutoCompleteStart()).size();
		document->semanticCursor = (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetMainCursorPosition()).size();
		document->semanticRequest = 1;
	}
	else if (document->semanticRequest == 1)
		document->semanticRequest = 0;
}

TN_API void tn_code_semantic_signature(void* handle, const char* signature)
{
	Document* document = (Document*)handle;
	document->signature = signature ? signature : "";
	document->editor.SetAutoCompleteSignature(SignatureHeader(document->signature));
	document->signatureCursor = (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetMainCursorPosition()).size();
}

TN_API void tn_code_semantic_hint(void* handle, int cursor, const char* hint)
{
	Document* document = (Document*)handle;
	document->hintCursor = cursor;
	document->hintSource = document->editor.GetText();
	document->semanticHint = hint ? hint : "";
}

TN_API int tn_code_cursor_byte(void* handle)
{
	Document* document = (Document*)handle;
	return (int)document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetMainCursorPosition()).size();
}

// Checks EndsInInterpolation on C# as far as the caret ('|' in each case).
TN_API bool tn_code_test_interpolation()
{
	const struct { const char* text; bool code; } cases[] = {
		{ "var a = $\"({Game|", true }, { "var a = $\"({x}) Game|", false }, { "var a = \"({Game|", false }, { "var a = $\"{{Game|", false },
		{ "var a = $\"{{{Game|", true }, { "var a = $\"{x:0.|", false }, { "var a = $\"{(b ? c : Game|", true }, { "var a = $\"{x:0} {Game|", true },
		{ "var a = $\"{F(\"te|", false }, { "var a = $\"{F(\"te\", Game|", true }, { "var a = $\"{F($\"{Game|", true }, { "var a = $@\"C:\\{Game|", true },
		{ "var a = @$\"q\"\"{Game|", true }, { "var a = $\"\"\"{Game|", true }, { "var a = $$\"\"\"{Game|", false }, { "var a = $$\"\"\"{{Game|", true },
		{ "var a = $$\"\"\"{{x}} te|", false }, { "// $\"{Game|", false }, { "/* $\"{ */ Game|", false }, { "char q = '\"'; Game|", false },
		{ "var a = $\"{x}\"; Game|", false }, { "var a = \"\"; Game|", false }, { "var a = $\"{global::Game|", true }, { "var a = $\"{new C { Game|", true },
		{ "var a = $\"{new C { x = 1 }.Game|", true }, { "var a = $\"{d[\"k\"].Game|", true }, { "var a = $\"not closed\nGame|", false },
	};
	bool ok = true;
	for (const auto& test : cases)
	{
		const std::string text(test.text, std::strlen(test.text) - 1);
		if (EndsInInterpolation(text) == test.code) continue;
		std::fprintf(stderr, "FAIL: interpolation: %s\n", test.text);
		ok = false;
	}
	return ok;
}

// Tests (--completion-test): ask for completion of the bytes [start, end) as typing would, and read the list back
// ("\x01more" last when the service sent only its first items). Returns the length needed.
TN_API void tn_code_test_request_completion(void* handle, int start, int end)
{
	Document* document = (Document*)handle;
	document->cachedCompletions.clear();
	document->completionTruncated = false;
	document->completionStart = start;
	document->semanticCursor = end;
	document->semanticRequest = 1;
}

TN_API int tn_code_test_completions(void* handle, char* buffer, int capacity)
{
	Document* document = (Document*)handle;
	std::string joined;
	for (const auto& item : document->cachedCompletions) { joined += item; joined += '\n'; }
	if (document->completionTruncated) joined += "\x01more\n";
	if (buffer && capacity > 0)
	{
		const size_t count = std::min(joined.size(), (size_t)capacity - 1);
		std::memcpy(buffer, joined.data(), count);
		buffer[count] = 0;
	}
	return (int)joined.size();
}

// A short pause avoids starting a compiler lookup for every intermediate drag position.
TN_API int tn_code_take_reference_request(void* handle)
{
	Document* document = (Document*)handle;
	if (!document->referencePending || ImGui::GetTime() - document->selectionChangedAt < 0.2) return -1;
	document->referencePending = false;
	return document->selectedEnd;
}

TN_API void tn_code_retry_reference_request(void* handle, int selectedEnd)
{
	Document* document = (Document*)handle;
	if (document->selectedEnd == selectedEnd && !document->selectedName.empty())
		document->referencePending = true;
}

TN_API void tn_code_reference_highlights(void* handle, int selectedEnd, const char* references)
{
	Document* document = (Document*)handle;
	if (document->selectedEnd != selectedEnd || document->selectedName.empty() ||
		document->selectedUndoIndex != document->editor.GetUndoIndex()) return;
	std::vector<std::pair<size_t, size_t>> offsets;
	const char* at = references ? references : "";
	while (*at)
	{
		char* next = nullptr;
		const unsigned long start = std::strtoul(at, &next, 10);
		if (next == at || *next != '\t') break;
		at = next + 1;
		const unsigned long length = std::strtoul(at, &next, 10);
		if (next == at || (*next != '\n' && *next != '\0')) break;
		offsets.emplace_back(start, length);
		at = *next ? next + 1 : next;
	}
	SetReferenceOffsets(document, std::move(offsets));
}

// Recolor using types found by the real C# compiler. The widget does not
// need a list of engine-specific classes (including Rigidbody/SoftBody).
TN_API void tn_code_semantic_types(void* handle, const char* names)
{
	Document* document = (Document*)handle;
	if (!document || !document->isCSharp)
		return;
	const std::string incoming = names ? names : "";
	if (incoming == document->semanticTypes)
		return;
	TextEditor::Language& next = document->csharpLanguages[1 - document->csharpLanguageSlot];
	next = *CSharpLanguage();
	size_t start = 0;
	while (start < incoming.size())
	{
		const size_t end = incoming.find('\n', start);
		const std::string word = incoming.substr(start,
			end == std::string::npos ? std::string::npos : end - start);
		if (!word.empty() && word.size() <= 128 &&
			(std::isalpha((unsigned char)word[0]) || word[0] == '_') &&
			std::all_of(word.begin() + 1, word.end(), [](char ch) {
				return std::isalnum((unsigned char)ch) || ch == '_';
			}))
			next.declarations.insert(word);
		if (end == std::string::npos)
			break;
		start = end + 1;
	}
	document->semanticTypes = incoming;
	document->csharpLanguageSlot = 1 - document->csharpLanguageSlot;
	document->editor.SetLanguage(&next);
}

// Colours names by what the C# compiler says they are: one "line\tcolumn\tkind\tname" per line (line from 0,
// column in code points; kind type, typeparam, method, member, variable, namespace or constant). Replaces the last set.
TN_API void tn_code_semantic_tokens(void* handle, const char* tokens)
{
	Document* document = (Document*)handle;
	if (!document || !document->isCSharp)
		return;
	std::vector<TextEditor::SemanticSpan> spans;
	std::string_view text = tokens ? tokens : "";
	while (!text.empty())
	{
		const size_t newline = text.find('\n');
		std::string_view line = text.substr(0, newline);
		text = newline == std::string_view::npos ? std::string_view() : text.substr(newline + 1);
		std::string_view fields[4];
		size_t count = 0;
		while (count < 4)
		{
			const size_t tab = line.find('\t');
			fields[count++] = line.substr(0, tab);
			if (tab == std::string_view::npos)
				break;
			line = line.substr(tab + 1);
		}
		if (count < 4 || fields[3].empty())
			continue;
		TextEditor::SemanticSpan span;
		span.line = std::atoi(std::string(fields[0]).c_str());
		span.index = std::atoi(std::string(fields[1]).c_str());
		const std::string_view kind = fields[2];
		if (kind == "type") span.color = TextEditor::Color::declaration;
		else if (kind == "typeparam") span.color = TextEditor::Color::semanticTypeParameter;
		else if (kind == "method") span.color = TextEditor::Color::semanticMethod;
		else if (kind == "member") span.color = TextEditor::Color::semanticMember;
		else if (kind == "variable") span.color = TextEditor::Color::semanticVariable;
		else if (kind == "parameter") span.color = TextEditor::Color::semanticParameter;
		else if (kind == "privatemember") span.color = TextEditor::Color::semanticPrivateMember;
		else if (kind == "staticmember") span.color = TextEditor::Color::semanticStaticMember;
		else if (kind == "privatestaticmember") span.color = TextEditor::Color::semanticPrivateStaticMember;
		else if (kind == "namespace") span.color = TextEditor::Color::semanticNamespace;
		else if (kind == "constant") span.color = TextEditor::Color::semanticConstant;
		else continue;
		for (auto i = fields[3].begin(); i < fields[3].end();)
		{
			ImWchar codepoint;
			i = TextEditor::CodePoint::read(i, fields[3].end(), &codepoint);
			span.name.push_back(codepoint);
		}
		spans.push_back(std::move(span));
	}
	document->editor.SetSemanticSpans(std::move(spans));
}

TN_API void tn_code_semantic_results(void* handle, const char* words)
{
	std::vector<std::string> suggestions;
	Document* document = (Document*)handle;
	document->completionTruncated = false;
	const char* at = words ? words : "";
	while (*at)
	{
		const char* end = strchr(at, '\n');
		const size_t length = end ? (size_t)(end - at) : strlen(at);
		if (length == 5 && std::strncmp(at, "\x01more", 5) == 0) document->completionTruncated = true;
		else if (length) suggestions.emplace_back(at, length);
		if (!end) break;
		at = end + 1;
	}
	const std::string source = document->editor.GetText();
	const size_t end = document->editor.GetSectionText(TextEditor::DocPos(0, 0), document->editor.GetMainCursorPosition()).size();
	const size_t start = std::min((size_t)std::max(document->completionStart, 0), end);
	// Letters typed while the service was answering narrow its list at once.
	document->editor.SetAutoCompleteSuggestions(NarrowCompletions(suggestions, source.substr(start, end - start)));
	document->cachedCompletions = suggestions;
	document->completionBefore = source.substr(0, start);
	document->completionAfter = source.substr(end);
	document->completionPrefix = source.substr(start, end - start);
}

static TextEditor::DocPos BytePosition(const std::string& text, size_t offset)
{
	TextEditor::DocPos pos(0, 0);
	for (size_t i = 0; i < std::min(offset, text.size()); i++)
	{
		if (text[i] == '\n') { pos.line++; pos.index = 0; }
		else if (((unsigned char)text[i] & 0xc0) != 0x80) pos.index++;
	}
	return pos;
}

TN_API void tn_code_goto_byte(void* handle, int offset)
{
	Document* document = (Document*)handle;
	document->editor.SetCursor(BytePosition(document->editor.GetText(), (size_t)std::max(offset, 0)));
}

// A whole-document replacement is one ordinary editor undo step, used by the project rename transaction.
TN_API void tn_code_replace_text(void* handle, const char* text)
{
	Document* document = (Document*)handle;
	if (document->editor.IsReadOnlyEnabled()) return;
	const std::string previous = document->editor.GetText();
	const auto cursor = document->editor.GetMainCursorPosition();
	document->editor.ReplaceSectionText(TextEditor::DocPos(0, 0), BytePosition(previous, previous.size()), text ? text : "");
	document->editor.SetCursor(cursor);
}

TN_API bool tn_code_is_dirty(void* handle)
{
	Document* document = (Document*)handle;
	return document->editor.GetUndoIndex() != document->savedUndoIndex;
}

TN_API void tn_code_mark_saved(void* handle)
{
	Document* document = (Document*)handle;
	document->savedUndoIndex = document->editor.GetUndoIndex();
}

// Replace the whole text with the file's new contents after another program changed it,
// keeping the caret on the same line where that line still exists. Undo history restarts:
// it described edits to text that is no longer there.
// Breakpoints are kept with their lines (the editor widget's user data), so they move as lines are added and taken out.
TN_API int tn_code_get_breakpoints(void* handle, int* lines, int capacity)
{
	int count = 0;
	((Document*)handle)->editor.IterateUserData([&](size_t line, void* data) { if (data && count < capacity) lines[count++] = (int)line; });
	return count;
}

TN_API void tn_code_set_breakpoints(void* handle, const int* lines, int count)
{
	TextEditor& editor = ((Document*)handle)->editor;
	std::vector<size_t> old;
	editor.IterateUserData([&](size_t line, void* data) { if (data) old.push_back(line); });
	for (size_t line : old) editor.SetUserData(line, nullptr);
	for (int i = 0; i < count; i++)
		if (lines[i] >= 0 && lines[i] < (int)editor.GetLineCount()) editor.SetUserData(lines[i], (void*)1);
}

TN_API void tn_code_toggle_breakpoint(void* handle)
{
	TextEditor& editor = ((Document*)handle)->editor;
	const size_t line = editor.GetMainCursorPosition().line;
	editor.SetUserData(line, editor.GetUserData(line) ? nullptr : (void*)1);
}

TN_API void tn_code_set_stopped_line(void* handle, int line) { ((Document*)handle)->stoppedLine = line; }

TN_API void tn_code_reload_text(void* handle, const char* text)
{
	Document* document = (Document*)handle;
	TextEditor& editor = document->editor;
	int breakpoints[256];
	const int breakpointCount = tn_code_get_breakpoints(handle, breakpoints, 256);
	const TextEditor::DocPos cursor = editor.GetMainCursorPosition();
	editor.SetText(std::string_view(text ? text : ""));
	const size_t lines = editor.GetLineCount();
	const size_t line = lines == 0 ? 0 : std::min(cursor.line, lines - 1);
	editor.SetCursor(TextEditor::DocPos(line, 0));
	document->savedUndoIndex = editor.GetUndoIndex();
	tn_code_set_breakpoints(handle, breakpoints, breakpointCount);
}

TN_API void tn_code_set_read_only(void* handle, bool readOnly) { ((Document*)handle)->editor.SetReadOnlyEnabled(readOnly); }
TN_API void tn_code_set_semantic_navigation(void* handle, bool enabled) { ((Document*)handle)->semanticNavigation = enabled; }
TN_API void tn_code_undo(void* handle) { ((Document*)handle)->editor.Undo(); }
TN_API void tn_code_redo(void* handle) { ((Document*)handle)->editor.Redo(); }
TN_API void tn_code_cut(void* handle) { ((Document*)handle)->editor.Cut(); }
TN_API void tn_code_copy(void* handle) { ((Document*)handle)->editor.Copy(); }
TN_API void tn_code_paste(void* handle) { ((Document*)handle)->editor.Paste(); }
TN_API void tn_code_select_all(void* handle) { ((Document*)handle)->editor.SelectAll(); }
TN_API bool tn_code_has_selection(void* handle) { return ((Document*)handle)->editor.AnyCursorHasSelection(); }
TN_API bool tn_code_can_undo(void* handle) { return ((Document*)handle)->editor.CanUndo(); }
TN_API bool tn_code_can_redo(void* handle) { return ((Document*)handle)->editor.CanRedo(); }
TN_API void tn_code_focus(void* handle) { ((Document*)handle)->editor.SetFocus(); }
TN_API void tn_code_clear_markers(void* handle) { ((Document*)handle)->editor.ClearMarkers(); }

// Distinct squiggle categories let compiler, optimization and determinism markers coexist
// with the editor's own search highlights. Lines and columns use zero-based UTF-8 positions.
TN_API void tn_code_clear_diagnostics(void* handle)
{
	TextEditor& editor = ((Document*)handle)->editor;
	for (size_t kind = 50; kind <= 53; ++kind)
		editor.ClearSquiggles(kind);
}

TN_API void tn_code_add_diagnostic(void* handle, int line, int column, int kind, bool isError, const char* message)
{
	if (line < 0) return;
	TextEditor& editor = ((Document*)handle)->editor;
	if ((size_t)line >= editor.GetLineCount()) return;
	const std::string source = editor.GetLineText((size_t)line);
	if (source.empty()) return;

	// Use the compiler's column when available; line-based checks underline the statement.
	size_t begin = 0;
	while (begin < source.size() && std::isspace((unsigned char)source[begin])) ++begin;
	if (begin == source.size()) return;
	size_t end = begin;
	if (kind == 2)
	{
		end = source.find("//", begin);
		if (end == std::string::npos) end = source.size();
		while (end > begin && std::isspace((unsigned char)source[end - 1])) --end;
	}
	else
	{
		if (column >= 0 && (size_t)column < source.size() && !std::isspace((unsigned char)source[(size_t)column]))
			begin = (size_t)column;
		end = begin;
		if (std::isalnum((unsigned char)source[begin]) || source[begin] == '_')
			while (end < source.size() && (std::isalnum((unsigned char)source[end]) || source[end] == '_')) ++end;
		else
			end = begin + 1;
	}
	if (end <= begin) end = begin + 1;
	const size_t squiggleType = isError ? 50 : (kind == 1 ? 51 : (kind == 2 ? 52 : 53));
	const ImU32 color = isError ? IM_COL32(245, 71, 71, 255) :
		(kind == 1 ? IM_COL32(60, 196, 205, 255) :
		(kind == 2 ? IM_COL32(181, 125, 255, 255) : IM_COL32(235, 185, 64, 255)));
	editor.AddSquiggle(TextEditor::DocPos((size_t)line, begin),
		TextEditor::DocPos((size_t)line, end), squiggleType, color, message ? message : "");
}

// line is zero based. Errors are red, warnings amber; the message shows when hovering the line.
TN_API void tn_code_add_marker(void* handle, int line, bool error, const char* message)
{
	Document* document = (Document*)handle;
	if (line < 0 || (size_t)line >= document->editor.GetLineCount()) return;
	const ImU32 gutter = error ? IM_COL32(200, 60, 60, 255) : IM_COL32(200, 160, 50, 255);
	const ImU32 text = error ? IM_COL32(120, 30, 30, 110) : IM_COL32(110, 90, 20, 100);
	document->editor.AddMarker((size_t)line, gutter, text, message, message);
}

TN_API void tn_code_goto_line(void* handle, int line)
{
	Document* document = (Document*)handle;
	if (line < 0) return;
	document->editor.SetCursor(TextEditor::DocPos((size_t)line, 0));
	document->editor.ScrollToLine((size_t)line);
}
