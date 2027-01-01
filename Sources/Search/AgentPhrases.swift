import Foundation

// What a coding agent does, said for people: "Clicking “Sign in”",
// "Opening fjord.example", "Reading the page". Every tool it can call has a
// phrase, now and once done, and a word for the mark over the element it
// acts on (AgentMarks). A tool's own name (read_page, select_option) is
// for the agent; it is never shown.

enum AgentPhrases {
    /// While it does it: "Clicking “Sign in”".
    static func doing(_ step: LabStep) -> String { phrase(step, done: false) }

    /// Once done, as the steps list says it: "Clicked “Sign in”".
    static func did(_ step: LabStep) -> String { phrase(step, done: true) }

    /// Over the element it acts on, for a moment: "Click", "Type".
    static func mark(_ verb: String) -> String {
        switch name(verb) {
        case "click": "Click"
        case "type": "Type"
        case "tick": "Tick"
        case "select_option": "Choose"
        case "hover": "Point"
        case "drag": "Drag"
        case "attach_file": "Attach"
        case "press": "Press"
        default: "Agent"
        }
    }

    /// What a failed step's code means, for people.
    static func failure(_ code: String) -> String {
        switch code {
        case "timeout": "Took too long"
        case "stale_page", "stale_element", "changed_element", "stale_request": "The page had changed"
        case "person_has_it": "You had the page"
        case "waiting_for_person": "Waited for you"
        case "not_clicked": "Couldn't click it"
        case "not_shown", "not_visible": "It wasn't on screen"
        case "not_found", "no_element": "Couldn't find it"
        case "not_dragged": "Couldn't drag it"
        case "not_yours": "Not a page it may use"
        case "refused_address": "That address isn't allowed"
        case "private": "Private pages are off limits"
        case "declined": "You said no"
        case "cancelled": "Cancelled"
        case "stopped": "Stopped"
        case "js_error": "The page's script failed"
        case "busy": "Lun was busy"
        case "not_allowed": "Not allowed"
        case "asleep": "The page was asleep"
        case "no_tab", "no_window": "The page was gone"
        case "nothing_to_arrange": "There was nothing to arrange"
        case "no_dialog": "There was no dialog"
        case "no_chooser": "There was no file chooser"
        case "not_in_folder", "no_folder": "Not in its folder"
        case "no_password": "No saved password for it"
        case "which_account": "Several accounts to choose from"
        case "no_sign_in": "No sign-in on the page"
        case "not_live": "Not a page signed in as you"
        case "too_large", "too_much", "too_many": "Too much at once"
        case "bad_request", "bad_handle", "bad_key", "bad_text", "bad_condition", "no_verb":
            "Lun couldn't follow the request"
        default:
            "Didn't work (\(code.replacingOccurrences(of: "_", with: " ")))"
        }
    }

    /// The tool's name, from the tool or the verb Lun was sent for it.
    static func name(_ verb: String) -> String {
        let tool = LabSteps.tool(verb)
        return aliases[tool] ?? tool
    }

    /// Verbs Lun is sent under another name than the tool's.
    private static let aliases = [
        "attach": "attach_file", "files": "list_files", "context": "dev_context", "find": "find_in_page",
        "section": "read_section", "status": "view_state", "screenshots": "screenshot", "compare": "compare_screenshot", "fill": "fill_form",
    ]

