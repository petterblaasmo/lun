import JavaScriptCore
import XCTest
@testable import Search

/// A redirect rule's regex, split for WebKit (no `|`, no `(?:`), sends every
/// address where the rule as written did: each `\1`–`\9` names the same part
/// of it, or the rule is left whole (#304, #1176).
@available(macOS 15.4, *)
final class RedirectGroupsTests: XCTestCase {
    private static let cover = #"^https://i[19]?\.ytimg\.com/(vi|vi_webp)/([^/]+)/(?:default|hqdefault|mqdefault|sddefault|hq720)(?:_custom_[0-9]+)?\.(jpg|webp)(.*)"#

    /// The shim's own splitting, run on its own: `rules(pattern, substitution)`
    /// gives each piece's pattern and substitution, or null for a rule left
    /// whole.
    private func shim() throws -> JSContext {
        let script = ExtensionShims.script
        let start = try XCTUnwrap(script.range(of: "const expandRegex = "))
        let end = try XCTUnwrap(script.range(of: "// A frame's own request (sub_frame)", range: start.upperBound..<script.endIndex))
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript(String(script[start.lowerBound..<end.lowerBound]) + """
            globalThis.rules = (pattern, substitution) => {
              const rule = { id: 1, action: { type: "redirect", redirect: { regexSubstitution: substitution } }, condition: { regexFilter: pattern } };
              const out = spread("updateDynamicRules", rule, new Set());
              return out[0] === rule ? null : out.map((r) => [r.condition.regexFilter, r.action.redirect.regexSubstitution]);
            };
            """)
        XCTAssertNil(js.exception?.toString())
        return js
    }

    private func rules(_ pattern: String, _ substitution: String) throws -> [[String]]? {
        let js = try shim()
        let out = js.objectForKeyedSubscript("rules")?.call(withArguments: [pattern, substitution])
        XCTAssertNil(js.exception?.toString())
        return out?.toArray() as? [[String]]
    }

