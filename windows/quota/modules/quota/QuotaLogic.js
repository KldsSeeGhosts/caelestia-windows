.pragma library

// The rules below follow OpenUsage (github.com/robinebers/openusage, MIT):
// Models/PriorityLimits.swift, Models/WidgetData.swift and Support/Formatters.swift.

// The % left at or under which a limit turns warning and critical.
var WARNING_LEFT = 30;
var CRITICAL_LEFT = 10;

function title(limit) {
    return String(limit.title || limit.label || "Quota");
}

function remaining(limit) {
    if (limit.percent === null || limit.percent === undefined || limit.percent === "")
        return null;
    const used = Number(limit.percent);
    return Number.isFinite(used) ? Math.max(0, Math.min(1, 1 - used)) : null;
}

// "normal", "warning" or "critical", from what is left alone (time plays no part).
function severity(left) {
    if (left === null || left === undefined)
        return "normal";
    const percent = Math.round(left * 100);
    return percent <= CRITICAL_LEFT ? "critical" : percent <= WARNING_LEFT ? "warning" : "normal";
}

// Nothing left at display precision.
function isUsedUp(left) {
    return left !== null && left !== undefined && Math.round(left * 100) <= 0;
}

function windowHours(label) {
    const match = String(label).match(/(\d+(?:\.\d+)?)\s*-?\s*hour/i);
    if (match)
        return Number(match[1]);
    return /daily|\bday\b/i.test(label) ? 24 : 0;
}

var WORD_HOURS = {
    one: 1, two: 2, three: 3, four: 4, five: 5, six: 6,
    seven: 7, eight: 8, nine: 9, ten: 10, twelve: 12
};

// Presentation-only hour recognition for compact captions (shortTitle).
// Ordering and selection continue to use windowHours so raw window ranking
// and aggregation remain unchanged.
function displayWindowHours(label) {
    const hours = windowHours(label);
    if (hours)
        return hours;
    const text = String(label);
    const word = text.match(/\b(one|two|three|four|five|six|seven|eight|nine|ten|twelve)\s*-?\s*hour/i);
    if (word)
        return WORD_HOURS[word[1].toLowerCase()] || 0;
    const compact = text.match(/\b(\d+(?:\.\d+)?)\s*h\b/i);
    if (compact)
        return Number(compact[1]);
    return 0;
}

function primaryWindows(account) {
    const limits = account.limits || [];
    const unscoped = limits.filter(l => !title(l).includes("·"));
    return unscoped.length ? unscoped : limits;
}

function scopedWindows(account) {
    const limits = account.limits || [];
    return limits.some(l => !title(l).includes("·")) ? limits.filter(l => title(l).includes("·")) : [];
}

function orderedWindows(limits) {
    function rank(l) {
        const label = title(l);
        const hours = windowHours(label);
        if (hours)
            return hours;
        if (/week/i.test(label))
            return 1000;
        if (/^api$/i.test(label))
            return 1100;
        if (/^auto$/i.test(label))
            return 1200;
        if (/month/i.test(label))
            return 2000;
        return 3000;
    }
    return limits.slice().sort((a, b) => rank(a) - rank(b));
}

// Every window of an account in drawer order: main windows, then scoped ones.
function accountWindows(account) {
    return orderedWindows(primaryWindows(account)).concat(orderedWindows(scopedWindows(account)));
}

// The file name (without extension) of a provider's mark in the user's
// provider-icons folder; aliases share one mark.
function iconName(provider) {
    const id = String(provider || "").trim().toLowerCase().replace(/_/g, "-");
    const aliases = {openai: "codex", anthropic: "claude", "opencode-go": "opencode", xai: "grok", "google-ai": "gemini"};
    return aliases[id] || id;
}

// A window's name over its pooled bar: "5 hours", "Week", "Opus · Week".
function windowLabel(limit) {
    const label = title(limit);
    if (label.includes("·")) {
        const parts = label.split("·");
        const scope = parts[0].trim();
        const period = windowLabel({title: parts.slice(1).join(" ").trim()});
        return scope && period ? scope + " · " + period : label;
    }
    const hours = displayWindowHours(label);
    if (hours && hours < 24)
        return hours + (hours === 1 ? " hour" : " hours");
    return shortTitle(limit);
}

