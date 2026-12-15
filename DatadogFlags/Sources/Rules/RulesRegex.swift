/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A regular expression of a regex condition, in the dialect of the Rust `regex` crate that the server's evaluator uses.
///
/// `NSRegularExpression` (ICU) has a different dialect, so the pattern is translated first:
/// - `$` matches only at the end of the text, as `\z`, unless multi-line mode is on. ICU also matches before a final line feed.
/// - Only `\n` ends a line for `.`, `^` and `$`. ICU also uses `\r` and other line separators.
/// - POSIX classes such as `[[:alnum:]]` are ASCII-only. ICU makes them Unicode classes.
/// - `\s` is Unicode `White_Space`, `\v` is a vertical tab, and `\<`, `\>` and `\b{start}` are word boundaries.
/// - Word boundaries are look-around with `\w`, which ICU defines as Rust does. ICU's own `\b` skips combining marks and
///   join controls, which are word characters in Rust.
/// - With the `i` flag, a cased letter becomes a class of one letter, such as `[s]`, also when an escape writes it. ICU
///   compares literal text with full case folding, so `(?i)ss` would match `ß`, but compares a class with simple case
///   folding, as Rust does. ICU also reads a class that folds to one character as literal text. So a letter with a full
///   folding but no simple case variant, such as `ﬀ`, becomes `(?-i:ﬀ)`, alone or as a class of one letter: Rust
///   matches only that letter.
/// - Verbose mode `(?x)` and the `u` and `U` flags are handled here. ICU does not know `(?P<name>...)`, so groups do not capture.
///   In verbose mode, whitespace and `#` comments are also ignored where Rust ignores them inside a token: in a counted
///   repetition and before its lazy `?`, in the braces of `\x{...}`, `\p{...}` and `\b{...}`, between hexadecimal digits,
///   and between the `(` and the `?` of a group.
/// - A repetition of a repetition, such as `a*+`, repeats the inner repetition, as in Rust. ICU would read `a*+` as possessive.
/// - Syntax that the Rust crate rejects is invalid: look-around, backreferences and atomic groups.
/// - `(?-u)` (ASCII mode) and `(?R)` (CRLF mode) have no translation and are invalid.
/// - A pattern whose `~~` operators copy too much text is invalid, although Rust accepts it. See `maximumSymmetricDifferenceCopy`.
/// - A pattern with 100 or more nested classes is invalid, although Rust accepts up to 250. See `maximumClassNesting`.
/// - An empty pattern matches every string, as in Rust. ICU rejects it, so it compiles as an empty group.
///
/// The server's engine runs in linear time. ICU backtracks, so a pattern with nested repetitions, such as `^(a+)+$`,
/// can take exponential time on some inputs. The browser SDK's and Android's engines also backtrack, and like them,
/// this type does not limit the work of a match.
internal struct RulesRegex {
    let expression: NSRegularExpression

    /// Translates and compiles `pattern`. Returns `nil` if the pattern is invalid in the server's dialect.
    init?(pattern: String) {
        var translator = RustRegexTranslator(pattern: pattern)
        guard let translated = translator.translate() else {
            return nil
        }
        // ICU rejects an empty pattern. Rust accepts it, and it matches every string, as an empty group does.
        guard let expression = try? NSRegularExpression(pattern: translated.isEmpty ? "(?:)" : translated, options: [.useUnixLineSeparators]) else {
            return nil
        }
        self.expression = expression
    }

