/// What runs in WebKit's hidden inspector page for an agent's headless page
/// (AgentInspector): `lunAgent`, beside WebKit's own frontend, which owns
/// the protocol connection, its targets and their process swaps. It sees
/// each event the page sends the frontend, as it comes, and keeps the last
/// console messages and requests until asked. It answers requests with an
/// agent's mocks, holds them for its throttling, and keeps its emulated
/// preferences on each page target WebKit makes. Nothing of it runs in the
/// site's page.
enum AgentInspectorScript {
    static let source = ##"""
(() => {
    if (globalThis.lunAgent)
        return true;
    const connection = typeof InspectorBackend === "undefined" ? null : InspectorBackend.Connection?.prototype;
    if (typeof WI === "undefined" || typeof InspectorFrontendHost === "undefined" ||
        typeof connection?._dispatchEvent !== "function")
        return false;

    // WebKit's own inspector window never comes up for this page: a
    // breakpoint or a pick would otherwise bring it to the front.
    try {
        Object.defineProperty(InspectorFrontendHost, "bringToFront", {configurable: true, value() {}});
    } catch {
        // An older frontend's host may not allow it.
    }

    const most = {messages: 2000, requests: 1000, text: 4000, url: 4000, post: 16384, body: 10 << 20};
    // One count for messages and requests both: `since` reads either.
    let counter = 0;
    const messages = [];
    let messagesDropped = 0;
    const requests = [];
    let requestsDropped = 0;
    // A target's request id → its newest entry. WebKit keeps one id
    // through a request's redirects; each hop is an entry of its own.
    const current = new Map;

    function cut(value, limit = most.text) {
        if (typeof value !== "string")
            return undefined;
        return value.length > limit ? value.slice(0, limit) + "…" : value;
    }

    function keep(list, entry, limit) {
        list.push(entry);
        if (list.length <= limit)
            return 0;
        const gone = list.shift();
        if (gone?.key && current.get(gone.key) === gone)
            current.delete(gone.key);
        return 1;
    }

    // MARK: console

    function frames(trace) {
        const list = Array.isArray(trace) ? trace : trace?.callFrames;
        if (!Array.isArray(list) || !list.length)
            return undefined;
        return list.slice(0, 10).map((frame) => (frame.functionName || "(anonymous)") +
            (frame.url ? " " + cut(frame.url, 500) + ":" + frame.lineNumber + ":" + frame.columnNumber : ""));
    }

    // A logged value as a console would print it on one line.
    function shown(object) {
        if (!object || typeof object !== "object")
            return String(object);
        if (object.type === "string")
            return object.value ?? object.description ?? "";
        if (object.type === "undefined")
            return "undefined";
        if (object.subtype === "null")
            return "null";
        if (["number", "boolean", "bigint", "symbol"].includes(object.type))
            return object.description ?? String(object.value);
        if (object.type === "function")
            return cut(object.description ?? "function", 200);
        const preview = object.preview;
        if (Array.isArray(preview?.properties) && !["error", "node", "regexp", "date"].includes(object.subtype)) {
            const array = object.subtype === "array";
            const inner = preview.properties.map((item) => {
                const value = item.type === "string" ? JSON.stringify(item.value ?? "") : item.value ?? item.subtype ?? item.type;
                return array ? value : item.name + ": " + value;
            });
            if (preview.overflow)
                inner.push("…");
            const name = !array && object.className && object.className !== "Object" ? object.className + " " : "";
            return name + (array ? "[" : "{") + inner.join(", ") + (array ? "]" : "}");
        }
        return object.description ?? object.className ?? object.type;
    }

    // console.log's words: its format string filled in, then the rest.
    function words(message) {
        const parameters = Array.isArray(message.parameters) ? message.parameters.slice() : [];
        if (message.source !== "console-api" || !parameters.length)
            return message.text ?? "";
        let head = [];
        if (parameters[0]?.type === "string") {
            const format = parameters.shift().value ?? "";
            head = [format.replace(/%([sdifoOc%])/g, (all, kind) => {
                if (kind === "%")
                    return "%";
                if (!parameters.length)
                    return all;
                const value = parameters.shift();
                if (kind === "c")
                    return "";
                if (kind === "d" || kind === "i")
                    return value.type === "number" ? String(Math.trunc(value.value)) : "NaN";
                if (kind === "f")
                    return value.type === "number" ? String(value.value) : "NaN";
                return shown(value);
            })];
        }
        return head.concat(parameters.map(shown)).join(" ");
    }

    function noteMessage(message) {
        const entry = {n: ++counter, time: Date.now(), level: message.level ?? "log", source: message.source ?? "other",
            text: cut(words(message)) ?? ""};
        if (message.type && !["log", "result"].includes(message.type))
            entry.type = message.type;
        if (message.url)
            entry.url = cut(message.url, most.url);
        if (message.line) {
            entry.line = message.line;
            entry.column = message.column;
        }
        const stack = frames(message.stackTrace);
        if (stack && (entry.level === "error" || entry.level === "warning" || entry.type === "trace" || entry.type === "assert"))
            entry.stack = stack;
        messagesDropped += keep(messages, entry, most.messages);
    }

    function noteNavigation(frame) {
        if (frame?.parentId || !frame?.url)
            return;
        messagesDropped += keep(messages, {n: ++counter, time: Date.now(), level: "info", source: "navigation",
            text: "Navigated to " + cut(frame.url, most.url)}, most.messages);
    }

    const levels = {debug: 0, log: 1, info: 1, warning: 2, error: 3};

    function needle(text) {
        return typeof text === "string" && text ? text.toLowerCase() : null;
    }

    // The newest `max` of them, as many as fit in `budget` characters: an
    // agent's client cuts a long answer off at its end.
    function newest(list, max, budget) {
        const out = [];
        let used = 0;
        for (let index = list.length - 1; index >= 0 && out.length < max; index--) {
            used += JSON.stringify(list[index]).length;
            if (used > budget && out.length)
                break;
            out.push(list[index]);
        }
        return out.reverse();
    }

    function consoleMessages({since = 0, level = null, max = 100, text = null, budget = 60000} = {}) {
        const floor = levels[level] ?? 0;
        const find = needle(text);
        const matching = messages.filter((entry) => entry.n > since && (levels[entry.level] ?? 1) >= floor &&
            (!find || entry.text.toLowerCase().includes(find) || (entry.url ?? "").toLowerCase().includes(find)));
        const shown = newest(matching, max, budget);
        return {messages: shown, omitted: matching.length - shown.length, dropped: messagesDropped, last: counter};
    }

    // MARK: network

    function key(target, requestId) {
        return (target?.identifier ?? "") + "\n" + requestId;
    }

    function headers(value) {
        if (!value || typeof value !== "object")
            return {};
        const out = {};
        for (const [name, text] of Object.entries(value))
            out[name] = cut(String(text), most.url);
        return out;
    }

    function answered(entry, response) {
        if (!response)
            return;
        entry.status = response.status;
        entry.statusText = cut(response.statusText, 200);
        entry.mimeType = cut(response.mimeType, 200);
        entry.responseHeaders = headers(response.headers);
        if (response.requestHeaders)
            entry.requestHeaders = headers(response.requestHeaders);
        if (["memory-cache", "disk-cache", "service-worker"].includes(response.source))
            entry.cache = response.source;
    }

    function started(params, target) {
        const id = key(target, params.requestId);
        const before = current.get(id);
        if (before && params.redirectResponse) {
            answered(before, params.redirectResponse);
            before.state = "redirected";
            before.redirect = cut(params.request?.url, most.url);
            before.ms = Math.max(0, Math.round((params.timestamp - before.start) * 1000));
        }
        const request = params.request ?? {};
        const entry = {n: ++counter, key: id, requestId: params.requestId, target: target?.identifier ?? null,
            url: cut(request.url, most.url) ?? "", method: request.method ?? "GET", type: params.type ?? "Other",
            state: "pending", time: params.walltime ? Math.round(params.walltime * 1000) : Date.now(),
            start: params.timestamp ?? 0, requestHeaders: headers(request.headers)};
        if (typeof request.postData === "string")
            entry.post = cut(request.postData, most.post);
        const initiator = params.initiator;
        if (initiator?.url)
            entry.initiator = cut(initiator.url, most.url) + (initiator.lineNumber ? ":" + initiator.lineNumber : "");
        else if (initiator?.stackTrace)
            entry.initiator = frames(initiator.stackTrace)?.[0];
        const mocked = mockedEarly.get(id);
        if (mocked) {
            entry.mocked = mocked;
            mockedEarly.delete(id);
        }
        current.set(id, entry);
        requestsDropped += keep(requests, entry, most.requests);
        return entry;
    }

    function finished(params, target) {
        const entry = current.get(key(target, params.requestId));
        if (!entry)
            return;
        entry.state = "done";
        entry.ms = Math.max(0, Math.round(((params.timestamp ?? entry.start) - entry.start) * 1000));
        const metrics = params.metrics;
        if (metrics) {
            if (Number.isFinite(metrics.responseBodyBytesReceived))
                entry.size = metrics.responseBodyBytesReceived;
            if (metrics.requestHeaders)
                entry.requestHeaders = headers(metrics.requestHeaders);
            if (metrics.protocol)
                entry.protocol = cut(metrics.protocol, 40);
            if (metrics.remoteAddress)
                entry.remoteAddress = cut(metrics.remoteAddress, 200);
        }
        entry.size ??= entry.received;
    }

    function failed(params, target) {
        const entry = current.get(key(target, params.requestId));
        if (!entry)
            return;
        entry.state = params.canceled ? "canceled" : "failed";
        entry.error = cut(params.errorText, 500);
        entry.ms = Math.max(0, Math.round(((params.timestamp ?? entry.start) - entry.start) * 1000));
    }

    function fromMemory(params, target) {
        const resource = params.resource ?? {};
        const entry = started({requestId: params.requestId, timestamp: params.timestamp, initiator: params.initiator,
            type: resource.type, request: {url: resource.url, method: "GET"}}, target);
        answered(entry, resource.response);
        entry.cache = "memory-cache";
        entry.state = "done";
        entry.ms = 0;
        if (Number.isFinite(resource.bodySize))
            entry.size = resource.bodySize;
    }

    function row(entry) {
        const out = {id: "r" + entry.n, n: entry.n, method: entry.method, url: entry.url, type: entry.type, state: entry.state};
        for (const name of ["status", "mimeType", "error", "size", "ms", "cache", "redirect", "mocked"]) {
            if (entry[name] != null)
                out[name] = entry[name];
        }
        return out;
    }

    function networkRequests({since = 0, max = 100, text = null, type = null, failed = false, budget = 60000} = {}) {
        const find = needle(text);
        const kind = needle(type);
        const matching = requests.filter((entry) => entry.n > since &&
            (!find || entry.url.toLowerCase().includes(find)) && (!kind || entry.type.toLowerCase() === kind) &&
            (!failed || entry.state === "failed" || (entry.status ?? 0) >= 400)).map(row);
        const shown = newest(matching, max, budget);
        return {requests: shown, omitted: matching.length - shown.length, dropped: requestsDropped, last: counter};
    }

    function targetById(id) {
        if (id == null)
            return null;
        return WI.targetManager?.targetForIdentifier?.(id) ??
            [WI.mainTarget, WI.pageTarget, WI.backendTarget].find((target) => target?.identifier === id) ?? null;
    }

    async function networkRequest(id, body = true) {
        const n = Number(String(id ?? "").replace(/^r/, ""));
        const entry = requests.find((item) => item.n === n);
        if (!entry)
            return null;
        const out = row(entry);
        out.requestHeaders = entry.requestHeaders ?? {};
        if (entry.responseHeaders)
            out.responseHeaders = entry.responseHeaders;
        for (const name of ["statusText", "post", "initiator", "protocol", "remoteAddress"]) {
            if (entry[name] != null)
                out[name] = entry[name];
        }
        if (!body || entry.state !== "done")
            return out;
        const target = targetById(entry.target) ?? WI.pageTarget ?? WI.mainTarget;
        const call = target?.NetworkAgent?.getResponseBody;
        try {
            if (typeof call?.invoke !== "function")
                throw new Error("WebKit gives no response bodies here.");
            const reply = await call.invoke({requestId: entry.requestId});
            const text = typeof reply?.body === "string" ? reply.body : "";
            out.body = text.length > most.body ? text.slice(0, most.body) : text;
            if (text.length > most.body)
                out.bodyCut = true;
            out.base64Encoded = !!reply?.base64Encoded;
        } catch (error) {
            out.bodyError = String(error?.message ?? error).slice(0, 500);
        }
        return out;
    }

    // MARK: mocks, throttling and preferences

    // Every http(s) request of the page, at the request stage, while any
    // mock or throttling is on; each is answered, held or let go here.
    const interceptionRule = {url: "^https?://", stage: "request", isRegex: true, caseSensitive: false};
    const mocks = [];
    let mockCount = 0;
    let conditions = {latency: 0, offline: false};
    // Page.UserPreferenceName → value, kept on every page target.
    const preferences = {};
    // The targets the rule is in, and those this script turned interception
    // on in (WebKit's frontend has it on in the first).
    let armed = new Set;
    let switchedOn = new Set;
    // Requests answered with a mock before their entry was made.
    const mockedEarly = new Map;
    // Requests held for throttling: their timers, and how to let them go.
    const held = new Map;
    const statusTexts = {200: "OK", 201: "Created", 202: "Accepted", 204: "No Content", 301: "Moved Permanently",
        302: "Found", 303: "See Other", 304: "Not Modified", 307: "Temporary Redirect", 308: "Permanent Redirect",
        400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
        409: "Conflict", 410: "Gone", 422: "Unprocessable Content", 429: "Too Many Requests",
        500: "Internal Server Error", 502: "Bad Gateway", 503: "Service Unavailable", 504: "Gateway Timeout"};

    function intercepting() {
        return mocks.length > 0 || conditions.latency > 0 || conditions.offline;
    }

    function pageTargets() {
        const all = Array.from(WI.targetManager?.targets ?? []);
        for (const target of [WI.pageTarget, WI.mainTarget]) {
            if (target && !all.includes(target))
                all.push(target);
        }
        return all.filter((target) => target && !target.isDestroyed && !target.isProvisional &&
            target.hasCommand?.("Network.addInterception"));
    }

    function invoke(target, domain, command, params) {
        const call = target?.[domain + "Agent"]?.[command];
        if (typeof call?.invoke !== "function")
            return Promise.reject(new Error("WebKit does not support " + domain + "." + command + " here."));
        return call.invoke(params);
    }

    // The rule into a target, with interception on.
    function arm(target) {
        if (!intercepting() || !target || target.isDestroyed || armed.has(target.identifier) ||
            !target.hasCommand?.("Network.addInterception"))
            return [];
        armed.add(target.identifier);
        return [switchOn(target), invoke(target, "Network", "addInterception", interceptionRule)];
    }

    // Interception on in a target: refused when it is on already.
    function switchOn(target) {
        return invoke(target, "Network", "setInterceptionEnabled", {enabled: true})
            .then(() => switchedOn.add(target.identifier), () => {});
    }

    // The preferences onto a page target.
    function prefer(target) {
        if (!target || target.isDestroyed || !target.hasCommand?.("Page.overrideUserPreference"))
            return [];
        return Object.entries(preferences).map(([name, value]) => invoke(target, "Page", "overrideUserPreference", {name, value}));
    }

    // A page target WebKit makes for another site's page, in a process of
    // its own, while it is still provisional: the rule goes in before its
    // document asks for anything. WebKit carries interception over to it as
    // on, but it isn't until turned off and on again.
    function provisional(target) {
        if (target?.type !== "page" || target.isDestroyed)
            return;
        if (intercepting() && target.hasCommand?.("Network.addInterception") && !armed.has(target.identifier)) {
            armed.add(target.identifier);
            invoke(target, "Network", "setInterceptionEnabled", {enabled: false}).catch(() => {});
            switchOn(target);
            invoke(target, "Network", "addInterception", interceptionRule).catch(() => {});
        }
        for (const call of prefer(target))
            call.catch(() => {});
    }

    // The page target last heard from. The preferences sent to one while
    // it was provisional don't last: they go again the first time it is
    // heard from committed, as its document starts to load.
    let pageHeard = null;

    function heard(target) {
        if (target?.type !== "page" || target.isProvisional || target.isDestroyed || target.identifier === pageHeard)
            return;
        pageHeard = target.identifier;
        for (const call of [...prefer(target), ...arm(target)])
            call.catch(() => {});
    }

    // WebKit's frontend makes its target manager a moment after its page
    // loads, maybe after this script is in: listened to once it is there.
    let listening = false;

    function listen() {
        const added = WI.TargetManager?.Event?.TargetAdded;
        if (listening || !added || typeof WI.targetManager?.addEventListener !== "function")
            return;
        WI.targetManager.addEventListener(added, (event) => provisional(event?.data?.target), globalThis);
        listening = true;
    }

    function release() {
        for (const {timer, go} of Array.from(held.values())) {
            clearTimeout(timer);
            go();
        }
    }

    async function rearm() {
        if (intercepting()) {
            await Promise.all(pageTargets().flatMap(arm));
            return;
        }
        // Nothing to catch: every held request goes on.
        release();
        const calls = [];
        for (const target of pageTargets()) {
            if (!armed.has(target.identifier))
                continue;
            calls.push(invoke(target, "Network", "removeInterception", interceptionRule).catch(() => {}));
            if (switchedOn.has(target.identifier))
                calls.push(invoke(target, "Network", "setInterceptionEnabled", {enabled: false}).catch(() => {}));
        }
        armed = new Set;
        switchedOn = new Set;
        await Promise.all(calls);
    }

    try {
        listen();
    } catch {
        // A page WebKit moves to another process keeps none of it then.
    }

    function matches(mock, request) {
        if (mock.method && mock.method !== String(request.method ?? "GET").toUpperCase())
            return false;
        const url = String(request.url ?? "");
        return mock.pattern ? mock.pattern.test(url) : url.includes(mock.url);
    }

    // A request the rule caught: answered with a mock, failed while
    // offline, or let go, after the throttling's delay. True when it is
    // this script's, kept from WebKit's frontend.
    function intercepted(message, target) {
        if (message?.method !== "Network.requestIntercepted" || !armed.has(target?.identifier))
            return false;
        const {requestId, request} = message.params ?? {};
        if (typeof requestId !== "string")
            return false;
        const id = key(target, requestId);
        const mock = conditions.offline ? null :
            mocks.find((item) => (item.times == null || item.used < item.times) && matches(item, request ?? {}));
        if (mock) {
            mock.used += 1;
            const entry = current.get(id);
            if (entry)
                entry.mocked = mock.id;
            else
                mockedEarly.set(id, mock.id);
        }
        const go = () => {
            if (!held.has(id) && wait > 0)
                return;
            held.delete(id);
            let call;
            if (conditions.offline || mock?.fail)
                call = invoke(target, "Network", "interceptRequestWithError", {requestId, errorType: mock?.fail ?? "General"});
            else if (mock)
                call = invoke(target, "Network", "interceptRequestWithResponse", {requestId, content: mock.body,
                    base64Encoded: mock.base64, mimeType: mock.mimeType, status: mock.status,
                    statusText: mock.statusText, headers: mock.headers});
            else
                call = invoke(target, "Network", "interceptContinue", {requestId, stage: "request"});
            call.catch(() => invoke(target, "Network", "interceptContinue", {requestId, stage: "request"}).catch(() => {}));
        };
        const wait = conditions.offline ? 0 : conditions.latency + (mock?.delay ?? 0);
        if (wait > 0)
            held.set(id, {timer: setTimeout(go, wait), go});
        else
            go();
        return true;
    }

    function mockRow(mock) {
        const out = {id: mock.id, url: mock.url, used: mock.used};
        for (const name of ["method", "times", "delay"]) {
            if (mock[name])
                out[name] = mock[name];
        }
        if (mock.fail)
            out.fail = mock.fail;
        else
            out.status = mock.status;
        return out;
    }

    async function addMock(spec) {
        const literal = /^\/(.+)\/([dgimsuy]*)$/.exec(spec.url ?? "");
        const pattern = literal ? new RegExp(literal[1], literal[2].replace("g", "")) : null;
        const status = spec.status ?? 200;
        const headers = {...(spec.headers ?? {})};
        if (!Object.keys(headers).some((name) => name.toLowerCase() === "content-type"))
            headers["Content-Type"] = spec.mimeType ?? "text/plain";
        const mock = {id: "m" + ++mockCount, url: spec.url, pattern, method: spec.method ? String(spec.method).toUpperCase() : null,
            status, statusText: statusTexts[status] ?? "", headers, body: spec.body ?? "", base64: !!spec.base64,
            mimeType: spec.mimeType ?? "text/plain", fail: spec.fail ?? null, delay: spec.delay ?? 0,
            times: spec.times ?? null, used: 0};
        mocks.push(mock);
        try {
            await rearm();
        } catch (error) {
            mocks.splice(mocks.indexOf(mock), 1);
            await rearm().catch(() => {});
            throw new Error("WebKit couldn't catch this page's requests: " + (error?.message ?? error));
        }
        return {mock: mockRow(mock), mocks: mocks.map(mockRow)};
    }

    async function clearMocks(id = null) {
        const before = mocks.length;
        for (let index = mocks.length - 1; index >= 0; index--) {
            if (id == null || mocks[index].id === id)
                mocks.splice(index, 1);
        }
        await rearm();
        return {removed: before - mocks.length, mocks: mocks.map(mockRow)};
    }

    async function setConditions({latency = 0, offline = false} = {}) {
        conditions = {latency, offline};
        try {
            await rearm();
        } catch (error) {
            conditions = {latency: 0, offline: false};
            await rearm().catch(() => {});
            throw new Error("WebKit couldn't hold this page's requests: " + (error?.message ?? error));
        }
        return {throttle: {...conditions}};
    }

    async function setPreferences(changes) {
        for (const [name, value] of Object.entries(changes ?? {})) {
            if (value)
                preferences[name] = value;
            else
                delete preferences[name];
        }
        const calls = [];
        for (const target of pageTargets()) {
            if (!target.hasCommand?.("Page.overrideUserPreference"))
                continue;
            for (const [name, value] of Object.entries(changes ?? {}))
                calls.push(invoke(target, "Page", "overrideUserPreference", value ? {name, value} : {name}));
        }
        await Promise.all(calls);
        return {...preferences};
    }

    // MARK: the hook

    function capture(message, target) {
        const params = message?.params ?? {};
        switch (message?.method) {
        case "Console.messageAdded":
            return noteMessage(params.message ?? {});
        case "Console.messageRepeatCountUpdated": {
            const last = messages.at(-1);
            if (last && Number.isFinite(params.count))
                last.repeat = params.count;
            return;
        }
        case "Page.frameNavigated":
            return noteNavigation(params.frame);
        case "Network.requestWillBeSent":
            return void started(params, target);
        case "Network.responseReceived": {
            const entry = current.get(key(target, params.requestId));
            if (entry) {
                answered(entry, params.response);
                if (params.type)
                    entry.type = params.type;
            }
            return;
        }
        case "Network.dataReceived": {
            const entry = current.get(key(target, params.requestId));
            if (entry && Number.isFinite(params.encodedDataLength))
                entry.received = (entry.received ?? 0) + params.encodedDataLength;
            return;
        }
        case "Network.loadingFinished":
            return finished(params, target);
        case "Network.loadingFailed":
            return failed(params, target);
        case "Network.requestServedFromMemoryCache":
            return fromMemory(params, target);
        }
    }

    // Read before WebKit's frontend handles it: the frontend turns parts of
    // a message into its own objects as it goes (a logged value's preview).
    const dispatchEvent = connection._dispatchEvent;
    connection._dispatchEvent = function(message) {
        try {
            listen();
            heard(this.target);
            capture(message, this.target);
        } catch {
            // What is kept for the agent must never stop WebKit's own frontend.
        }
        try {
            if (intercepted(message, this.target))
                return;
        } catch {
            // WebKit's frontend lets the request go on.
        }
        return dispatchEvent.apply(this, arguments);
    };

    // One command to the page's target, answered: it carries them out in
    // order, and its answer comes after every event it sent before.
    async function roundTrip(target) {
        try {
            if (typeof target.ConsoleAgent?.getLoggingChannels?.invoke === "function")
                await target.ConsoleAgent.getLoggingChannels.invoke({});
            else
                await target.PageAgent?.getResourceTree?.invoke({});
        } catch {
            // An answer, even a refusal, came after what was sent before it.
        }
    }

    // Recording, once the page's target has answered a command: the
    // frontend's own, sent as it made the target, turned its console and
    // network on before it.
    async function ready() {
        const target = WI.pageTarget ?? WI.mainTarget;
        if (!target?.NetworkAgent || !target.ConsoleAgent)
            return false;
        listen();
        await roundTrip(target);
        return true;
    }

    // Caught up with the page before a read: what it logged or asked for
    // just now (a click's error, its request) can still be on its way here,
    // most of all once WebKit has slowed this hidden page. A page too busy
    // to answer within a second and a half is read as things are.
    async function caughtUp() {
        const target = WI.pageTarget ?? WI.mainTarget;
        if (!target || target.isDestroyed)
            return;
        await Promise.race([roundTrip(target), new Promise((resolve) => setTimeout(resolve, 1500))]);
    }

    globalThis.lunAgent = Object.freeze({
        ready,
        consoleMessages: async (options) => { await caughtUp(); return consoleMessages(options); },
        networkRequests: async (options) => { await caughtUp(); return networkRequests(options); },
        networkRequest: async (id, body) => { await caughtUp(); return networkRequest(id, body); },
        addMock, clearMocks, mocks: () => mocks.map(mockRow), setConditions, setPreferences,
        preferences: () => ({...preferences}), conditions: () => ({...conditions}),
    });
    return true;
})()
"""##
}