// Whether requests can reach an account now. A disabled account, one on
// cooldown and one that needs a new login add nothing to a pool.
function routable(state) {
    return state !== "disabled" && state !== "cooldown" && state !== "auth";
}

// A provider's limits, each pooled over its accounts. CPA routes a request to
// any account, so one bar per window with a segment per account shows what the
// provider has left. `remaining` is the mean of the segments; `next` is the
// soonest reset that gives something back and how much of the pool it returns.
// Main windows come first, then model-scoped ones (`scoped`).
function pooledLimits(accounts) {
    const pools = [];
    for (const account of accounts || []) {
        const main = primaryWindows(account);
        const seen = {};
        for (const limit of accountWindows(account)) {
            // "5-hour" and "Five Hour" are one window, unless one account has both.
            let label = windowLabel(limit);
            if (seen[label])
                label = title(limit);
            seen[label] = true;
            let pool = pools.find(p => p.label === label);
            if (!pool) {
                pool = {label: label, title: title(limit), scoped: main.indexOf(limit) < 0, segments: []};
                pools.push(pool);
            }
            const left = remaining(limit);
            if (left !== null)
                pool.segments.push({account: account, remaining: left, severity: severity(left), resetsAt: limit.resetsAt || ""});
        }
    }
    for (const pool of pools) {
        const n = pool.segments.length;
        pool.remaining = n ? pool.segments.reduce((sum, s) => sum + s.remaining, 0) / n : null;
        pool.severity = severity(pool.remaining);
        pool.next = nextRefill(pool.segments);
    }
    const main = pools.filter(p => !p.scoped);
    return orderedWindows(main).concat(orderedWindows(pools.filter(p => p.scoped)));
}

// {resetsAt, gain}: the soonest reset worth at least 1% of the pool, with every
// account that resets within the same minute; null when there is none.
function nextRefill(segments) {
    const due = (segments || []).map(s => ({at: Date.parse(s.resetsAt), gain: (1 - s.remaining) / segments.length, resetsAt: s.resetsAt}))
        .filter(s => Number.isFinite(s.at)).sort((a, b) => a.at - b.at);
    for (let i = 0; i < due.length; i++) {
        const gain = due.filter(s => s.at >= due[i].at && s.at - due[i].at < 60000).reduce((sum, s) => sum + s.gain, 0);
        if (Math.round(gain * 100) >= 1)
            return {resetsAt: due[i].resetsAt, gain: gain};
    }
    return null;
}

// A window's short name for a gauge caption: "5h", "Day", "Week", "Month",
// or the title itself when it has no length in it.
function shortTitle(limit) {
    const label = title(limit);
    const hours = displayWindowHours(label);
    if (hours && hours < 24)
        return hours + "h";
    if (hours === 24)
        return "Day";
    if (/week/i.test(label))
        return "Week";
    if (/month/i.test(label))
        return "Month";
    return label;
}

// Dollars as an OpenUsage row: "$4", "$4.82", "$1.2K" (Support/MetricFormatter.swift).
function money(value) {
    const n = Number(value) || 0;
    const sign = n < 0 ? "-" : "";
    const abs = Math.abs(n);
    if (abs >= 1000) {
        const units = [[1e12, "T"], [1e9, "B"], [1e6, "M"], [1e3, "K"]];
        const unit = units.find(u => abs >= u[0]);
        return sign + "$" + String(Math.round(abs / unit[0] * 10) / 10) + unit[1];
    }
    const whole = Math.round(abs * 100) % 100 === 0;
    return sign + "$" + (whole ? String(Math.round(abs)) : abs.toFixed(2));
}

// A count as an OpenUsage row: "16.1M", "331.4M", "842", "3.5"
// (Support/MetricFormatter.swift, `.count`).
function count(value) {
    const n = Number(value) || 0;
    const abs = Math.abs(n);
    const units = [[1e12, "T"], [1e9, "B"], [1e6, "M"], [1e3, "K"]];
    const unit = units.find(u => abs >= u[0]);
    const scaled = unit ? n / unit[0] : n;
    return String(Math.round(scaled * 10) / 10) + (unit ? unit[1] : "");
}