    private static func phrase(_ step: LabStep, done: Bool) -> String {
        let thing = step.name.map { LabSteps.quoted($0) }
        let place = LabSteps.host(step.target)
        func say(_ now: String, _ then: String) -> String { done ? then : now }
        switch name(step.verb) {
        case "list_tabs": return say("Looking at your tabs", "Looked at your tabs")
        case "arrange_tabs": return say("Asking to arrange your tabs", "Arranged your tabs")
        case "dev_context": return say("Looking at your dev tabs", "Looked at your dev tabs")
        case "list_spaces": return say("Checking your spaces", "Checked your spaces")
        case "list_profiles": return say("Checking your profiles", "Checked your profiles")
        case "open_tab": return place.isEmpty ? say("Opening a page", "Opened a page") : say("Opening \(place)", "Opened \(place)")
        case "show_tab": return say("Asking you to look", "Asked you to look")
        case "hide_tab": return say("Hiding a page", "Hid a page")
        case "sign_in": return say("Filling in your sign-in", "Filled in your sign-in")
        case "close_tab": return say("Closing a page", "Closed a page")
        case "navigate": return place.isEmpty ? say("Going to a page", "Went to a page") : say("Going to \(place)", "Went to \(place)")
        case "back": return say("Going back", "Went back")
        case "forward": return say("Going forward", "Went forward")
        case "read_page": return say("Reading the page", "Read the page")
        case "outline_page": return say("Skimming the page", "Skimmed the page")
        case "read_section": return say("Reading part of the page", "Read part of the page")
        case "find_in_page": return say("Searching the page", "Searched the page")
        case "evaluate": return say("Running a script", "Ran a script")
        case "console_messages": return say("Checking the console", "Checked the console")
        case "network_requests": return say("Checking the network", "Checked the network")
        case "network_request": return say("Looking at a request", "Looked at a request")
        case "storage": return say("Checking the site's storage", "Checked the site's storage")
        case "mock_request": return say("Setting up a test response", "Set up a test response")
        case "clear_mocks": return say("Clearing test responses", "Cleared test responses")
        case "throttle": return say("Changing the network speed", "Changed the network speed")
        case "emulate": return say("Changing the device", "Changed the device")
        case "performance_trace": return say("Measuring speed", "Measured speed")
        case "coverage": return say("Measuring code use", "Measured code use")
        case "lighthouse": return say("Running an audit", "Ran an audit")
        case "check": return say("Checking the page", "Checked the page")
        case "click": return thing.map { say("Clicking \($0)", "Clicked \($0)") } ?? say("Clicking", "Clicked")
        case "hover": return thing.map { say("Pointing at \($0)", "Pointed at \($0)") } ?? say("Pointing", "Pointed")
        case "drag": return thing.map { say("Dragging \($0)", "Dragged \($0)") } ?? say("Dragging", "Dragged")
        case "type": return thing.map { say("Typing in \($0)", "Typed in \($0)") } ?? say("Typing", "Typed")
        case "fill_form": return say("Filling in a form", "Filled in a form")
        case "select_option":
            if let thing, let after = step.after, done { return "Chose \(after) in \(thing)" }
            return thing.map { say("Choosing in \($0)", "Chose in \($0)") } ?? say("Choosing an option", "Chose an option")
        case "attach_file": return say("Attaching a file", "Attached a file")
        case "list_files": return say("Looking at its files", "Looked at its files")
        case "press": return step.target.isEmpty ? say("Pressing a key", "Pressed a key") : say("Pressing \(step.target)", "Pressed \(step.target)")
        case "scroll":
            if step.target.hasPrefix("to ") {
                let end = String(step.target.dropFirst(3))
                return say("Scrolling to the \(end)", "Scrolled to the \(end)")
            }
            return say("Scrolling", "Scrolled")
        case "wait_for": return say("Waiting for the page", "Waited for the page")
        case "pdf": return say("Saving a PDF", "Saved a PDF")
        case "handle_dialog": return say("Answering a dialog", "Answered a dialog")
        case "screenshot": return say("Taking a screenshot", "Took a screenshot")
        case "compare_screenshot": return say("Comparing screenshots", "Compared screenshots")
        case "get_selection": return say("Waiting for you to pick", "Got what you picked")
        case "view_state": return say("Checking what you see", "Checked what you see")
        case "export_test": return say("Writing a test", "Wrote a test")
        case "disconnect": return say("Leaving", "Left")
        default: return say("Working", "Took a step")
        }
    }
}