    /// Whether the pattern matches part of `text`.
    func matches(_ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Translates a Rust `regex` pattern to an equivalent ICU pattern, or returns `nil` for invalid syntax.
private struct RustRegexTranslator {
    private struct Flags {
        var caseInsensitive = false
        var multiLine = false
        var verbose = false
    }

    private struct InvalidPattern: Error {}

    /// The most UTF-8 bytes that the `~~` operators of one pattern can copy.
    ///
    /// Rust computes `A ~~ B` on the sets. ICU only gets text, and `A ~~ B` becomes `(A -- B) | (B -- A)`, which writes
    /// `A` and `B` twice. `A` holds the earlier operators of the class, so each `~~` can double the text: twelve operands
    /// in 36 bytes would become 38,896 bytes, and ICU's compile time grows with the text.
    ///
    /// Rust has no such limit. Its size limit applies to the compiled program, which holds only the resulting set.
    /// This limit is far above what a class with a few `~~` copies, and it keeps the cost of the copies near the cost of
    /// a pattern of the same size without `~~`. The shared regex cases have no `~~`.
    private static let maximumSymmetricDifferenceCopy = 4_096

    /// The deepest nesting of classes that ICU accepts. Rust accepts up to 250, but ICU rejects 100 or more. The translator
    /// rejects deeper nesting itself, because it recurses once per level, and a deep pattern could overflow the stack of
    /// the thread that prepares the flag.
    private static let maximumClassNesting = 99

    private let scalars: [Unicode.Scalar]
    private var position = 0
    /// The translated pattern, in pieces, so that an item can be wrapped in a group after it is written.
    private var output: [String] = []
    /// One entry per open group. A flag directive such as `(?m)` changes the innermost group until it closes.
    private var flags = [Flags()]
    /// Where each open group starts in `output`.
    private var groupStarts: [Int] = []
    private var groupNames: Set<String> = []
    /// Where the item that a repetition operator would repeat starts in `output`, or `nil` if there is none.
    private var lastItemStart: Int?
    /// Whether the last item is a zero-width assertion, such as `\b` or `$`.
    private var lastItemIsAssertion = false
    /// Whether the last item is a repetition.
    private var afterRepetition = false
    /// The UTF-8 bytes that the `~~` operators of the pattern have copied so far.
    private var symmetricDifferenceCopy = 0

    init(pattern: String) {
        self.scalars = Array(pattern.unicodeScalars)
    }

    mutating func translate() -> String? {
        do {
            while let scalar = peek() {
                if skipVerboseWhitespace() {
                    continue
                }
                try item(scalar)
            }
            guard flags.count == 1 else {
                throw InvalidPattern()
            }
            return output.joined()
        } catch {
            return nil
        }
    }

    // MARK: - Items

    private mutating func item(_ scalar: Unicode.Scalar) throws {
        switch scalar {
        case "\\":
            try escape()
        case "[":
            let start = output.count
            let (set, onlyScalar) = try characterClass()
            // ICU would read the class as literal text with full case folding. See `noSimpleCaseVariant`.
            if let onlyScalar, flags[flags.count - 1].caseInsensitive, Self.noSimpleCaseVariant.contains(onlyScalar.value) {
                output.append("(?-i:" + Self.literal(onlyScalar) + ")")
            } else {
                output.append(set)
            }
            expression(startingAt: start)
        case "(":
            try openGroup()
        case ")":
            guard flags.count > 1, let start = groupStarts.popLast() else {
                throw InvalidPattern()
            }
            flags.removeLast()
            advance()
            output.append(")")
            expression(startingAt: start)
        case "|":
            advance()
            output.append("|")
            noExpression()
        case "*", "+", "?":
            advance()
            try repetition(String(scalar), minimum: scalar == "+" ? 1 : 0)
        case "{":
            try countedRepetition()
        case ".":
            advance()
            expression(".")
        case "^":
            advance()
            expression("^", isAssertion: true)
        case "$":
            advance()
            expression(flags[flags.count - 1].multiLine ? "$" : "\\z", isAssertion: true)
        default:
            advance()
            expression(literalOutsideClass(scalar))
        }
    }

    /// A literal outside a class, in the case-insensitive form that the `i` flag needs.
    private func literalOutsideClass(_ scalar: Unicode.Scalar) -> String {
        guard flags[flags.count - 1].caseInsensitive else {
            return Self.literal(scalar)
        }
        if Self.noSimpleCaseVariant.contains(scalar.value) {
            return "(?-i:" + Self.literal(scalar) + ")"
        }
        let properties = scalar.properties
        if properties.isLowercase || properties.isUppercase || properties.generalCategory == .titlecaseLetter {
            return "[" + Self.literal(scalar) + "]"
        }
        return Self.literal(scalar)
    }

    /// Writes an item that a repetition can repeat.
    private mutating func expression(_ text: String, isAssertion: Bool = false) {
        let start = output.count
        output.append(text)
        expression(startingAt: start, isAssertion: isAssertion)
    }

    private mutating func expression(startingAt start: Int, isAssertion: Bool = false) {
        lastItemStart = start
        lastItemIsAssertion = isAssertion
        afterRepetition = false
    }

    /// After `(`, `|` or a flag directive, a repetition has nothing to repeat.
    private mutating func noExpression() {
        lastItemStart = nil
        lastItemIsAssertion = false
        afterRepetition = false
    }

    private mutating func repetition(_ operator: String, minimum: UInt32) throws {
        guard let start = lastItemStart else {
            throw InvalidPattern()
        }
        // The lazy suffix does not change whether a match exists.
        let lazy = peek() == "?" ? "?" : ""
        if !lazy.isEmpty {
            advance()
        }
        if lastItemIsAssertion {
            // ICU rejects or mishandles a repeated assertion. Repeating a zero-width assertion at least once is the
            // assertion itself, and repeating it possibly zero times always matches the empty string.
            if minimum == 0 {
                output.removeSubrange(start...)
                output.append("")
            }
        } else {
            if afterRepetition {
                // Rust repeats the inner repetition: `a*+` is `(?:a*)+`. ICU would read it as possessive.
                output.insert("(?:", at: start)
                output.append(")")
            }
            output.append(`operator` + lazy)
        }
        afterRepetition = true
    }

    /// `{n}`, `{n,}` or `{n,m}`, with optional whitespace. Any other use of `{` is invalid in the Rust dialect.
    /// In verbose mode, Rust also skips whitespace and comments after `{`, after `,`, and between `}` and a lazy `?`.
    private mutating func countedRepetition() throws {
        advance()
        skipAllVerboseWhitespace()
        let lower = try decimal()
        var text = "{" + String(lower)
        if peek() == "," {
            advance()
            skipAllVerboseWhitespace()
            text += ","
            if peek() != "}" {
                let upper = try decimal()
                guard lower <= upper else {
                    throw InvalidPattern()
                }
                text += String(upper)
            }
        }
        guard next() == "}" else {
            throw InvalidPattern()
        }
        // `a{2} ?` is a lazy `a{2}`, not an optional one.
        skipAllVerboseWhitespace()
        try repetition(text + "}", minimum: lower)
    }

    /// The number of a counted repetition, as Rust reads it: whitespace around the digits is skipped in every mode, and
    /// in verbose mode, whitespace and comments between the digits are skipped too.
    private mutating func decimal() throws -> UInt32 {
        skipWhitespace()
        var digits = ""
        while let scalar = peek(), ("0"..."9").contains(scalar) {
            digits.unicodeScalars.append(scalar)
            advance()
            skipAllVerboseWhitespace()
        }
        while let scalar = peek(), scalar.properties.isWhitespace {
            advance()
            skipAllVerboseWhitespace()
        }
        guard let value = UInt32(digits) else {
            throw InvalidPattern()
        }
        return value
    }

    private mutating func escape() throws {
        advance()
        guard let scalar = next() else {
            throw InvalidPattern()
        }
        switch scalar {
        case "d", "D", "w", "W":
            expression("\\" + String(scalar))
        case "A", "z":
            expression("\\" + String(scalar), isAssertion: true)
        case "B":
            expression(Self.notWordBoundary, isAssertion: true)
        case "s":
            expression("\\p{White_Space}")
        case "S":
            expression("\\P{White_Space}")
        case "p", "P":
            expression("\\" + String(scalar) + (try property()))
        case "b":
            expression(try wordBoundary(), isAssertion: true)
        case "<":
            expression(Self.wordStart, isAssertion: true)
        case ">":
            expression(Self.wordEnd, isAssertion: true)
        default:
            expression(literalOutsideClass(try literalEscape(scalar)))
        }
    }

    /// `\b`, or `\b{start}`, `\b{end}`, `\b{start-half}` and `\b{end-half}`. `\b{2}` is a repeated `\b`.
    /// As in Rust, the `{` must come right after `b`, and the first character after it that is not verbose whitespace
    /// decides: an ASCII letter or `-` starts a name, and anything else starts a counted repetition.
    private mutating func wordBoundary() throws -> String {
        guard peek() == "{", let first = peekPastAllVerboseWhitespace(offset: 1), Self.isWordBoundaryNameScalar(first) else {
            return Self.wordBoundary
        }
        advance()
        skipAllVerboseWhitespace()
        var name = ""
        while let scalar = peek(), Self.isWordBoundaryNameScalar(scalar) {
            name.unicodeScalars.append(scalar)
            advance()
            skipAllVerboseWhitespace()
        }
        guard next() == "}" else {
            throw InvalidPattern()
        }
        switch name {
        case "start": return Self.wordStart
        case "end": return Self.wordEnd
        case "start-half": return "(?<!\\w)"
        case "end-half": return "(?!\\w)"
        default: throw InvalidPattern()
        }
    }

    private static func isWordBoundaryNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "-"
    }

    /// The `{Name}` of a Unicode class. ICU needs braces for one-letter names, and uses `=` where Rust also accepts `:`.
    /// In verbose mode, Rust skips whitespace and comments after the `p`.
    private mutating func property() throws -> String {
        skipAllVerboseWhitespace()
        guard let scalar = next() else {
            throw InvalidPattern()
        }
        guard scalar == "{" else {
            guard scalar.properties.isAlphabetic else {
                throw InvalidPattern()
            }
            return "{" + String(scalar) + "}"
        }
        let name = try readBraced()
        guard !name.isEmpty else {
            throw InvalidPattern()
        }
        return "{" + name.replacingOccurrences(of: ":", with: "=") + "}"
    }

    /// The scalar of an escape that stands for one character, such as `\n`, `\x41`, `\u{1F600}` or `\.`.
    private mutating func literalEscape(_ scalar: Unicode.Scalar) throws -> Unicode.Scalar {
        switch scalar {
        case "a": return "\u{07}"
        case "f": return "\u{0C}"
        case "t": return "\t"
        case "n": return "\n"
        case "r": return "\r"
        case "v": return "\u{0B}"
        case "x": return try hexScalar(digits: 2)
        case "u": return try hexScalar(digits: 4)
        case "U": return try hexScalar(digits: 8)
        default:
            // Rust accepts an escape of any ASCII character that is not a letter, a digit, `<` or `>`.
            guard scalar.isASCII, !Self.isASCIIAlphanumeric(scalar), scalar != "<", scalar != ">" else {
                throw InvalidPattern()
            }
            return scalar
        }
    }

    /// A fixed number of hexadecimal digits, or any number of them in braces.
    /// In verbose mode, Rust skips whitespace and comments after the letter and between the digits.
    private mutating func hexScalar(digits count: Int) throws -> Unicode.Scalar {
        skipAllVerboseWhitespace()
        var hex = ""
        if peek() == "{" {
            advance()
            hex = try readBraced()
        } else {
            for index in 0..<count {
                if index > 0 {
                    skipAllVerboseWhitespace()
                }
                guard let scalar = next() else {
                    throw InvalidPattern()
                }
                hex.unicodeScalars.append(scalar)
            }
        }
        guard !hex.isEmpty, hex.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }),
              let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else {
            throw InvalidPattern()
        }
        return scalar
    }

    // MARK: - Groups

    private mutating func openGroup() throws {
        advance()
        // In verbose mode, Rust skips whitespace and comments between `(` and `?`, so `( ?i)` is a flag group.
        skipAllVerboseWhitespace()
        noExpression()
        guard peek() == "?" else {
            // A capture group. Only matching matters, so it does not capture.
            pushGroup("(?:", flags: flags[flags.count - 1])
            return
        }
        advance()
        if peek() == "P" && peek(offset: 1) == "<" {
            advance()
        }
        if peek() == "<" && peek(offset: 1) != "=" && peek(offset: 1) != "!" {
            advance()
            try groupName()
            pushGroup("(?:", flags: flags[flags.count - 1])
            return
        }
        try groupFlags()
    }

    private mutating func pushGroup(_ text: String, flags groupFlags: Flags) {
        groupStarts.append(output.count)
        output.append(text)
        flags.append(groupFlags)
    }

    /// A capture group name: a letter or `_`, then letters, digits, `_`, `.`, `[` or `]`. Names must be unique.
    private mutating func groupName() throws {
        var name = ""
        while let scalar = next(), scalar != ">" {
            let isFirst = name.isEmpty
            let isValid = scalar == "_" || scalar.properties.isAlphabetic
                || (!isFirst && (scalar.properties.numericType != nil || scalar == "." || scalar == "[" || scalar == "]"))
            guard isValid else {
                throw InvalidPattern()
            }
            name.unicodeScalars.append(scalar)
        }
        guard !name.isEmpty, scalars[position - 1] == ">", groupNames.insert(name).inserted else {
            throw InvalidPattern()
        }
    }

    /// `(?flags)` changes the current group. `(?flags:` starts a group. Look-around, atomic groups,
    /// comments and the `R` flag have no safe translation, so they are invalid.
    private mutating func groupFlags() throws {
        var current = flags[flags.count - 1]
        var enabled = "", disabled = ""
        var isNegated = false, lastWasNegation = false, hasFlag = false
        var seen: Set<Unicode.Scalar> = []
        while let scalar = next() {
            switch scalar {
            case ":", ")":
                // Rust rejects a dangling `-` and an empty directive `(?)`.
                guard !lastWasNegation, scalar == ":" || hasFlag else {
                    throw InvalidPattern()
                }
                let icuFlags = enabled + (disabled.isEmpty ? "" : "-" + disabled)
                if scalar == ":" {
                    pushGroup("(?" + icuFlags + ":", flags: current)
                } else {
                    flags[flags.count - 1] = current
                    if !icuFlags.isEmpty {
                        output.append("(?" + icuFlags + ")")
                    }
                }
                return
            case "-":
                guard !isNegated else {
                    throw InvalidPattern()
                }
                isNegated = true
                lastWasNegation = true
            case "i", "m", "s", "x", "u", "U":
                guard seen.insert(scalar).inserted, !(scalar == "u" && isNegated) else {
                    // A repeated flag is invalid. Turning Unicode mode off has no ICU equivalent.
                    throw InvalidPattern()
                }
                hasFlag = true
                lastWasNegation = false
                switch scalar {
                case "i":
                    current.caseInsensitive = !isNegated
                    isNegated ? disabled.unicodeScalars.append(scalar) : enabled.unicodeScalars.append(scalar)
                case "m":
                    current.multiLine = !isNegated
                    isNegated ? disabled.unicodeScalars.append(scalar) : enabled.unicodeScalars.append(scalar)
                case "x":
                    // This translator applies verbose mode, so ICU never sees `x`.
                    current.verbose = !isNegated
                case "u", "U":
                    // Unicode mode is always on in ICU. Swapping greed (`U`) does not change whether a match exists.
                    break
                default:
                    isNegated ? disabled.unicodeScalars.append(scalar) : enabled.unicodeScalars.append(scalar)
                }
            default:
                throw InvalidPattern()
            }
        }
        throw InvalidPattern()
    }

    // MARK: - Character classes

    /// Translates a class starting at `[`, and returns it as an ICU set.
    /// In verbose mode, whitespace can come before and after `^`, and after each leading `-`.
    /// `depth` is 1 for a class that is not inside another class.
    /// `onlyScalar` is the one character of a class that lists only that character, such as `[ﬀ]` or `[a[a]]`.
    private mutating func characterClass(depth: Int = 1) throws -> (set: String, onlyScalar: Unicode.Scalar?) {
        guard depth <= Self.maximumClassNesting else {
            throw InvalidPattern()
        }
        advance()
        skipAllVerboseWhitespace()
        var isNegated = false
        if peek() == "^" {
            advance()
            skipAllVerboseWhitespace()
            isNegated = true
        }
        var operands: [String] = []
        var operators: [String] = []
        var union = ""
        // Track one scalar until another item rules out a singleton.
        var singleScalar: Unicode.Scalar?
        var canBeSingleton = !isNegated
        func record(_ scalar: Unicode.Scalar?) {
            guard canBeSingleton else {
                return
            }
            if let scalar, singleScalar == nil || singleScalar == scalar {
                singleScalar = scalar
            } else {
                singleScalar = nil
                canBeSingleton = false
            }
        }
        // Leading `-` are literals. A `]` right after the opening bracket is also a literal.
        while peek() == "-" {
            advance()
            skipAllVerboseWhitespace()
            union += Self.literal("-")
            record("-")
        }
        if union.isEmpty && peek() == "]" {
            advance()
            union += Self.literal("]")
            record("]")
        }
        while true {
            skipAllVerboseWhitespace()
            guard let scalar = peek() else {
                throw InvalidPattern()
            }
            if scalar == "]" {
                advance()
                break
            }
            if scalar == "[" {
                if let ascii = asciiClass() {
                    union += ascii
                    record(nil)
                } else {
                    let nested = try characterClass(depth: depth + 1)
                    union += nested.set
                    record(nested.onlyScalar)
                }
                continue
            }
            if (scalar == "&" || scalar == "-" || scalar == "~") && peek(offset: 1) == scalar {
                advance(2)
                operands.append(union)
                operators.append(String(scalar) + String(scalar))
                union = ""
                continue
            }
            let range = try classRange()
            union += range.icu
            record(range.onlyScalar)
        }
        guard !operators.isEmpty else {
            return ((isNegated ? "[^" : "[") + union + "]", singleScalar)
        }
        operands.append(union)
        // Rust applies the operators from left to right, and an empty operand is the empty set. ICU has `&&` and `--`,
        // and `A ~~ B` is `(A -- B) | (B -- A)`.
        func operandSet(_ operand: String) -> String {
            operand.isEmpty ? "[^\\x{0}-\\x{10ffff}]" : "[" + operand + "]"
        }
        var set = operandSet(operands[0])
        for (setOperator, operand) in zip(operators, operands.dropFirst()) {
            let right = operandSet(operand)
            if setOperator == "~~" {
                try copyForSymmetricDifference(set.utf8.count + right.utf8.count)
                set = "[[" + set + "--" + right + "][" + right + "--" + set + "]]"
            } else {
                set = "[" + set + setOperator + right + "]"
            }
        }
        return (isNegated ? "[^" + set + "]" : set, nil)
    }

    /// Counts the `count` bytes that one more `~~` copies, or throws if the pattern would copy more than
    /// `maximumSymmetricDifferenceCopy`. It runs before the copy, so the text never grows past the limit.
    private mutating func copyForSymmetricDifference(_ count: Int) throws {
        // The copied total never passes the limit, so the subtraction cannot overflow.
        guard count <= Self.maximumSymmetricDifferenceCopy - symmetricDifferenceCopy else {
            throw InvalidPattern()
        }
        symmetricDifferenceCopy += count
    }

    /// `[:name:]` or `[:^name:]`, the ASCII classes of the Rust dialect. Returns `nil`, without moving, for any other `[`.
    private mutating func asciiClass() -> String? {
        guard peek(offset: 1) == ":" else {
            return nil
        }
        var offset = 2
        let isNegated = peek(offset: offset) == "^"
        if isNegated {
            offset += 1
        }
        var name = ""
        while let scalar = peek(offset: offset), scalar != ":" {
            name.unicodeScalars.append(scalar)
            offset += 1
        }
        guard peek(offset: offset) == ":", peek(offset: offset + 1) == "]", let members = Self.asciiClasses[name] else {
            return nil
        }
        advance(offset + 2)
        return (isNegated ? "[^" : "[") + members + "]"
    }

    /// One item or one range of a class. `onlyScalar` is set for a literal, or a range of one character.
    private mutating func classRange() throws -> (icu: String, onlyScalar: Unicode.Scalar?) {
        let start = try classItem()
        skipAllVerboseWhitespace()
        // `-` before `]` is a literal, and `--` is a set difference. In verbose mode, whitespace can come after `-`.
        guard peek() == "-", let following = peekPastVerboseWhitespace(), following != "]", following != "-" else {
            return (start.icu, start.scalar)
        }
        advance()
        skipAllVerboseWhitespace()
        let end = try classItem()
        guard let lower = start.scalar, let upper = end.scalar, lower.value <= upper.value else {
            throw InvalidPattern()
        }
        return (Self.literal(lower) + "-" + Self.literal(upper), lower == upper ? lower : nil)
    }

    /// One literal or one escape class in a set. `scalar` is set for a literal, which can bound a range.
    private mutating func classItem() throws -> (icu: String, scalar: Unicode.Scalar?) {
        guard let scalar = next() else {
            throw InvalidPattern()
        }
        guard scalar == "\\" else {
            return (Self.literal(scalar), scalar)
        }
        guard let escaped = next() else {
            throw InvalidPattern()
        }
        switch escaped {
        case "d", "D", "w", "W":
            return ("\\" + String(escaped), nil)
        case "s":
            return ("\\p{White_Space}", nil)
        case "S":
            return ("\\P{White_Space}", nil)
        case "p", "P":
            return ("\\" + String(escaped) + (try property()), nil)
        default:
            // Assertions such as `\b` are invalid in a class: `literalEscape` rejects the letters it does not know.
            let literal = try literalEscape(escaped)
            return (Self.literal(literal), literal)
        }
    }

    // MARK: - Scanning

    private func peek(offset: Int = 0) -> Unicode.Scalar? {
        position + offset < scalars.count ? scalars[position + offset] : nil
    }

    private mutating func advance(_ count: Int = 1) {
        position += count
    }

    private mutating func next() -> Unicode.Scalar? {
        let scalar = peek()
        if scalar != nil {
            position += 1
        }
        return scalar
    }

    private mutating func skipWhitespace() {
        while let scalar = peek(), scalar.properties.isWhitespace {
            advance()
        }
    }

    /// Reads up to and including the next `}`, and returns the text before it. In verbose mode, Rust skips whitespace and
    /// comments in braces.
    private mutating func readBraced() throws -> String {
        var text = ""
        while true {
            skipAllVerboseWhitespace()
            guard let scalar = next() else {
                throw InvalidPattern()
            }
            if scalar == "}" {
                return text
            }
            text.unicodeScalars.append(scalar)
        }
    }

    /// In verbose mode, skips one whitespace or one `#` comment and returns `true`.
    private mutating func skipVerboseWhitespace() -> Bool {
        guard flags[flags.count - 1].verbose, let scalar = peek() else {
            return false
        }
        if scalar.properties.isWhitespace {
            advance()
            return true
        }
        if scalar == "#" {
            while let skipped = next(), skipped != "\n" {}
            return true
        }
        return false
    }

    /// In verbose mode, skips all whitespace and `#` comments.
    private mutating func skipAllVerboseWhitespace() {
        while skipVerboseWhitespace() {}
    }

    /// The scalar at `offset`, or in verbose mode, the first one at or after it that is not whitespace or in a comment.
    private func peekPastAllVerboseWhitespace(offset start: Int) -> Unicode.Scalar? {
        var offset = start
        guard flags[flags.count - 1].verbose else {
            return peek(offset: offset)
        }
        while let scalar = peek(offset: offset) {
            if scalar.properties.isWhitespace {
                offset += 1
            } else if scalar == "#" {
                while let skipped = peek(offset: offset), skipped != "\n" {
                    offset += 1
                }
                offset += 1
            } else {
                break
            }
        }
        return peek(offset: offset)
    }

    /// The scalar after the next one. In verbose mode, whitespace and one `#` before it are skipped, but not the rest
    /// of a comment: the Rust parser looks ahead this way to decide whether a `-` in a class starts a range.
    private func peekPastVerboseWhitespace() -> Unicode.Scalar? {
        var offset = 1
        guard flags[flags.count - 1].verbose else {
            return peek(offset: offset)
        }
        var skippedComment = false
        while let scalar = peek(offset: offset), scalar.properties.isWhitespace || (scalar == "#" && !skippedComment) {
            skippedComment = skippedComment || scalar == "#"
            offset += 1
        }
        return peek(offset: offset)
    }

    // MARK: - Output

    /// Word boundaries with ICU's `\w`, which is Rust's: letters, marks, decimal numbers, connector punctuation and join
    /// controls. ICU's `\b` and `\B` skip combining marks and join controls instead.
    private static let wordStart = "(?<!\\w)(?=\\w)"
    private static let wordEnd = "(?<=\\w)(?!\\w)"
    private static let wordBoundary = "(?:" + wordStart + "|" + wordEnd + ")"
    private static let notWordBoundary = "(?:(?<=\\w)(?=\\w)|(?<!\\w)(?!\\w))"

    /// The letters whose full case folding has several characters and whose simple case folding, which Rust uses, has no
    /// other letter: the characters of CaseFolding.txt (Unicode 15) with an F mapping and no C or S mapping to or from
    /// them. `ﬀ` folds fully to `ff`, and simply only to itself. Android uses the same list.
    private static let noSimpleCaseVariant: Set<UInt32> = [
        0x0130, 0x0149, 0x01F0, 0x0587, 0x1E96, 0x1E97, 0x1E98, 0x1E99, 0x1E9A, 0x1F50, 0x1F52, 0x1F54, 0x1F56,
        0x1FB2, 0x1FB4, 0x1FB6, 0x1FB7, 0x1FC2, 0x1FC4, 0x1FC6, 0x1FC7, 0x1FD2, 0x1FD6, 0x1FD7, 0x1FE2, 0x1FE4,
        0x1FE6, 0x1FE7, 0x1FF2, 0x1FF4, 0x1FF6, 0x1FF7, 0xFB00, 0xFB01, 0xFB02, 0xFB03, 0xFB04, 0xFB13, 0xFB14,
        0xFB15, 0xFB16, 0xFB17,
    ]

    private static let asciiClasses: [String: String] = [
        "alnum": "0-9A-Za-z",
        "alpha": "A-Za-z",
        "ascii": "\\x{0}-\\x{7f}",
        "blank": "\\x{9}\\x{20}",
        "cntrl": "\\x{0}-\\x{1f}\\x{7f}",
        "digit": "0-9",
        "graph": "\\x{21}-\\x{7e}",
        "lower": "a-z",
        "print": "\\x{20}-\\x{7e}",
        "punct": "\\x{21}-\\x{2f}\\x{3a}-\\x{40}\\x{5b}-\\x{60}\\x{7b}-\\x{7e}",
        "space": "\\x{9}-\\x{d}\\x{20}",
        "upper": "A-Z",
        "word": "0-9A-Za-z_",
        "xdigit": "0-9A-Fa-f",
    ]

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar) || ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
    }

    /// An ICU literal. Every character except an ASCII letter or digit is escaped, so ICU never reads it as syntax.
    private static func literal(_ scalar: Unicode.Scalar) -> String {
        isASCIIAlphanumeric(scalar) ? String(scalar) : "\\x{" + String(scalar.value, radix: 16) + "}"
    }
}