    func testAChoiceKeepsItsBrackets() throws {
        XCTAssertEqual(try rules(#"^https?://example\.(com|org)/(.*)"#, #"https://\1.example/\2"#), [
            [#"^https?://example\.(com)/(.*)"#, #"https://\1.example/\2"#],
            [#"^https?://example\.(org)/(.*)"#, #"https://\1.example/\2"#],
        ])
    }

    /// Clickbait Remover for YouTube 2.0's cover rule: `\3` and `\4` come
    /// after the optional part.
    func testNumbersAfterAnOptionalPartMovePastIt() throws {
        let pieces = try XCTUnwrap(try rules(Self.cover, #"https://i.ytimg.com/\1/\2/hq1.\3\4"#))
        XCTAssertEqual(pieces.count, 20, "two folders, five names, two extensions")
        XCTAssertEqual(Set(pieces.map { $0[1] }), [#"https://i.ytimg.com/\1/\2/hq1.\4\5"#])
        XCTAssertFalse(pieces.contains { $0[0].contains("|") || $0[0].contains("(?:") })
    }

    /// `(?:(a)b)?`: the group added opens before the pattern's own first.
    func testAGroupAddedAroundAnotherComesBeforeIt() throws {
        XCTAssertEqual(try rules(#"^x(?:(a)b)?/(c|d)"#, #"\1-\2"#)?.first, [#"^x((a)b)?/(c)"#, #"\2-\3"#])
    }

    /// WebKit writes the word undefined for a group that isn't there, so an
    /// optional one a substitution names is held by one that always is.
    func testAnOptionalGroupThatIsNamedIsAlwaysThere() throws {
        XCTAssertEqual(try rules(#"^(a)(_x)?/(.*)"#, #"\1[\2]\3"#), [[#"^(a)((_x)?)/(.*)"#, #"\1[\2]\4"#]])
        XCTAssertEqual(try rules(#"^(?:www-)?(a)(_x)?/(.*)"#, #"\1[\2]\3"#), [[#"^(www-)?(a)((_x)?)/(.*)"#, #"\2[\3]\5"#]])
        XCTAssertEqual(try rules(#"^(a)(_x)?/(.*)"#, #"\1\3"#), [[#"^(a)(_x)?/(.*)"#, #"\1\3"#]], "not named: as it was written")
    }

    /// Pieces that don't all count the same, or a number past `\9`.
    func testWhatCannotBeNumberedIsLeftWhole() throws {
        XCTAssertNil(try rules(#"^(?:p(?:q)?|r)/(z)"#, #"\1"#))
        XCTAssertNil(try rules(#"^(?:a)?(b)(c)(d)(e)(f)(g)(h)(i)(j|k)"#, #"\9"#))
        // No number in it: nothing to move, so it is still split.
        XCTAssertEqual(try rules(#"^(?:p(?:q)?|r)/(z)"#, "https://example.com/")?.count, 2)
    }

    /// `\\` is a backslash written out, so the digit after it is text.
    func testAWrittenBackslashStaysText() throws {
        XCTAssertEqual(try rules(#"^(?:a)?(b|c)"#, #"\\1\1\0"#)?.first?[1], #"\\1\2\0"#)
    }

    /// Every address, tried against the rule as written and against its
    /// pieces: matched by both or by neither, and sent to the same place by
    /// every piece that matches.
    func testPiecesMatchAndSendAsTheRuleDid() throws {
        let js = try shim()
        let out = js.evaluateScript(#"""
            (() => {
              const hosts = ["i.ytimg.com", "i1.ytimg.com", "i9.ytimg.com", "i2.ytimg.com", "ixytimg.com"];
              const names = ["default", "hqdefault", "mqdefault", "sddefault", "hq720", "maxresdefault", "oardefault", "sardefault", "oar2", "oar4", "hq1"];
              const addresses = [];
              for (const host of hosts) for (const folder of ["vi", "vi_webp", "vi_x"]) for (const name of names)
                for (const custom of ["", "_custom_1", "_custom_23", "_custom_"]) for (const ext of ["jpg", "webp", "png"])
                  for (const query of ["", "?sqp=1&rs=a"]) addresses.push(`https://${host}/${folder}/a_B-1/${name}${custom}.${ext}${query}`);
              for (const a of ["", "ab", "b"]) for (const b of ["c", "d", "e"]) for (const c of ["", "_x"]) addresses.push(`https://n.test/x${a}/${b}${c}`);
              const head = "^https://i[19]?\\.ytimg\\.com/(vi|vi_webp)/([^/]+)/", tail = "\\.(jpg|webp)(.*)", to = "https://i.ytimg.com/\\1/\\2/f.\\3\\4";
              const cases = [
                [head + "(?:default|hqdefault|mqdefault|sddefault|hq720)(?:_custom_[0-9]+)?" + tail, to],
                [head + "(?:oardefault|sardefault|oar[23])(?:_custom_[0-9]+)?" + tail, to],
                [head + "maxresdefault(?:_custom_[0-9]+)?" + tail, to],
                ["^https://n\\.test/x(?:(a)b)?/(c|d)(_x)?$", "[\\2][\\3]"],
                ["^https://n\\.test/x(?:(a)?b)?/(c|d)(?:_x)?$", "[\\2]"],
                ["^https://n\\.test/x(a)?(b)?/(?:c|d)(_x)?$", "[\\1][\\2][\\3]"],
              ];
              // WebKit's word for a group that isn't there, Chrome's nothing.
              const send = (address, pattern, substitution, absent) => {
                const found = new RegExp(pattern).exec(address);
                return found && substitution.replace(/\\([0-9])/g, (_, n) => found[n] === undefined ? absent : found[n]);
              };
              const wrong = [];
              let matched = 0;
              for (const [pattern, substitution] of cases) {
                const pieces = rules(pattern, substitution);
                if (!pieces) { wrong.push("left whole: " + pattern); continue; }
                for (const address of addresses) {
                  const want = send(address, pattern, substitution, "");
                  if (want !== null) matched++;
                  const got = [...new Set(pieces.map((p) => send(address, p[0], p[1], "undefined")).filter((x) => x !== null))];
                  if (JSON.stringify(got) !== JSON.stringify(want === null ? [] : [want])) wrong.push(address + " → " + JSON.stringify(got) + ", not " + want);
                }
              }
              return JSON.stringify({ matched, wrong: wrong.length, first: wrong.slice(0, 5) });
            })()
            """#)?.toString()
        XCTAssertNil(js.exception?.toString())
        let said = try XCTUnwrap(out)
        let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(said.utf8)) as? [String: Any])
        XCTAssertGreaterThan(result["matched"] as? Int ?? 0, 300, said)
        XCTAssertEqual(result["wrong"] as? Int, 0, said)
    }
}
