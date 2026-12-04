pragma Singleton

import QtQuick

QtObject {
    function formatTemp(value, unit, compact): string {
        return String(value);
    }
}