// A reset credit's expiry colour: critical within 48 hours, warning within 7
// days (Models/WidgetData.swift, expirySeverity).
function expirySeverity(seconds) {
    return seconds <= 48 * 3600 ? "critical" : seconds <= 7 * 86400 ? "warning" : "normal";
}

var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function clock(d) {
    const h = d.getHours() % 12 || 12;
    return h + ":" + String(d.getMinutes()).padStart(2, "0") + " " + (d.getHours() >= 12 ? "PM" : "AM");
}

// "today at 6:51 PM", "tomorrow at …", "Nov 6 at 6:51 PM"; "soon" once due
// (Support/Formatters.swift, whenLabel .absolute).
function whenAbsolute(at, now) {
    const d = new Date(at);
    if (!Number.isFinite(d.getTime()))
        return "";
    if (d.getTime() <= now)
        return "soon";
    const n = new Date(now);
    const days = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - new Date(n.getFullYear(), n.getMonth(), n.getDate())) / 86400000);
    if (days <= 0)
        return "today at " + clock(d);
    if (days === 1)
        return "tomorrow at " + clock(d);
    return MONTHS[d.getMonth()] + " " + d.getDate() + " at " + clock(d);
}

// The Limit Resets timeline (Views/RateLimitResetsDetail+Timeline.swift):
// earliest first, numbered from 1, each with its absolute time, a countdown
// and an expiry colour. Within five minutes it reads "Expiring soon" with no
// countdown.
function resetEntries(expiries, now) {
    return (expiries || []).map(e => Date.parse(e)).filter(t => Number.isFinite(t)).sort((a, b) => a - b).map((t, i) => {
        const relative = resetShort(new Date(t).toISOString(), now);
        const imminent = relative === "" || relative === "soon";
        return {
            number: i + 1, at: t, severity: expirySeverity((t - now) / 1000),
            time: imminent ? "Expiring soon" : whenAbsolute(t, now),
            countdown: imminent ? "" : relative
        };
    });
}

// Analytics name the upstream; a provider section may use the vendor name.
function spendKey(provider) {
    const id = String(provider || "").toLowerCase();
    return id === "openai" ? "codex" : id === "anthropic" ? "claude" : id;
}

// Cost of one provider in one analytics range, or null while the range is not loaded.
function spendFor(spend, range, provider) {
    const bucket = spend ? spend[range] : null;
    if (!bucket)
        return null;
    const key = spendKey(provider);
    const row = (bucket.rows || []).find(r => spendKey(r.provider) === key);
    return row ? Number(row.cost) : 0;
}

// The UTC dates a usage range covers; the providers' daily reports are dated in UTC.
function usageDates(range, now) {
    const day = 86400000;
    const date = t => new Date(t).toISOString().slice(0, 10);
    if (range === "today")
        return [date(now)];
    if (range === "yesterday")
        return [date(now - day)];
    const out = [];
    for (let i = 0; i < 30; i++)
        out.push(date(now - i * day));
    return out;
}

// Tokens of a provider's accounts in one range, from the history a hub read
// reports (history.days[date].{totals, byModel}); null when no account has any.
function usageFor(accounts, range, now) {
    const sum = {tokens: 0, input: 0, cached: 0, output: 0, turns: 0};
    const seen = {};
    const models = {};
    let found = false;
    for (const account of accounts || []) {
        const days = account && account.history && account.history.days;
        if (!days || typeof days !== "object")
            continue;
        found = true;
        for (const date of usageDates(range, now)) {
            const day = days[date];
            if (!day)
                continue;
            const totals = day.totals || {};
            for (const key in sum) {
                const n = Number(totals[key]);
                if (totals[key] !== null && totals[key] !== undefined && Number.isFinite(n)) {
                    sum[key] += n;
                    seen[key] = true;
                }
            }
            for (const name in day.byModel || {}) {
                const n = Number(day.byModel[name] && day.byModel[name].tokens);
                if (Number.isFinite(n))
                    models[name] = (models[name] || 0) + n;
            }
        }
    }
    if (!found)
        return null;
    return Object.assign(sum, {
        parts: ["input", "cached", "output"].filter(k => seen[k]),
        models: Object.keys(models).map(name => ({name: name, tokens: models[name]})).sort((a, b) => b.tokens - a.tokens)
    });
}

