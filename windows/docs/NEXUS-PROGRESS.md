# Nexus settings pass

1. Verified the 0.10.0 base `646992af` and indexed Quickshell `95149ac1`. The checkout-only mismatch stays unstaged. The layout fixture stubs SelectRow, and the production page disables Layout while tiling is off.
2. Reproduced the disabled 576 by 60 row in a 996 by 560 window. Replaced the Nexus split menu with a bounded Qt combo box. The staged window accepted pointer and keyboard choices without activation. The tiling fixture now uses the production selector and passed 111 checks.
3. Checked navigation against staged pages and setting consumers. Removed placeholder routes, corrected media and app-preview controls, and shortened network, notification and tiling copy. Qt 6.12.1 offscreen passed 38 Nexus window, 33 routing, 73 Wi-Fi and 111 tiling assertions. The isolated profile saved `dwindle` without enabling tiling. The focused Node suites passed 57 tests. No live desktop trial.
