"""Auto-installed sitecustomize hook enabling PHB110 QNN NCHW preprocessing fix."""
import os

if os.environ.get("MACHINE_LEARNING_QNN", "").lower() in {"1", "true", "yes"}:
    try:
        import salami_qnn_hook

        salami_qnn_hook.install()
    except Exception as exc:
        print(f"[salami-qnn-hook] WARNING: hook not installed: {exc}", flush=True)
