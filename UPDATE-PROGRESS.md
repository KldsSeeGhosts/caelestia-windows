## Investigation

Started at origin/main a1f08f556. Nexus queues a separate maintenance worker.
The installer prepares the scheme before Quit, waits for the outgoing supervisor,
checks both process lists, switches the selector, then waits for replacement readiness.
The December 13 handoff had four journal open failures, teardown at 9:10:34 PM
EST, clean supervisor exit at 9:10:36 PM and replacement logs at 9:10:40 PM.
No forced termination or overlap appears in that handoff. The earlier heap crash
does not establish why the desktop froze. The latest hook, lock sampling and
admin changes did not change this handoff sequence.

The pinned FileView ignores a reload while a read of the same path is active.
A failed open or a change during a read can therefore leave Nexus waiting for
an event that never comes. Test recovery separately from whole-shell liveness.

## Journal recovery

The offscreen fixture failed with "missed terminal journal left update stuck"
before the fix. A two-second asynchronous recheck while an acknowledged request
is waiting recovered the terminal result. Qt 6.12.1 passed 73 assertions,
including stopping rechecks on timeout and terminal results.
