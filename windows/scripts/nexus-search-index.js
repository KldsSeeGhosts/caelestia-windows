#!/usr/bin/env node
// Builds the Nexus settings search index from the page and row declarations.
//
// The index is derived, not hand-written: it walks PageRegistry/PageCompRegistry
// for the page order, follows each StackPage's literal openSubPage(N) calls for
// sub-page paths, and reads every settings row's static label, subtext, section
// heading and optional `searchKeywords` from the page QML. Detail pages that are
// only opened from a delegate (a selected network, device or app) are skipped.
//
//   node windows/scripts/nexus-search-index.js          write SearchIndex.js
//   node windows/scripts/nexus-search-index.js --check  fail when it is stale
//
// windows/tests/NexusSearch.test.js runs the check and the coverage rules.
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repo = path.resolve(__dirname, "../..");
const adapters = "windows/shell/adapters/modules/nexus";
const output = `${adapters}/SearchIndex.js`;

// Settings row types. Inline components (`component OptionRow: SelectRow`) that
// derive from one of these are resolved per file.
const ROW_TYPES = new Set([
    "ToggleRow", "SelectRow", "StepperRow", "SliderRow", "TextFieldRow", "RowButton", "NavRow",
    "InfoRow", "PopupRow", "DialogRowButton", "DialogSelectButton", "TilingRuleEditor"
]);
// Elements whose children are created per model entry. Rows inside them show
// runtime data (networks, devices, apps) and are not settings, unless the model
// is a static definition list the generator can read (MODEL_SOURCES).
const DYNAMIC_TYPES = new Set(["Repeater", "ListView", "GridView", "Instantiator", "Variants", "ItemList", "NetworkList", "AudioDeviceList"]);
const MODEL_SOURCES = {
    "WindowsSurfaces.surfaceDefinitions": () => loadJsConst("windows/services/keybinds/SurfacePolicy.js", "SURFACES")
        .map(entry => ({ label: entry.label, description: entry.description }))
};

function read(file) {
    return fs.readFileSync(path.join(repo, file), "utf8").replace(/\r\n/g, "\n");
}

function loadJsConst(file, name) {
    const source = read(file).replace(/^\.pragma.*$/m, "").replace(/^\.import.*$/mg, "");
    const context = {};
    vm.createContext(context);
    vm.runInContext(`${source}\nthis.__value = ${name};`, context);
    return JSON.parse(JSON.stringify(context.__value));
}

// ---------------------------------------------------------------------------
// Minimal QML object parser: types, ids, property bindings and children. It
// skips function bodies, signal handlers and JS values by bracket matching.

function stripComments(src) {
    let out = "";
    for (let i = 0; i < src.length; i++) {
        const c = src[i];
        if (c === '"' || c === "'" || c === "`") {
            let j = i + 1;
            while (j < src.length && src[j] !== c) {
                if (src[j] === "\\")
                    j++;
                j++;
            }
            out += src.slice(i, j + 1);
            i = j;
        } else if (c === "/" && src[i + 1] === "/") {
            while (i < src.length && src[i] !== "\n")
                i++;
            out += "\n";
        } else if (c === "/" && src[i + 1] === "*") {
            const end = src.indexOf("*/", i + 2);
            out += src.slice(i, end + 2).replace(/[^\n]/g, " ");
            i = end + 1;
        } else {
            out += c;
        }
    }
    return out;
}

// Returns the index just past the balanced group that opens at `i`.
function skipGroup(src, i) {
    const pairs = { "{": "}", "(": ")", "[": "]" };
    const stack = [];
    for (; i < src.length; i++) {
        const c = src[i];
        if (c === '"' || c === "'" || c === "`") {
            let j = i + 1;
            while (j < src.length && src[j] !== c) {
                if (src[j] === "\\")
                    j++;
                j++;
            }
            i = j;
        } else if (pairs[c]) {
            stack.push(pairs[c]);
        } else if (c === stack[stack.length - 1]) {
            stack.pop();
            if (!stack.length)
                return i + 1;
        }
    }
    throw new Error("unbalanced group");
}

