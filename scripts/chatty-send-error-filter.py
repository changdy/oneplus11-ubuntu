#!/usr/bin/env python3
"""Extract redacted Chatty SMS submission errors from a live stderr stream."""

from datetime import datetime, timezone
import json
import re
import sys


MESSAGE_FAILURE = re.compile(r"\bFailed (to send|creating) sms:\s*(.*)", re.IGNORECASE)
DBUS_ERROR = re.compile(
    r"\b(org\.freedesktop\.(?:ModemManager1|DBus)\.Error(?:\.[A-Za-z][A-Za-z0-9]*)+)\s*:"
)
QMI_ERROR = re.compile(r"\bQMI protocol error\s*\((\d{1,3})\)", re.IGNORECASE)
WMS_CAUSE = re.compile(
    r"\b(RP|TP) cause(?: code)?\s*(?:\((\d{1,3})\)|[:=]\s*(\d{1,3})\b)",
    re.IGNORECASE,
)
KNOWN_CLASSES = re.compile(
    r"\b(?:DeviceNotReady|InvalidArgument|NetworkNotReady|NoNetworkFound|MessageNotSent|"
    r"WmsMessageNotSent|WmsMessageDeliveryFailure|"
    r"WmsCauseCode|PermissionDenied|AccessDenied|NotAuthorized|WrongState|Timeout)\b"
)


def sms_error(line):
    match = MESSAGE_FAILURE.search(line)
    if not match:
        return None
    phase, response = match.groups()
    evidence = {"phase": "send" if phase.lower() == "to send" else "create"}
    dbus = DBUS_ERROR.search(response)
    if dbus:
        evidence["dbus_error"] = dbus.group(1)
    qmi = QMI_ERROR.search(response)
    if qmi:
        evidence["qmi_error"] = int(qmi.group(1))
    causes = {
        f"{domain.lower()}_cause": int(parenthesized or assigned)
        for domain, parenthesized, assigned in WMS_CAUSE.findall(response)
    }
    evidence.update(causes)
    matched_classes = sorted(set(KNOWN_CLASSES.findall(response)))
    if matched_classes:
        evidence["error_classes"] = matched_classes
    return evidence


def main():
    for line in sys.stdin:
        evidence = sms_error(line)
        if evidence is None:
            continue
        evidence["timestamp_utc"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
        print(json.dumps(evidence, separators=(",", ":")), flush=True)


if __name__ == "__main__":
    main()
