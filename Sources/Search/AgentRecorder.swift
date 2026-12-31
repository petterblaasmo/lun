import Foundation

// What an agent did in a tab of its own, step by step, and the same steps
// as a Playwright test (export_test): where it went, what it clicked,
// typed, pressed and chose, the dialogs it answered, what it waited for
// (as expect), and how it set the page up (viewport, emulation, mocks,
// offline), and the loads again that check and the measurements made.
// Only steps that worked are kept.
//
// An element is described as it was just before the step, the way
// Playwright finds one: its test id, else its role and name (and which of
// several), else its label or placeholder, else a CSS path. What was typed
// into a secret field — a password, a card's number, a one-time code — is
// never kept: the test reads it from an environment variable instead.

extension PageScripts {
    /// The element under `key` as Playwright would find it.
    static func locate(key: String, snap: Int, index: Int) -> String {
        call(locateBody, [key, snap, index])
    }

    private static let locateBody = #"""
    (function (key, snap, i) {
      var kept = keptRead(key, snap);
      if (!kept) return JSON.stringify({});
      var el = kept.els[i];
      if (!el || !el.isConnected || turned(kept, i)) return JSON.stringify({});
      var out = { role: role(el), name: name(el), tag: el.tagName.toLowerCase() };
      if (out.name.length >= 160) out.cut = true;
      // A password field has no role in ARIA: Playwright finds it by its label.
      if (el.tagName === 'INPUT' && /^password$/i.test(el.type || '')) out.role = 'password';
      if (secret(el)) out.secret = true;
      if (closedIn(el)) out.closed = true;
      var tid = el.getAttribute('data-testid');
      if (tid && document.querySelectorAll('[data-testid="' + CSS.escape(tid) + '"]').length === 1) out.testId = tid;
      // Of the visible elements with its role and name, which one it is.
      var same = candidates().filter(function (c) {
        return c === el || (visible(c) && role(c) === out.role && name(c) === out.name);
      });
      out.count = same.length;
      out.nth = same.indexOf(el);
      // Where it is on screen, for the mark over it in a tab of yours
      // (AgentMarks).
      var r = el.getBoundingClientRect();
      out.box = [r.left, r.top, r.width, r.height];
      // Whether pressing it sends a form, or says it does: asked about
      // first on a site you chose (AgentAsk).
      var form = el.form || (el.closest && el.closest('form'));
      var kind = (el.getAttribute('type') || (el.tagName === 'BUTTON' ? 'submit' : '')).toLowerCase();
      if (/^(BUTTON|INPUT)$/.test(el.tagName) && form && (kind === 'submit' || kind === 'image')) out.submits = true;
      else if (/^(button|link|menuitem)$/.test(out.role) && out.name.length < 40 &&
               /^(save|submit|send|publish|confirm|pay|buy|place order|delete|post|update)\b/i.test(out.name)) out.submits = true;
      // What a field holds before the step changes it, for the summary an
      // agent leaves (AgentSummary). Never a secret field's.
      if (!out.secret) {
        if (el.tagName === 'SELECT') out.before = el.selectedIndex >= 0 ? squash(el.options[el.selectedIndex].text) : '';
        else if (el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && !/^(checkbox|radio|file|button|submit|reset|image)$/i.test(el.type || '')))
          out.before = String(el.value).slice(0, 300);
        else if (el.isContentEditable) out.before = squash(el.innerText).slice(0, 300);
      }
      if (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) {
        var label = el.labels && el.labels.length ? squash(labelled(el.labels[0])) : '';
        if (label) out.label = label;
        var placeholder = squash(el.getAttribute('placeholder'));
        if (placeholder) out.placeholder = placeholder;
      }
      if (el.getRootNode() === document) {
        if (el.id && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) out.css = '#' + CSS.escape(el.id);
        else {
          var parts = [];
          for (var n = el; n && n !== document.documentElement; n = n.parentElement) {
            var k = 1;
            for (var p = n.previousElementSibling; p; p = p.previousElementSibling) if (p.tagName === n.tagName) k++;
            parts.unshift(n.tagName.toLowerCase() + ':nth-of-type(' + k + ')');
          }
          var path = 'html > ' + parts.join(' > ');
          if (document.querySelector(path) === el) out.css = path;
        }
      }
      return JSON.stringify(out);
    })
    """#
}

enum AgentRecorder {
    /// The most steps kept for one tab.
    static let most = 1000

    /// The roles Playwright's getByRole takes that Lun's reader gives: the
    /// ones it works out from a tag, and any ARIA role a page names itself.
    static let roles: Set<String> = [
        "button", "link", "checkbox", "radio", "switch", "tab", "menuitem", "menuitemcheckbox", "menuitemradio",
        "option", "combobox", "textbox", "searchbox", "slider", "spinbutton", "listbox", "heading", "dialog",
        "alertdialog", "alert", "treeitem", "gridcell",
        "region", "navigation", "main", "banner", "contentinfo", "complementary", "form", "search", "article",
        "list", "listitem", "img", "figure", "table", "row", "cell", "columnheader", "rowheader", "grid", "tree",
        "tablist", "tabpanel", "menu", "menubar", "toolbar", "progressbar", "status", "group", "radiogroup",
        "separator", "scrollbar", "tooltip", "log", "marquee", "timer", "feed", "note", "term", "definition",
    ]

    /// An element step: what was done, to what, with which words. A secret
    /// field's text is never in it.
    static func step(_ verb: String, _ request: [String: Any], at: [String: Any]) -> [String: Any] {
        var out: [String: Any] = ["do": verb, "at": at]
        switch verb {
        case "type":
            if at["secret"] as? Bool == true {
                out["secret"] = true
            } else {
                out["text"] = String((request["text"] as? String ?? "").prefix(10000))
            }
            out["keys"] = request["keys"] as? Bool == true
            out["replace"] = request["replace"] as? Bool ?? true
            out["submit"] = request["submit"] as? Bool == true
        case "select":
            out["value"] = String((request["value"] as? String ?? "").prefix(1000))
        case "tick":
            out["on"] = request["on"] as? Bool == true
        default:
            break
        }
        return out
    }

    // MARK: - as a Playwright test

    /// A JavaScript string: JSON's is one.
    static func string(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else {
            return "''"
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// A regular expression matching `text` anywhere, as Lun's wait_for
    /// matches a url or a title.
    static func containing(_ text: String) -> String {
        "new RegExp(\(string(NSRegularExpression.escapedPattern(for: text))))"
    }

    /// How Playwright finds the element, or nil when nothing names it.
    /// Nor can it find one in a closed shadow root, which Lun reads from
    /// macOS 27 (OwnWorlds).
    static func locator(_ at: [String: Any]) -> String? {
        if at["closed"] as? Bool == true { return nil }
        if let id = at["testId"] as? String, !id.isEmpty { return "page.getByTestId(\(string(id)))" }
        let role = at["role"] as? String ?? "", name = at["name"] as? String ?? ""
        let count = at["count"] as? Int ?? 1, nth = at["nth"] as? Int ?? 0
        if roles.contains(role), !name.isEmpty {
            let exact = at["cut"] as? Bool == true ? "" : ", exact: true"
            let found = "page.getByRole(\(string(role)), { name: \(string(name))\(exact) })"
            return count > 1 && nth >= 0 ? found + ".nth(\(nth))" : found
        }
        if let label = at["label"] as? String, !label.isEmpty { return "page.getByLabel(\(string(label)), { exact: true })" }
        if let placeholder = at["placeholder"] as? String, !placeholder.isEmpty {
            return "page.getByPlaceholder(\(string(placeholder)), { exact: true })"
        }
        if let css = at["css"] as? String, !css.isEmpty { return "page.locator(\(string(css)))" }
        return nil
    }

    /// A key as Lun takes it ("shift+tab", "enter", "a") as Playwright
    /// names it ("Shift+Tab", "Enter", "a").
    static func key(_ spec: String) -> String {
        var parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if spec.hasSuffix("++") { parts = Array(parts.dropLast(2)) + ["+"] }
        let named = ["enter": "Enter", "return": "Enter", "tab": "Tab", "escape": "Escape", "esc": "Escape",
                     "backspace": "Backspace", "delete": "Delete", "arrowup": "ArrowUp", "arrowdown": "ArrowDown",
                     "arrowleft": "ArrowLeft", "arrowright": "ArrowRight", "home": "Home", "end": "End",
                     "pageup": "PageUp", "pagedown": "PageDown", "space": "Space",
                     "shift": "Shift", "alt": "Alt", "opt": "Alt", "option": "Alt", "ctrl": "Control", "control": "Control"]
        return parts.map { named[$0.lowercased()] ?? $0 }.joined(separator: "+")
    }

    /// The steps as a Playwright test file.
    static func playwright(_ steps: [[String: Any]], name: String) -> String {
        var lines: [String] = []
        // Where the last step that could open a dialog begins: a dialog's
        // handler has to be set before it.
        var lastAction = 0
        var secrets = 0
        // The viewport and media as the test has them: a step that changes
        // neither says nothing.
        var viewport = ""
        var shown: [String: String] = [:]
        func setup(_ said: [String]) {
            for line in said {
                if line.hasPrefix("await page.setViewportSize(") {
                    guard line != viewport else { continue }
                    viewport = line
                } else if line.hasPrefix("await page.emulateMedia({ "), line.hasSuffix(" });") {
                    let inner = line.dropFirst("await page.emulateMedia({ ".count).dropLast(" });".count)
                    var changed: [String] = []
                    for option in inner.components(separatedBy: ", ") {
                        guard let colon = option.firstIndex(of: ":") else { continue }
                        let name = String(option[..<colon]), value = String(option[option.index(after: colon)...])
                        if shown[name, default: " null"] != value { changed.append(option) }
                        shown[name] = value
                    }
                    guard !changed.isEmpty else { continue }
                    lines.append("await page.emulateMedia({ \(changed.joined(separator: ", ")) });")
                    continue
                }
                lines.append(line)
            }
        }
        func act(_ line: String) {
            lastAction = lines.count
            lines.append(line)
        }
        for step in steps {
            let at = step["at"] as? [String: Any] ?? [:]
            let found = locator(at)
            switch step["do"] as? String ?? "" {
            case "viewport":
                setup(["await page.setViewportSize({ width: \(step["width"] ?? 1280), height: \(step["height"] ?? 800) });"])
            case "goto":
                act("await page.goto(\(string(step["url"] as? String ?? "")));")
            case "reload":
                act("await page.reload();")
            case "back":
                act("await page.goBack();")
            case "forward":
                act("await page.goForward();")
            case "press":
                act("await page.keyboard.press(\(string(key(step["key"] as? String ?? ""))));")
            case let verb where ["click", "hover", "type", "select"].contains(verb) && found == nil:
                lines.append("// Lun couldn't name the element of this \(verb): \(at["tag"] ?? "an element") \(string(at["name"] as? String ?? "")).")
            case "drag":
                guard let found else {
                    lines.append("// Lun couldn't name the element of this drag.")
                    break
                }
                if let toAt = step["toAt"] as? [String: Any] {
                    if let target = locator(toAt) {
                        act("await \(found).dragTo(\(target));")
                    } else {
                        lines.append("// Lun couldn't name where this drag dropped: \(toAt["tag"] ?? "an element").")
                    }
                } else {
                    let dx = step["dx"] as? Double ?? 0, dy = step["dy"] as? Double ?? 0
                    lines.append("{")
                    lines.append("  const box = await \(found).boundingBox();")
                    lines.append("  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);")
                    lines.append("  await page.mouse.down();")
                    lines.append("  await page.mouse.move(box.x + box.width / 2 + \(dx), box.y + box.height / 2 + \(dy), { steps: 12 });")
                    act("  await page.mouse.up();")
                    lines.append("}")
                }
            case "click":
                act("await \(found!).click();")
            case "hover":
                act("await \(found!).hover();")
            case "tick":
                act("await \(found!).setChecked(\(step["on"] as? Bool == true));")
            case "select":
                act("await \(found!).selectOption(\(string(step["value"] as? String ?? "")));")
            case "type":
                let value: String
                if step["secret"] as? Bool == true {
                    secrets += 1
                    lines.append("// A secret field: what was typed isn't kept. Set LUN_SECRET_\(secrets) to it.")
                    value = "process.env.LUN_SECRET_\(secrets) ?? ''"
                } else {
                    value = string(step["text"] as? String ?? "")
                }
                let replace = step["replace"] as? Bool ?? true
                if step["keys"] as? Bool == true {
                    if replace { lines.append("await \(found!).clear();") }
                    act("await \(found!).pressSequentially(\(value));")
                } else if replace {
                    act("await \(found!).fill(\(value));")
                } else {
                    act("await \(found!).pressSequentially(\(value));")
                }
                if step["submit"] as? Bool == true {
                    act("await \(found!).evaluate((field) => field.form?.requestSubmit());")
                }
            case "dialog":
                let accept = step["accept"] as? Bool ?? true
                let text = (step["text"] as? String).map { string($0) } ?? ""
                let handler = accept ? "page.once('dialog', (dialog) => dialog.accept(\(text)));"
                                     : "page.once('dialog', (dialog) => dialog.dismiss());"
                lines.insert(handler, at: min(lastAction, lines.count))
                lastAction += 1
            case "expect":
                lines.append(contentsOf: expectations(step))
            case "media":
                setup(media(step))
            case "route":
                lines.append(contentsOf: route(step["spec"] as? [String: Any] ?? [:]))
            case "unroute":
                if step["mock"] is String {
                    lines.append("// The agent took one of its mocks away here; take its page.route back to match.")
                } else {
                    lines.append("await page.unrouteAll();")
                }
            case "offline":
                lines.append("await page.context().setOffline(\(step["offline"] as? Bool == true));")
            case "note":
                lines.append("// " + (step["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " "))
            default:
                break
            }
        }
        let body = lines.map { "  " + $0 }.joined(separator: "\n")
        return """
            // Recorded by Lun from what an agent did in a tab of its own.
            import { test, expect } from '@playwright/test';

            test(\(string(name)), async ({ page }) => {
            \(body)
            });

            """
    }

    /// wait_for's condition as expectations.
    static func expectations(_ step: [String: Any]) -> [String] {
        let gone = step["gone"] as? Bool == true
        var out: [String] = []
        let role = step["role"] as? String, name = step["name"] as? String, text = step["text"] as? String
        var element: String?
        if let role, roles.contains(role) {
            element = name.map { "page.getByRole(\(string(role)), { name: \(string($0)) })" } ?? "page.getByRole(\(string(role)))"
        } else if let text {
            element = "page.getByText(\(string(text)))"
        } else if let name {
            element = "page.getByText(\(string(name)))"
        }
        if let element { out.append("await expect(\(element).first()).\(gone ? "toBeHidden" : "toBeVisible")();") }
        if let url = step["url"] as? String {
            out.append("await expect(page).\(gone ? "not." : "")toHaveURL(\(containing(url)));")
        }
        if let title = step["title"] as? String {
            out.append("await expect(page).\(gone ? "not." : "")toHaveTitle(\(containing(title)));")
        }
        return out
    }

    /// emulate's changes: the viewport, and what the page is shown as.
    static func media(_ step: [String: Any]) -> [String] {
        var out: [String] = []
        if let width = step["width"], let height = step["height"] {
            out.append("await page.setViewportSize({ width: \(width), height: \(height) });")
        }
        var options: [String] = []
        if let scheme = step["color_scheme"] as? String {
            options.append("colorScheme: " + (scheme == "none" ? "null" : string(scheme)))
        }
        if let motion = step["reduced_motion"] as? String {
            options.append("reducedMotion: " + (motion == "none" ? "null" : string(motion)))
        }
        if let kind = step["media"] as? String {
            options.append("media: " + (kind == "none" ? "null" : string(kind)))
        }
        if !options.isEmpty { out.append("await page.emulateMedia({ \(options.joined(separator: ", ")) });") }
        if let contrast = step["contrast"] as? String {
            out.append("// The agent showed the page with prefers-contrast: \(contrast) here.")
        }
        if let agent = step["user_agent"] as? String {
            out.append("// The agent changed the user agent here: test.use({ userAgent: \(string(agent)) }) for the whole test.")
        }
        return out
    }

    /// A mock as page.route, its address matched as the page's inspector
    /// matches it (AgentInspectorScript's addMock): /a pattern/ with its
    /// flags, else part of the address.
    static func route(_ spec: [String: Any]) -> [String] {
        let pattern = spec["url"] as? String ?? ""
        let matcher: String
        let literal = try? NSRegularExpression(pattern: "^/(.+)/([dgimsuy]*)$")
        if let found = literal?.firstMatch(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)),
           let body = Range(found.range(at: 1), in: pattern), let flags = Range(found.range(at: 2), in: pattern) {
            let kept = pattern[flags].replacingOccurrences(of: "g", with: "")
            matcher = "new RegExp(\(string(String(pattern[body])))" + (kept.isEmpty ? "" : ", \(string(kept))") + ")"
        } else {
            matcher = "(url) => url.href.includes(\(string(pattern)))"
        }
        var inside: [String] = []
        if let method = spec["method"] as? String {
            inside.append("if (route.request().method() !== \(string(method))) return route.fallback();")
        }
        if let delay = spec["delay"] as? Int, delay > 0 {
            inside.append("await new Promise((resolve) => setTimeout(resolve, \(delay)));")
        }
        if let fail = spec["fail"] as? String {
            let code = ["General": "failed", "AccessControl": "accessdenied", "Cancellation": "aborted", "Timeout": "timedout"][fail] ?? "failed"
            inside.append("await route.abort(\(string(code)));")
        } else {
            var fields = ["status: \(spec["status"] ?? 200)"]
            if let type = spec["mimeType"] as? String { fields.append("contentType: \(string(type))") }
            if let headers = spec["headers"] as? [String: String], !headers.isEmpty {
                let pairs = headers.keys.sorted().map { "\(string($0)): \(string(headers[$0]!))" }
                fields.append("headers: { \(pairs.joined(separator: ", ")) }")
            }
            if let body = spec["body"] as? String {
                if body.utf8.count > 50_000 {
                    inside.append("// The mock's body was \(body.utf8.count) bytes: too long to write here.")
                } else if spec["base64"] as? Bool == true {
                    fields.append("body: Buffer.from(\(string(body)), 'base64')")
                } else {
                    fields.append("body: \(string(body))")
                }
            }
            inside.append("await route.fulfill({ \(fields.joined(separator: ", ")) });")
        }
        let times = (spec["times"] as? Int).map { ", { times: \($0) }" } ?? ""
        return ["await page.route(\(matcher), async (route) => {"] + inside.map { "  " + $0 } + ["}\(times));"]
    }
}
