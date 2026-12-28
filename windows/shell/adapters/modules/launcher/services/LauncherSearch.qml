pragma Singleton

import QtQuick
import Quickshell
import Caelestia.Config
import Caelestia.Windows
import qs.services

// File results for the launcher, answered by a running Arke's own index.
//
//   { "windows": { "launcher": { "unifiedSearch": true, "fileSearch": true } } }
//
// Both options default to on. Arke does not have to be the preferred file
// manager. Without it the launcher simply has no file results. Queries and
// paths are never logged.
Singleton {
    id: root

    readonly property var config: {
        const value = GlobalConfig.windows?.launcher;
        return value && typeof value === "object" && !Array.isArray(value) ? value : ({});
    }
    readonly property bool unified: config.unifiedSearch !== false
    readonly property bool filesEnabled: config.fileSearch !== false

    // Tests replace the native client with a recording fake of the same shape.
    property var backendOverride: null
    readonly property var backend: backendOverride ?? native
    readonly property bool filesReady: filesEnabled
        && (backendOverride !== null || (FileManager.permitted && FileManager.resolvedArkePath !== ""))

    // More than the list shows, so ranking has something to choose from.
    readonly property int limit: 200

    property int requestId: 0
    property string requestedQuery: ""
    // The reply that `hits` belongs to.
    property string hitsQuery: ""
    property var hits: []
    property string status: ""
    readonly property bool pending: requestId !== 0

    signal inspected(string path, var details)

    function find(query: string): void {
        if (!filesReady || !query) {
            reset();
            return;
        }
        if (query === requestedQuery)
            return;
        requestedQuery = query;
        requestId = backend.search(FileManager.resolvedArkePath, query, limit, "");
    }

    // Drops the results and abandons a search that is still running.
    function reset(): void {
        if (requestedQuery === "" && hits.length === 0)
            return;
        backend.cancel();
        requestId = 0;
        requestedQuery = "";
        hitsQuery = "";
        hits = [];
        status = "";
    }

    function inspect(path: string): void {
        if (filesReady)
            backend.inspect(path);
    }

    function copyFile(path: string): bool {
        return backend.copyFile(path) === true;
    }

    LauncherFiles {
        id: native
    }

    Connections {
        target: root.backend

        function onSearchFinished(id, status, hits, total, more): void {
            if (id !== root.requestId)
                return;
            root.status = status;
            root.hits = Array.from(hits);
            root.hitsQuery = root.requestedQuery;
            root.requestId = 0;
        }

        function onInspected(path, details): void {
            root.inspected(path, details);
        }
    }
}
