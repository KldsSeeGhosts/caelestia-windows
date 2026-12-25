.pragma library

// Nexus settings search: matching, ranking and grouping. Pure functions so
// windows/tests/NexusSearch.test.js can run them under Node.
//
// An entry is { label, description, keywords, context, page, ... }.
// `keywords` is free text (synonyms, English source strings); `context` is the
// section heading and sub-page trail. Every query word must match somewhere,
// and at least one outside the context, so "taskbar clock" finds the Clock row
// under Taskbar but "taskbar" alone does not list every Taskbar setting. Rank
// by the weakest word's best field, label before description before keywords
// before context, and within a field: exact word, word prefix, substring, then
// a small typo.

var LABEL = 0;
var DESCRIPTION = 1;
var KEYWORDS = 2;
var CONTEXT = 3;

var EXACT = 0;
var PREFIX = 1;
var SUBSTRING = 2;
var FUZZY = 3;

function normalize(text) {
    return String(text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
        .replace(/[^0-9a-z\u00c0-\uffff]+/g, " ").trim();
}

function words(text) {
    var n = normalize(text);
    return n ? n.split(" ") : [];
}

// Optimal string alignment distance, bounded by `max`.
function editDistance(a, b, max) {
    if (Math.abs(a.length - b.length) > max)
        return max + 1;
    var prev2 = [];
    var prev = [];
    var cur = [];
    var i;
    var j;
    for (j = 0; j <= b.length; j++)
        prev[j] = j;
    for (i = 1; i <= a.length; i++) {
        cur = [i];
        var rowMin = i;
        for (j = 1; j <= b.length; j++) {
            var cost = a[i - 1] === b[j - 1] ? 0 : 1;
            var v = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost);
            if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1])
                v = Math.min(v, prev2[j - 2] + 1);
            cur[j] = v;
            rowMin = Math.min(rowMin, v);
        }
        if (rowMin > max)
            return max + 1;
        prev2 = prev;
        prev = cur;
    }
    return prev[b.length];
}

function allowedEdits(token) {
    return token.length >= 7 ? 2 : token.length >= 4 ? 1 : 0;
}

// Whether two words are at most `edits` apart. One edit accounts for at most
// one letter of `token` that `word` lacks, so counting those rules out most
// words without the full distance.
function withinEdits(token, word, edits) {
    if (Math.abs(token.length - word.length) > edits)
        return false;
    var missing = 0;
    for (var i = 0; i < token.length; i++) {
        if (word.indexOf(token[i]) < 0 && ++missing > edits)
            return false;
    }
    return editDistance(token, word, edits) <= edits;
}

// Match quality of one query word against one indexed word, or -1.
function matchWord(token, word, edits) {
    if (word === token)
        return EXACT;
    var at = word.indexOf(token);
    if (at === 0)
        return PREFIX;
    if (at > 0 && token.length >= 3)
        return SUBSTRING;
    if (edits > 0 && (withinEdits(token, word, edits)
            || (word.length > token.length && withinEdits(token, word.slice(0, token.length), edits))))
        return FUZZY;
    return -1;
}

// The search index of one entry list. It is cheap to create; prepareIndex
// does the work once, on the first search at the latest. Build a new index
// when the entries change.
function createIndex(entries) {
    return { entries: entries, vocabulary: null, rows: null };
}

// Splits every entry's text into words once. The entries repeat a small
// vocabulary, so fields hold positions in `vocabulary` and a search compares
// each distinct word with a query word only once.
function prepareIndex(index) {
    if (index.rows)
        return;
    var vocabulary = [];
    var positions = new Map();
    function positionsOf(text) {
        return Array.from(new Set(words(text)), function(word) {
            var at = positions.get(word);
            if (at === undefined) {
                at = vocabulary.length;
                positions.set(word, at);
                vocabulary.push(word);
            }
            return at;
        });
    }
    var rows = index.entries.map(function(entry) {
        return {
            label: normalize(entry.label),
            fields: [positionsOf(entry.label), positionsOf(entry.description), positionsOf(entry.keywords), positionsOf(entry.context)]
        };
    });
    index.vocabulary = vocabulary;
    index.rows = rows;
}

// Best field and quality of one query word in a prepared row as
// field * 4 + quality, or -1. `qualities` has matchWord for each vocabulary word.
function matchRow(row, qualities) {
    for (var f = 0; f < row.fields.length; f++) {
        var field = row.fields[f];
        var best = -1;
        for (var i = 0; i < field.length; i++) {
            var q = qualities[field[i]];
            if (q >= 0 && (best < 0 || q < best))
                best = q;
        }
        if (best >= 0)
            return f * 4 + best;
    }
    return -1;
}

