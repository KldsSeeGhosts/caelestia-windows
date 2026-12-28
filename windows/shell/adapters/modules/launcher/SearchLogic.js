.pragma library

// Pure ranking and grouping for the launcher's unified search. No QML types,
// file access or provider calls: UnifiedSearch.qml passes the results in.

var SCOPES = ["all", "apps", "files", "windows", "clipboard", "commands"];

// The order of sections whose best matches are equally good.
var SECTION_ORDER = ["answer", "app", "file", "window", "command", "clip"];

// Rows per section in the All scope.
var ALL_LIMITS = { app: 4, file: 6, window: 3, command: 3 };

var MAX_FILE_ROWS = 60;

// "search" is the unified view. "apps" is the original list, which keeps the
// action prefix modes and the @ field filters.
function modeForText(text, actionPrefix, specialPrefix) {
    if (actionPrefix && text.startsWith(actionPrefix))
        return "apps";
    if (specialPrefix && text.startsWith(specialPrefix)
            && /^[icdewgkt] $/.test(text.slice(specialPrefix.length, specialPrefix.length + 2)))
        return "apps";
    return "search";
}

function nextScope(scope, delta) {
    const at = Math.max(0, SCOPES.indexOf(scope));
    return SCOPES[(at + delta + SCOPES.length) % SCOPES.length];
}