var PART_TITLES = {input: "Input", cached: "Cache Read", output: "Output"};

// A usage row's breakdown detail (see QuotaBreakdown.qml): the spend and the
// token total, the token mix when reported, and the top five models by share.
function usageDetail(title, cost, usage) {
    const figures = [];
    if (cost !== null && cost !== undefined)
        figures.push(money(cost));
    if (usage)
        figures.push(count(usage.tokens) + " tokens");
    const detail = {title: title, figures: figures};
    if (!usage)
        return detail;
    const parts = usage.parts.map(k => ({title: PART_TITLES[k], number: usage[k]})).filter(p => p.number > 0);
    const partSum = parts.reduce((s, p) => s + p.number, 0);
    detail.tokenParts = parts;
    detail.fillsTotal = usage.tokens > 0 && Math.abs(partSum - usage.tokens) <= usage.tokens * 0.005;
    const modelTotal = usage.models.reduce((s, m) => s + m.tokens, 0);
    detail.models = modelTotal > 0 ? usage.models.slice(0, 5).filter(m => m.tokens > 0)
        .map(m => ({name: m.name, value: Math.round(m.tokens / modelTotal * 100) + "%"})) : [];
    return detail;
}

// Whole minutes to the reset, rounded up; 0 within five minutes or once it has
// passed ("soon"); null when CPA gave no reset.
function resetMinutes(resetAt, now) {
    const reset = Date.parse(resetAt || "");
    if (!Number.isFinite(reset))
        return null;
    return reset - now <= 5 * 60000 ? 0 : Math.ceil((reset - now) / 60000);
}

// "6d 23h", "4h 10m", "2h", "12m"; "" when CPA gave no reset, "soon" when it is due.
function resetShort(resetAt, now) {
    const mins = resetMinutes(resetAt, now);
    if (mins === null)
        return "";
    if (mins === 0)
        return "soon";
    const hours = Math.floor(mins / 60);
    if (hours >= 24)
        return Math.floor(hours / 24) + "d " + hours % 24 + "h";
    return hours ? (mins % 60 ? hours + "h " + mins % 60 + "m" : hours + "h") : mins + "m";
}

// The same countdown for a screen reader: "4 hours 53 minutes".
function resetSpoken(resetAt, now) {
    const mins = resetMinutes(resetAt, now);
    if (mins === null)
        return "";
    if (mins === 0)
        return "soon";
    const hours = Math.floor(mins / 60);
    function unit(n, word) {
        return n + " " + word + (n === 1 ? "" : "s");
    }
    if (hours >= 24)
        return [unit(Math.floor(hours / 24), "day")].concat(hours % 24 ? [unit(hours % 24, "hour")] : []).join(" ");
    return (hours ? [unit(hours, "hour")] : []).concat(mins % 60 || !hours ? [unit(mins % 60, "minute")] : []).join(" ");
}

function accountState(account, now, staleAfter, refreshFailed) {
    if (account.disabled || account.status === "disabled")
        return Date.parse(account.cooldownUntil || "") > now ? "cooldown" : "disabled";
    if (Date.parse(account.cooldownUntil || "") > now)
        return "cooldown";
    if (account.quotaAuthRequired)
        return "auth";
    if (account.unavailable || account.quotaError || account.errorText || refreshFailed)
        return "stale";
    if (!(account.limits || []).some(l => remaining(l) !== null))
        return "none";
    const stamp = Date.parse(account.quotaUpdatedAt || account.updatedAt || "");
    if (Number.isFinite(stamp) && now - stamp > staleAfter)
        return "stale";
    return "ok";
}