// Returns null when the entry does not match, otherwise a sortable score.
function score(row, phrase, tokenQualities) {
    var worst = 0;
    var total = 0;
    var bestField = CONTEXT;
    for (var t = 0; t < tokenQualities.length; t++) {
        var tokenBest = matchRow(row, tokenQualities[t]);
        if (tokenBest < 0)
            return null;
        worst = Math.max(worst, tokenBest);
        total += tokenBest;
        bestField = Math.min(bestField, Math.floor(tokenBest / 4));
    }
    if (bestField === CONTEXT)
        return null;
    // A whole-label hit outranks word-by-word matches.
    var rank = worst;
    if (row.label === phrase)
        rank = -2;
    else if (row.label.indexOf(phrase) === 0)
        rank = -1;
    return { rank: rank, total: total, field: rank < 0 ? LABEL : Math.floor(worst / 4) };
}

// Ranked matches. On a tie a specific setting or sub-page beats a whole
// registry page (whose broad keywords match many queries), then index order.
function search(index, query) {
    var results = [];
    var tokens = words(query);
    if (!tokens.length)
        return results;
    prepareIndex(index);
    var entries = index.entries;
    var phrase = tokens.join(" ");
    // Every word of the query has to match, so one that matches nothing ends
    // the search. Repeated words share a result. Pasted text can have thousands.
    var known = new Map();
    var tokenQualities = [];
    for (var t = 0; t < tokens.length; t++) {
        var qualities = known.get(tokens[t]);
        if (!qualities) {
            var edits = allowedEdits(tokens[t]);
            qualities = index.vocabulary.map(function(word) {
                return matchWord(tokens[t], word, edits);
            });
            if (!qualities.some(function(q) { return q >= 0; }))
                return results;
            known.set(tokens[t], qualities);
        }
        tokenQualities.push(qualities);
    }
    for (var i = 0; i < entries.length; i++) {
        var s = score(index.rows[i], phrase, tokenQualities);
        if (s)
            results.push({ entry: entries[i], rank: s.rank, total: s.total, field: s.field, order: i });
    }
    results.sort(function(a, b) {
        return a.rank - b.rank || a.total - b.total
            || (a.entry.breadcrumb ? 0 : 1) - (b.entry.breadcrumb ? 0 : 1) || a.order - b.order;
    });
    return results;
}

// Groups ranked results by page. Groups are ordered by their best result and
// keep the ranked order inside. Returns a flat list; the first item of each
// group carries `groupStart` and the last `groupEnd`.
function group(results) {
    var groups = [];
    var byPage = {};
    for (var i = 0; i < results.length; i++) {
        var page = results[i].entry.page;
        if (!(page in byPage)) {
            byPage[page] = [];
            groups.push(byPage[page]);
        }
        byPage[page].push(results[i]);
    }
    var flat = [];
    for (var g = 0; g < groups.length; g++) {
        for (var k = 0; k < groups[g].length; k++) {
            var item = Object.assign({}, groups[g][k].entry);
            item.rank = groups[g][k].rank;
            item.field = groups[g][k].field;
            item.groupStart = k === 0;
            item.groupEnd = k === groups[g].length - 1;
            flat.push(item);
        }
    }
    return flat;
}

// "Services › Notifications › Notifications" reads as "Services › Notifications".
function breadcrumb(parts) {
    return parts.filter(function(part, i) {
        return !!part && part !== parts[i - 1];
    }).join(" \u203a ");
}

// Search entries for the visible registry pages and the generated settings
// rows. `pages` are PageRegistry.pages (already translated); `rows` are
// SearchIndex.rows (source strings). `tr` is the Tr singleton. The English
// source text stays searchable next to the translation.
function buildEntries(pages, rows, tr) {
    var entries = [];
    var i;
    for (i = 0; i < pages.length; i++) {
        var page = pages[i];
        if (!page || page.hidden)
            continue;
        entries.push({
            kind: "page",
            page: i,
            path: [],
            label: page.label,
            description: page.description || "",
            keywords: page.keywords || "",
            context: "",
            breadcrumb: "",
            icon: page.icon,
            noFill: !!page.noFill,
            category: page.category,
            target: null
        });
    }
    for (i = 0; i < rows.length; i++) {
        var row = rows[i];
        var owner = pages[row.page];
        if (!owner || owner.hidden)
            continue;
        var label = row.labelCtx ? tr.trCtx(row.label, row.labelCtx) : tr.tr(row.label);
        var description = row.description ? (row.descriptionCtx ? tr.trCtx(row.description, row.descriptionCtx) : tr.tr(row.description)) : "";
        var trail = row.trail.map(function(part) {
            return tr.tr(part);
        });
        var section = row.section ? tr.tr(row.section) : "";
        var keywords = row.keywords.map(function(word) {
            return tr.tr(word);
        });
        var english = [row.label, row.description].concat(row.keywords).join(" ");
        entries.push({
            kind: row.kind || "setting",
            page: row.page,
            path: row.path,
            label: label,
            description: description,
            keywords: keywords.join(" ") + " " + english,
            context: trail.concat([section], row.trail, [row.section]).join(" "),
            breadcrumb: breadcrumb([owner.label].concat(trail, row.kind === "page" ? [] : [section])),
            icon: owner.icon,
            noFill: !!owner.noFill,
            category: owner.category,
            target: row.kind === "page" ? null : { label: label, key: row.key || "" }
        });
    }
    return entries;
}
