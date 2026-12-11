"""Collect a SIGSEGV backtrace on an already attached GDB remote inferior."""

import gdb

received_signal = None


def observe_stop(event):
    global received_signal
    received_signal = event.stop_signal if isinstance(event, gdb.SignalEvent) else None


gdb.events.stop.connect(observe_stop)
try:
    gdb.execute("set confirm off")
    gdb.execute("set pagination off")
    gdb.execute("set print frame-arguments none")
    gdb.execute("handle SIGHUP SIGPIPE SIGTERM SIGUSR1 SIGUSR2 nostop noprint pass", to_string=True)
    gdb.execute("handle SIGSEGV stop print pass", to_string=True)
    gdb.execute("continue")
    if received_signal == "SIGSEGV":
        gdb.write("MODEMMANAGER_BACKTRACE_SIGSEGV\n")
        gdb.execute("backtrace 16")
        gdb.execute("info sharedlibrary libc[.]so|libglib-2[.]0[.]so|libqmi-glib[.]so")
        gdb.execute("continue")
    else:
        gdb.write("MODEMMANAGER_BACKTRACE_NO_SIGSEGV\n")
except KeyboardInterrupt:
    gdb.write("MODEMMANAGER_BACKTRACE_INTERRUPTED\n")
finally:
    gdb.events.stop.disconnect(observe_stop)
    if gdb.selected_inferior().pid:
        gdb.execute("detach")
