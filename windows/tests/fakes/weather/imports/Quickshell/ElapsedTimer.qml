import QtQuick

QtObject {
    property double started: Date.now()

    function elapsed(): real {
        return (Date.now() - started) / 1000;
    }

    function restart(): void {
        started = Date.now();
    }
}