// Reads a binding value from `i` to the end of its statement.
function readValue(src, i) {
    const start = i;
    for (;;) {
        while (i < src.length && src[i] !== "\n" && src[i] !== ";" && src[i] !== "}") {
            const c = src[i];
            if (c === "{" || c === "(" || c === "[" || c === '"' || c === "'" || c === "`") {
                i = c === '"' || c === "'" || c === "`" ? skipString(src, i) : skipGroup(src, i);
            } else {
                i++;
            }
        }
        // Multi-line ternaries and operator continuations.
        const rest = src.slice(i).match(/^\n\s*(\?|:(?!\s*\w+\s*:)|&&|\|\||\+|-|\.|\*)/);
        const trailing = src.slice(start, i).trimEnd().match(/(\?|:|&&|\|\||\+|-|\*|,|=>)$/);
        if (src[i] === "\n" && (rest || trailing)) {
            i++;
            continue;
        }
        return { value: src.slice(start, i).trim(), end: i };
    }
}

function skipString(src, i) {
    const q = src[i];
    let j = i + 1;
    while (j < src.length && src[j] !== q) {
        if (src[j] === "\\")
            j++;
        j++;
    }
    return j + 1;
}

// Parses an object body starting just after `{`. Returns { node, end }.
function parseBody(src, i, type) {
    const node = { type, props: {}, children: [], components: {} };
    for (;;) {
        while (i < src.length && /[\s;,]/.test(src[i]))
            i++;
        if (i >= src.length)
            throw new Error(`unterminated ${type}`);
        if (src[i] === "}")
            return { node, end: i + 1 };

        const rest = src.slice(i);
        let m;
        if ((m = rest.match(/^component\s+(\w+)\s*:\s*([\w.]+)\s*\{/))) {
            const body = parseBody(src, i + m[0].length, m[2]);
            body.node.componentName = m[1];
            node.components[m[1]] = body.node;
            i = body.end;
        } else if ((m = rest.match(/^function\b[^{]*/))) {
            i = skipGroup(src, i + m[0].length);
        } else if ((m = rest.match(/^signal\b[^\n]*/))) {
            i += m[0].length;
        } else if ((m = rest.match(/^(?:(?:default|required|readonly)\s+)*property\s+[\w.<>]+\s+(\w+)\s*(:)?/))) {
            i += m[0].length;
            if (m[2])
                i = bindValue(src, i, node, m[1]);
        } else if ((m = rest.match(/^(?:[A-Z]\w*\s+on\s+[\w.]+|[\w.]*[A-Z]\w*)\s*\{/))) {
            const childType = m[0].replace(/\s*\{$/, "").split(/\s+/)[0];
            const body = parseBody(src, i + m[0].length, childType);
            node.children.push(body.node);
            i = body.end;
        } else if ((m = rest.match(/^([\w.]+)\s*:\s*/))) {
            i = bindValue(src, i + m[0].length, node, m[1]);
        } else {
            throw new Error(`cannot parse ${type} near: ${rest.slice(0, 60)}`);
        }
    }
}

function bindValue(src, i, node, name) {
    while (src[i] === " " || src[i] === "\t")
        i++;
    const objectValue = src.slice(i).match(/^([A-Z][\w.]*)\s*\{/);
    if (objectValue) {
        const body = parseBody(src, i + objectValue[0].length, objectValue[1]);
        body.node.binding = name;
        node.children.push(body.node);
        return body.end;
    }
    if (src[i] === "[" && /^\[\s*[A-Z]\w*\s*\{/.test(src.slice(i))) {
        // list<Component>/list<MenuItem> values: parse the elements as children.
        let j = i + 1;
        const list = { type: "#list", binding: name, props: {}, children: [], components: {} };
        for (;;) {
            while (/[\s,]/.test(src[j]))
                j++;
            if (src[j] === "]")
                break;
            const el = src.slice(j).match(/^([A-Z][\w.]*)\s*\{/);
            const body = parseBody(src, j + el[0].length, el[1]);
            list.children.push(body.node);
            j = body.end;
        }
        node.children.push(list);
        return j + 1;
    }
    const { value, end } = readValue(src, i);
    node.props[name] = value;
    return end;
}

function parseQml(file) {
    return parseQmlSource(read(file));
}

function parseQmlSource(text) {
    const src = stripComments(text.replace(/\r\n/g, "\n"));
    const start = src.search(/^[ \t]*[A-Z][\w.]*\s*\{/m);
    const type = src.slice(start).match(/^\s*([A-Z][\w.]*)/)[1];
    return parseBody(src, src.indexOf("{", start) + 1, type).node;
}

// ---------------------------------------------------------------------------
// String extraction

const TR = /Tr\.tr\(\s*"((?:[^"\\]|\\.)*)"\s*\)|Tr\.trCtx\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*\)/g;

function unescape(s) {
    return JSON.parse(`"${s}"`);
}

// Format placeholders are dropped: "Show all networks (%1)" -> "Show all networks".
function clean(text) {
    return text.replace(/\s*\(?%\d\)?/g, "").replace(/\s+/g, " ").trim();
}

// A label or subtext is static when it is exactly one Tr call or literal,
// optionally formatted with .arg().
function staticText(value) {
    if (!value)
        return null;
    const bare = value.replace(/(\.arg\([^()]*(\([^()]*\)[^()]*)*\))+$/, "");
    let m = bare.match(/^Tr\.tr\(\s*"((?:[^"\\]|\\.)*)"\s*\)$/);
    if (m)
        return { text: clean(unescape(m[1])), formatted: /%\d/.test(m[1]) };
    m = bare.match(/^Tr\.trCtx\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*"((?:[^"\\]|\\.)*)"\s*\)$/);
    if (m)
        return { text: clean(unescape(m[1])), ctx: unescape(m[2]), formatted: /%\d/.test(m[1]) };
    m = bare.match(/^"((?:[^"\\]|\\.)*)"$/);
    if (m)
        return { text: unescape(m[1]), literal: true };
    return null;
}

function trStrings(value) {
    const out = [];
    for (const m of (value ?? "").matchAll(TR))
        out.push(m[1] !== undefined ? { text: unescape(m[1]) } : { text: unescape(m[2]), ctx: unescape(m[3]) });
    return out;
}

// A description may also be one Tr string shown under a condition
// (`x ? Tr.tr(...) : ""`). Status values chosen between strings are not
// descriptions of the setting and are left out.
function descriptionText(value) {
    const fixed = staticText(value);
    if (fixed)
        return fixed.formatted ? null : fixed;
    const strings = trStrings(value);
    if (strings.length !== 1 || !/(\?|:)\s*""/.test(value.replace(TR, "")))
        return null;
    return /%\d/.test(strings[0].text) ? null : strings[0];
}

// A label that switches between actions ("Show shortcuts"/"Hide shortcuts")
// is indexed under its shortest form; the alternatives become keywords.
function labelText(value) {
    const fixed = staticText(value);
    if (fixed)
        return { label: fixed, alternatives: [] };
    const strings = trStrings(value).map(s => ({ ...s, text: clean(s.text) }));
    if (!strings.length)
        return { label: null, alternatives: [] };
    const label = strings.reduce((best, s) => s.text.length < best.text.length ? s : best);
    return { label, alternatives: strings.filter(s => s !== label).map(s => s.text) };
}

// ---------------------------------------------------------------------------
// Page discovery

function findPageFile(type) {
    const roots = [`${adapters}/pages`, "modules/nexus/pages", `${adapters}/common`, "modules/nexus/common"];
    for (const root of roots) {
        const hit = walk(root).find(file => path.basename(file) === `${type}.qml`);
        if (hit)
            return hit;
    }
    return null;
}

function walk(dir) {
    const abs = path.join(repo, dir);
    if (!fs.existsSync(abs))
        return [];
    return fs.readdirSync(abs, { withFileTypes: true }).flatMap(entry =>
        entry.isDirectory() ? walk(`${dir}/${entry.name}`) : [`${dir}/${entry.name}`]);
}

function registryPages() {
    const registry = parseQml(`${adapters}/PageRegistry.qml`);
    const list = registry.props.pages;
    // PageRegistry is a JS array of object literals; evaluate it with a Tr stub
    // that records the source strings.
    const context = { Tr: { tr: s => s, trCtx: s => s } };
    vm.createContext(context);
    return vm.runInContext(`(${list})`, context);
}

function stackPages() {
    const registry = parseQml(`${adapters}/PageCompRegistry.qml`);
    const comps = registry.children.find(child => child.binding === "pageComps");
    return comps.children.map(comp => {
        const stack = comp.children[0];
        if (!stack || stack.type !== "StackPage")
            return null;
        return stack.children.filter(child => child.type === "Component").map(child => child.children[0].type);
    });
}

// ---------------------------------------------------------------------------
// Row collection

function rowLabel(node) {
    return node.props.text ?? node.props.label;
}

function collect(file) {
    return collectSource(read(file));
}

// Staged QML types by name, adapters first, for following a page into the
// components it declares (WallpaperEngineSettings carries its own rows).
let stagedTypes = null;
function stagedType(type) {
    if (!stagedTypes) {
        stagedTypes = new Map();
        const manifest = JSON.parse(read("windows/shell/sources.json"));
        const sources = Object.keys(manifest).filter(file => file.endsWith(".qml"))
            .sort((a, b) => Number(b.startsWith("windows/")) - Number(a.startsWith("windows/")));
        for (const file of sources) {
            const name = path.basename(manifest[file], ".qml");
            if (!stagedTypes.has(name))
                stagedTypes.set(name, file);
        }
    }
    return stagedTypes.get(type) ?? null;
}

const DECLARES_ROWS = new RegExp(`^\\s*(${[...ROW_TYPES, "SectionHeader"].join("|")})\\s*\\{`, "m");

// Rows, sub-page title and openSubPage edges of one page source. Components
// the page declares are followed when their source declares rows.
function collectSource(text, seen = new Set()) {
    const root = parseQmlSource(text);
    const aliases = {};
    const result = { title: staticText(root.props.title)?.text ?? null, rows: [], edges: [] };
    const resolve = type => aliases[type] ?? type;

    function scanEdges(node, dynamic) {
        for (const value of Object.values(node.props)) {
            for (const m of value.matchAll(/openSubPage\(\s*(\d+)\s*\)/g))
                result.edges.push({ to: Number(m[1]), dynamic });
        }
    }

    function visit(node, state) {
        for (const [name, comp] of Object.entries(node.components)) {
            aliases[name] = resolve(comp.type);
            visit(comp, { ...state, inComponent: true });
        }
        const type = resolve(node.type);
        scanEdges(node, state.dynamic);
        if (node.type === "SectionHeader") {
            state.section.text = staticText(node.props.text)?.text ?? null;
            return;
        }
        if (ROW_TYPES.has(type) && !state.inComponent) {
            const opens = Object.values(node.props).join("\n").match(/openSubPage\(\s*(\d+)\s*\)/);
            result.rows.push({ node, type, dynamic: state.dynamic, model: state.model, section: state.section.text,
                opens: opens ? Number(opens[1]) : null });
        }
        if (!ROW_TYPES.has(type) && !DYNAMIC_TYPES.has(type) && !(type in aliases) && !seen.has(type)) {
            const file = stagedType(type);
            if (file && DECLARES_ROWS.test(read(file))) {
                seen.add(type);
                visit(parseQml(file), state);
                seen.delete(type);
            }
        }
        let child = state;
        if (DYNAMIC_TYPES.has(type)) {
            const model = node.props.model;
            child = { ...state, dynamic: !(model in MODEL_SOURCES), model: model in MODEL_SOURCES ? model : state.model };
        }
        for (const c of node.children)
            visit(c, child);
    }

    visit(root, { dynamic: false, inComponent: false, model: null, section: { text: null } });
    return result;
}

function entryFor(row, pageIdx, route) {
    const p = row.node.props;
    const { label, alternatives } = labelText(rowLabel(row.node));
    const description = descriptionText(p.subtext);
    const declared = trStrings(p.searchKeywords).concat(staticText(p.searchKeywords)?.literal ? [staticText(p.searchKeywords)] : []);
    const keywords = declared.map(k => k.text).concat(alternatives);
    return {
        page: pageIdx,
        path: route.path,
        trail: route.trail,
        section: row.section,
        label: label?.text ?? row.section,
        labelCtx: label?.ctx,
        description: description?.text ?? "",
        descriptionCtx: description?.ctx,
        keywords,
        key: (p.objectName && staticText(p.objectName)?.text) || ""
    };
}

// A settings row must be findable: a static label, a section heading to stand
// in for it, or declared searchKeywords.
function rowProblem(entry) {
    return entry.label || entry.keywords.length ? null : "has no static label, section heading or searchKeywords";
}

function build() {
    const pages = registryPages();
    const stacks = stackPages();
    const rows = [];
    const problems = [];
    pages.forEach((page, pageIdx) => {
        if (page.hidden || !stacks[pageIdx])
            return;
        const files = stacks[pageIdx].map(type => {
            const file = findPageFile(type);
            if (!file)
                throw new Error(`page component ${type} has no source file`);
            return { file, info: collect(file) };
        });
        // Breadth-first over static openSubPage edges from the root sub-page.
        const routes = new Map([[0, { path: [], trail: [] }]]);
        const queue = [0];
        while (queue.length) {
            const from = queue.shift();
            for (const edge of files[from].info.edges) {
                if (edge.dynamic || routes.has(edge.to) || !files[edge.to])
                    continue;
                const parent = routes.get(from);
                const title = files[edge.to].info.title;
                routes.set(edge.to, { path: parent.path.concat(edge.to), trail: parent.trail.concat(title ? [title] : []) });
                queue.push(edge.to);
            }
        }
        const covered = new Set([0]);
        for (const [idx, route] of [...routes].sort((a, b) => a[0] - b[0])) {
            const { file, info } = files[idx];
            for (const row of info.rows) {
                if (row.dynamic)
                    continue;
                if (row.model) {
                    for (const item of MODEL_SOURCES[row.model]()) {
                        const entry = entryFor(row, pageIdx, route);
                        rows.push({ ...entry, label: item.label, labelCtx: undefined, description: item.description ?? "", source: file });
                    }
                    continue;
                }
                const entry = entryFor(row, pageIdx, route);
                const problem = rowProblem(entry);
                if (problem)
                    problems.push(`${file}: ${row.type} ${problem}`);
                if (!entry.label)
                    entry.label = entry.keywords[0] ?? "";
                // A row that opens a sub-page leads to that page, not to itself.
                const target = row.opens !== null ? routes.get(row.opens) : null;
                if (target) {
                    covered.add(row.opens);
                    entry.path = target.path;
                    entry.key = "";
                    entry.kind = "page";
                }
                rows.push({ ...entry, source: file });
            }
        }
        // Sub-pages reached from something other than a row (a button) are
        // indexed by their title.
        for (const [idx, route] of routes) {
            const { file, info } = files[idx];
            if (covered.has(idx) || !info.title)
                continue;
            rows.push({ page: pageIdx, path: route.path, trail: route.trail.slice(0, -1), section: "", label: info.title,
                description: "", keywords: [], kind: "page", source: file });
        }
    });
    // Rows that share a page, path and label (for example the include and
    // exclude rule editors under one heading) become one result.
    const merged = [];
    for (const row of rows) {
        // A shared component (WallpaperDisplays) on two sub-pages of one page
        // is listed once, at its first route.
        const same = merged.find(other => other.page === row.page && other.label === row.label && other.section === row.section
            && (other.path.join() === row.path.join() || (row.key && other.key === row.key)));
        if (same) {
            same.keywords = same.keywords.concat(row.keywords.filter(k => !same.keywords.includes(k)));
            same.description = same.description || row.description;
        } else {
            merged.push(row);
        }
    }
    return { rows: merged, problems };
}

function render(rows) {
    const clean = rows.map(row => {
        const out = { page: row.page, path: row.path, trail: row.trail, section: row.section ?? "", label: row.label };
        if (row.labelCtx)
            out.labelCtx = row.labelCtx;
        out.description = row.description;
        if (row.descriptionCtx)
            out.descriptionCtx = row.descriptionCtx;
        out.keywords = row.keywords;
        if (row.kind)
            out.kind = row.kind;
        if (row.key)
            out.key = row.key;
        return out;
    });
    return [
        ".pragma library",
        "",
        "// Generated by windows/scripts/nexus-search-index.js from the Nexus page",
        "// and row declarations. Do not edit; add `searchKeywords` to the row and",
        "// rerun the script. Strings are untranslated source text for Tr.tr().",
        "",
        "var rows = [",
        clean.map(row => `    ${JSON.stringify(row)}`).join(",\n"),
        "];",
        ""
    ].join("\n");
}

module.exports = { build, render, output, parseQmlSource, collectSource, entryFor, rowProblem };

if (require.main === module) {
    const { rows, problems } = build();
    for (const problem of problems)
        console.error(problem);
    const text = render(rows);
    const target = path.join(repo, output);
    if (process.argv.includes("--check")) {
        const current = fs.existsSync(target) ? fs.readFileSync(target, "utf8").replace(/\r\n/g, "\n") : "";
        if (current !== text) {
            console.error(`${output} is stale; run node windows/scripts/nexus-search-index.js`);
            process.exit(1);
        }
    } else {
        fs.writeFileSync(target, text);
        console.log(`${rows.length} rows -> ${output}`);
    }
    if (problems.length)
        process.exit(1);
}
