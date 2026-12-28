import QtQuick

// File search is never run by this fixture.
QtObject {
    signal searchFinished(int id, string status, var hits, int total, bool more)
    signal inspected(string path, var details)

    function search(executable: string, query: string, limit: int, kind: string): int {
        return 0;
    }
    function cancel(): void {}
    function inspect(path: string): void {}
    function copyFile(path: string): bool {
        return false;
    }
}