// The words that match names. Filters such as ext:pdf belong to Arke.
function terms(query) {
    return String(query || "").toLowerCase().replace(/"/g, " ").split(/\s+/)
        .filter(word => word.length > 0 && !isFilter(word));
}

function isFilter(word) {
    return /^!?[a-z]{2,}:/i.test(word);
}

function hasFilter(query) {
    return String(query || "").split(/\s+/).some(isFilter);
}

function initials(name) {
    return name.split(/[^\p{L}\p{N}]+/u).map(word => word.charAt(0)).join("");
}

// How well a name matches: 5 exact, 4 prefix, 3 start of a word or initials,
// 2 anywhere, 1 every word somewhere, 0 not literally.
function matchTier(name, query) {
    const words = terms(query);
    const value = String(name || "").toLowerCase();
    if (words.length === 0 || value.length === 0)
        return 0;
    const phrase = words.join(" ");
    const dot = value.lastIndexOf(".");
    if (value === phrase || (dot > 0 && value.slice(0, dot) === phrase))
        return 5;
    const at = value.indexOf(phrase);
    if (at === 0)
        return 4;
    if (at > 0 && !/[\p{L}\p{N}]/u.test(value.charAt(at - 1)))
        return 3;
    if (phrase.length > 1 && words.length === 1 && initials(value).startsWith(phrase))
        return 3;
    if (at > 0)
        return 2;
    return words.every(word => value.includes(word)) ? 1 : 0;
}

// `items` arrive in the app search's own order. Better literal matches come
// first, then the apps that are launched most, then that order.
function rankApps(items, query, scope) {
    const ranked = items.map((item, order) => ({
        id: item.id,
        entry: item.entry,
        name: item.name,
        frequency: item.frequency || 0,
        tier: matchTier(item.name, query),
        order: order
    }));
    if (terms(query).length === 0)
        return ranked;
    ranked.sort((a, b) => b.tier - a.tier || b.frequency - a.frequency || a.order - b.order);
    if (scope !== "all")
        return ranked;
    // Scattered letters match a lot of names. Beside other results they are
    // only worth showing when no app matches literally.
    const literal = ranked.filter(item => item.tier > 0);
    return literal.length > 0 ? literal : ranked.slice(0, 2);
}

function fileName(path) {
    const parts = String(path || "").split(/[\\/]/).filter(part => part.length > 0);
    return parts.length > 0 ? parts[parts.length - 1] : "";
}

function parentFolder(path) {
    const value = String(path || "").replace(/\//g, "\\").replace(/\\+$/, "");
    const slash = value.lastIndexOf("\\");
    if (slash < 0)
        return "";
    return slash === 2 ? value.slice(0, 3) : value.slice(0, slash);
}

// Machine-made folders hold most files on a developer's disk but are rarely
// what a name search is for. They move down; nothing is hidden.
function folderPenalty(path) {
    const value = "\\" + String(path || "").replace(/\//g, "\\").toLowerCase();
    if (/\\(node_modules|\.git|\.pnpm-store|__pycache__|site-packages|\.venv|\.cache|\$recycle\.bin|winsxs)\\/.test(value)
            || /^\\[a-z]:\\windows\\/.test(value))
        return 220;
    if (/\\(appdata|programdata)\\/.test(value))
        return 160;
    if (/^\\[a-z]:\\program files( \(x86\))?\\/.test(value))
        return 90;
    return 0;
}

function recencyBonus(modified, now) {
    if (!(modified > 0) || modified > now + 86400000)
        return 0;
    const days = (now - modified) / 86400000;
    return days < 1 ? 60 : days < 7 ? 45 : days < 30 ? 30 : days < 365 ? 10 : 0;
}

function rankFiles(hits, query, now) {
    const seen = {};
    const ranked = [];
    for (let i = 0; i < hits.length; i++) {
        const hit = hits[i];
        const path = String(hit.path || "");
        const id = path.toLowerCase();
        if (!path || seen[id])
            continue;
        seen[id] = true;
        const name = fileName(path);
        const tier = matchTier(name, query);
        const depth = Math.max(0, path.split(/[\\/]/).length - 3);
        ranked.push({
            path: path,
            name: name || path,
            folder: parentFolder(path),
            isDir: hit.isDir === true,
            size: hit.size,
            modified: hit.modified || 0,
            tier: tier,
            score: tier * 50 + recencyBonus(hit.modified, now) - folderPenalty(path)
                - Math.min(depth, 12) * 2 - i * 0.05
        });
    }
    ranked.sort((a, b) => b.score - a.score);
    return ranked.slice(0, MAX_FILE_ROWS);
}

// The rows of the last reply that still fit while the next one is on its way.
function staleFiles(hits, hitsQuery, query) {
    if (hitsQuery === query)
        return hits;
    if (hasFilter(query) || hasFilter(hitsQuery))
        return [];
    const words = terms(query);
    if (words.length === 0)
        return [];
    return hits.filter(hit => {
        const name = fileName(hit.path).toLowerCase();
        return words.every(word => name.includes(word));
    });
}

// One letter matches millions of names, so it searches files only when the
// Files scope asks for them.
function wantsFiles(query, scope) {
    const text = String(query || "").trim();
    if (scope === "files")
        return text.length > 0;
    return scope === "all" && text.length > 1;
}

function rankWindows(windows, query) {
    const words = terms(query);
    if (hasFilter(query))
        return [];
    return windows.map((window, order) => ({
        window: window,
        order: order,
        tier: words.length === 0 ? 0
            : Math.max(matchTier(window.title, query),
                words.every(word => `${window.title} ${window.appId}`.toLowerCase().includes(word)) ? 1 : 0)
    })).filter(item => words.length === 0 || item.tier > 0)
        .sort((a, b) => b.tier - a.tier || a.order - b.order);
}

function rankCommands(commands, query) {
    const words = terms(query);
    if (hasFilter(query))
        return [];
    return commands.map((command, order) => ({
        command: command,
        order: order,
        tier: words.length === 0 ? 0
            : Math.max(matchTier(command.name, query),
                words.every(word => `${command.name} ${command.desc}`.toLowerCase().includes(word)) ? 1 : 0)
    })).filter(item => words.length === 0 || item.tier > 0)
        .sort((a, b) => b.tier - a.tier || a.order - b.order);
}

// Whether the text is meant as arithmetic. A lone number, a date and a name
// with a dash are not.
function looksLikeMath(text) {
    const value = String(text || "").trim();
    return /\d/.test(value) && /[+\-*\/%^(]/.test(value.slice(1))
        && !/^\d{1,4}([-\/.])\d{1,2}\1\d{1,4}$/.test(value)
        && !/[+\-*\/%^(]$/.test(value);
}

// sections: [{ kind, title, rows: [{ key, tier, ... }] }]. Returns the ordered
// row keys and the rows by key. In All, a section with a strong match moves
// above sections that only match loosely.
function compose(sections, scope, query) {
    const all = scope === "all";
    const searching = terms(query).length > 0 || hasFilter(query);
    const strength = section => {
        const best = section.rows.reduce((value, row) => Math.max(value, row.tier || 0), 0);
        return section.kind === "answer" ? 3 : best >= 3 ? 2 : best >= 1 ? 1 : 0;
    };
    const ordered = sections.filter(section => section.rows.length > 0)
        .map(section => ({ section: section, strength: all && searching ? strength(section) : 0 }))
        .sort((a, b) => b.strength - a.strength
            || SECTION_ORDER.indexOf(a.section.kind) - SECTION_ORDER.indexOf(b.section.kind));

    const keys = [];
    const rows = {};
    for (const { section } of ordered) {
        const limit = all && searching ? ALL_LIMITS[section.kind] ?? section.rows.length : section.rows.length;
        const count = Math.min(limit, section.rows.length);
        for (let i = 0; i < count; i++) {
            const row = section.rows[i];
            if (rows[row.key])
                continue;
            row.kind = section.kind;
            row.header = all && searching && i === 0 ? section.title : "";
            keys.push(row.key);
            rows[row.key] = row;
        }
    }
    return { keys: keys, rows: rows };
}

function escapeHtml(text) {
    return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// Rich text with the matched words coloured. The name itself is escaped.
function highlight(name, query, colour) {
    const text = String(name || "");
    const lower = text.toLowerCase();
    const marks = new Array(text.length).fill(false);
    // A few characters change length in lower case; offsets would not agree.
    if (lower.length === text.length) {
        for (const word of terms(query)) {
            const at = lower.indexOf(word);
            for (let i = 0; at >= 0 && i < word.length; i++)
                marks[at + i] = true;
        }
    }
    let result = "";
    for (let start = 0; start < text.length;) {
        let end = start + 1;
        while (end < text.length && marks[end] === marks[start])
            end++;
        const part = escapeHtml(text.slice(start, end));
        result += marks[start] ? `<font color="${colour}">${part}</font>` : part;
        start = end;
    }
    return result;
}

function extension(name) {
    const dot = String(name || "").lastIndexOf(".");
    return dot > 0 ? name.slice(dot + 1).toLowerCase() : "";
}

var ICONS = {
    image: ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "ico", "tif", "tiff", "avif", "heic", "psd", "ase", "aseprite"],
    movie: ["mp4", "mkv", "mov", "avi", "webm", "m4v", "wmv"],
    music_note: ["mp3", "flac", "wav", "ogg", "opus", "m4a", "aac"],
    picture_as_pdf: ["pdf"],
    folder_zip: ["zip", "7z", "rar", "tar", "gz", "xz", "zst"],
    code: ["qml", "js", "mjs", "cjs", "jsx", "ts", "tsx", "py", "rs", "go", "c", "cc", "cpp", "h", "hpp", "cs", "java",
        "kt", "lua", "rb", "php", "swift", "gd", "html", "css", "scss", "vue", "svelte", "json", "yaml", "yml", "toml", "xml"],
    terminal: ["ps1", "psm1", "sh", "bat", "cmd"],
    table_chart: ["xls", "xlsx", "csv", "tsv", "ods"],
    slideshow: ["ppt", "pptx", "odp"],
    deployed_code: ["exe", "msi", "dll", "msix", "appx"],
    link: ["lnk", "url"],
    description: ["txt", "md", "doc", "docx", "odt", "rtf", "log"]
};

function fileIcon(name, isDir) {
    if (isDir)
        return "folder";
    const value = extension(name);
    for (const icon in ICONS) {
        if (ICONS[icon].includes(value))
            return icon;
    }
    return "draft";
}

function isPreviewImage(name) {
    return /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(String(name || ""));
}

function formatSize(bytes) {
    if (!(bytes >= 0))
        return "";
    const units = ["B", "KB", "MB", "GB", "TB"];
    let value = bytes;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
        value /= 1024;
        unit++;
    }
    return `${unit === 0 || value >= 100 ? Math.round(value) : value.toFixed(1)} ${units[unit]}`;
}
