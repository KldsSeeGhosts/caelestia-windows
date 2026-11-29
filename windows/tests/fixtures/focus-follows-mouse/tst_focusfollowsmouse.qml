import QtQuick
import QtTest
import Caelestia.Config
import Quickshell.Windows
import "." as Service
import "../../../services/focusfollowsmouse" as Native

TestCase {
    id: root
    name: "ManagedFocusFollowsMouse"

    Component {
        id: nativeComponent
        Native.NativeFocusFollowsMouse {}
    }

    function init(): void {
        GlobalConfig.windows = ({});
        InputSettings.managedFocusFollowsMouseSupported = true;
        InputSettings.focusFollowsMouse = false;
        InputSettings.focusFollowsMouseDelayMs = 0;
        InputSettings.raiseOnFocus = false;
        InputSettings.writes = [];
    }

    function cleanup(): void {
        GlobalConfig.windows = ({});
    }

    function configure(enabled: bool, delay: real, raise: bool): void {
        GlobalConfig.windows = {focusFollowsMouse: {enabled: enabled, delay: delay, raise: raise}};
    }

    function checkWrites(expected: string): void {
        root.compare(Array.from(InputSettings.writes).join(","), expected);
        InputSettings.writes = [];
    }

    function test_configuration(): void {
        root.compare(Service.FocusFollowsMouse.status, "disabled");
        root.compare(Service.FocusFollowsMouse.nativeLoader.item, null);
        root.checkWrites("");

        root.configure(true, 119.6, true);
        root.compare(Service.FocusFollowsMouse.status, "applied");
        root.checkWrites("delay:120,raise:true,enabled:true");

        root.configure(true, 9000, false);
        root.compare(Service.FocusFollowsMouse.status, "applied");
        root.checkWrites("delay:5000,raise:false");

        root.configure(false, 300, false);
        root.compare(Service.FocusFollowsMouse.status, "disabled");
        root.checkWrites("enabled:false");

        // An old loader item can be deleted after the new one applies.
        root.configure(true, -1, true);
        root.wait(0);
        root.compare(Service.FocusFollowsMouse.status, "applied");
        root.checkWrites("delay:0,raise:true,enabled:true");
    }

    function test_destruction(): void {
        const wrapper = root.createTemporaryObject(nativeComponent, root);
        root.verify(wrapper.apply(150, true));
        root.checkWrites("delay:150,raise:true,enabled:true");
        wrapper.destroy();
        root.tryCompare(InputSettings, "focusFollowsMouse", false);
        root.checkWrites("enabled:false");
    }

    function test_legacy_backend(): void {
        InputSettings.managedFocusFollowsMouseSupported = undefined;
        // Older backends can read an already enabled Windows preference.
        InputSettings.focusFollowsMouse = true;
        InputSettings.writes = [];

        root.configure(true, 230, true);
        root.compare(Service.FocusFollowsMouse.status, "unavailable");
        root.verify(!Service.FocusFollowsMouse.applied);
        root.configure(false, 230, true);
        root.wait(0);
        root.compare(InputSettings.focusFollowsMouse, true);
        root.checkWrites("");
    }
}
