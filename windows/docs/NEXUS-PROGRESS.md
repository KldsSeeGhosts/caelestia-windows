# Nexus settings pass

1. Verified the 0.10.0 base `646992af` and indexed Quickshell `95149ac1`. The checkout-only mismatch stays unstaged. The layout fixture stubs SelectRow, and the production page disables Layout while tiling is off.
2. Reproduced the disabled 576 by 60 row in a 996 by 560 window. Replaced the Nexus split menu with a bounded Qt combo box. The staged window accepted pointer and keyboard choices without activation. The tiling fixture now uses the production selector and passed 111 checks.
3. Pending: audit settings, trim copy and verify the fixtures.
