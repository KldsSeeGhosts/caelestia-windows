At b2c3f282, Qt 6.12.1 offscreen passed 62 assertions with 24 live sets.
Queuing the driver's next trigger with Qt.callLater after audio readiness
sampled 5 sets with pending true, then 6 with pending false. The same
assertion failed without any volume or mute writes. Next, bound the wait
for queued policy work and verify that extra sets still fail.
