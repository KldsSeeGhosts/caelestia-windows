pragma Singleton
import QtQuick
// Stand-in for the quota service in the drawer and popover fixture:
// synthetic providers only (Codex Personal/Work/Side project, Claude,
// Antigravity, OpenCode Go, Kimi) with spend on Codex/Claude and reset credits.
QtObject {
    id: root

    function makeLimits(specs): var {
        return specs.map(s => ({
            title: s.title,
            label: s.title,
            percent: s.percent,
            resetsAt: s.hours === null ? "" : new Date(Date.now() + s.hours * 3600000).toISOString()
        }));
    }

    function account(provider, label, name, tier, specs, extra): var {
        const stamp = new Date(Date.now() - 120000).toISOString();
        return Object.assign({
            id: provider + ":" + name,
            provider: provider,
            providerLabel: label,
            name: name,
            accountLabel: name,
            tierLabel: tier,
            status: "ok",
            unavailable: false,
            disabled: false,
            quotaAuthRequired: false,
            updatedAt: stamp,
            quotaUpdatedAt: stamp,
            limits: makeLimits(specs)
        }, extra || {});
    }

    property var providers: [
        account("codex", "Codex", "Personal", "Pro", [
            { title: "5-hour", percent: 0.4, hours: 3 },
            { title: "Weekly", percent: 0.2, hours: 140 }
        ]),
        account("codex", "Codex", "Work", "Plus", [
            { title: "5-hour", percent: 0.7, hours: 4.5 },
            { title: "Weekly", percent: 0.5, hours: 112 }
        ]),
        account("codex", "Codex", "Side project", "Team", [
            { title: "5-hour", percent: 1.0, hours: 2 },
            { title: "Weekly", percent: 0.85, hours: 96 }
        ]),
        account("claude", "Claude", "primary", "Max", [
            { title: "5-hour", percent: 0.7, hours: 3 },
            { title: "Weekly", percent: 0.3, hours: 120 },
            { title: "Opus · Weekly", percent: 0.9, hours: 120 }
        ], {
            resetCredits: {
                count: 3,
                expiries: [2 * 86400000 + 3600000, 26 * 86400000, 27 * 86400000 + 3 * 3600000]
                    .map(ms => new Date(Date.now() + ms).toISOString())
            }
        }),
        account("claude", "Claude", "backup", "Pro", [
            { title: "5-hour", percent: 0.2, hours: 2.5 },
            { title: "Weekly", percent: 0.6, hours: 90 }
        ]),
        account("antigravity", "Antigravity", "workspace", "Pro", [
            { title: "Gemini 2.5 Pro · 5-hour", percent: 0.18, hours: 4 },
            { title: "Claude · Weekly", percent: null, hours: null }
        ]),
        account("opencode-go", "OpenCode Go", "studio", "Go", [
            { title: "5-hour", percent: 0.25, hours: 3.5 },
            { title: "Monthly", percent: 0.45, hours: 360 }
        ]),
        account("kimi", "Kimi", "research", "Allegretto", [
            { title: "5-hour", percent: 0.92, hours: 1.5 }
        ], {
            quotaAuthRequired: true,
            quotaError: "Reconnect Kimi in CPA Manager."
        })
    ]
    readonly property var providerGroups: {
        const groups = [];
        for (const p of providers) {
            let group = groups.find(g => g.provider === p.provider);
            if (!group) {
                group = { provider: p.provider, label: p.providerLabel, accounts: [] };
                groups.push(group);
            }
            group.accounts.push(p);
        }
        return groups;
    }

    property string usageView: "all"
    property int viewChanges: 0
    onUsageViewChanged: viewChanges++
    property int refreshes: 0
    property int clockHolders: 0
    property int keepalives: 0
    property int refreshIntervalMs: 60000
    property int effectiveRefreshMs: 60000
    property double nowMs: Date.now()
    property double lastUpdatedAt: Date.now()
    property double nextUpdateAt: lastUpdatedAt + effectiveRefreshMs
    property bool configured: true
    property string status: "ok"
    property bool loading: false
    property bool hasError: false
    property string error: ""
    property var todayCostUsd: null
    property var spend: ({
        today: { total: 3.06, rows: [{ provider: "codex", cost: 1.62 }, { provider: "claude", cost: 1.44 }] },
        yesterday: { total: 9.0, rows: [{ provider: "codex", cost: 2.8 }, { provider: "claude", cost: 6.2 }] },
        month: { total: 312.4, rows: [{ provider: "codex", cost: 130 }, { provider: "claude", cost: 182.4 }] }
    })
    property bool keepaliveRunning: false
    property bool keyRefused: false
    property bool keyBanExpired: false
    property int keepaliveDone: 0
    property int keepaliveTotal: 0
    function selectGroup(provider): void {}
    function holdClock(): void { clockHolders++; }
    function releaseClock(): void { clockHolders--; }
    function resetToDefault(): void {}
    function refresh(force): void { refreshes++; }
    function retryRefusedKey(): void {}
    function triggerKeepalive(): void { keepalives++; }
    function providerDisplayName(provider): string { return provider; }
}
