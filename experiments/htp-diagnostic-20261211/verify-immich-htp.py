"""Require hardware assignment and a runtime event for each face model."""

from collections import Counter
import json
import os
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient
import numpy as np

from immich_ml.main import app
from immich_ml.sessions.ort import GraphSpec, QNN_PROVIDER


work = Path("/probe")
results = work / "results"
results.mkdir(exist_ok=True)
mode = os.environ["PROBE_MODE"]
provider = QNN_PROVIDER if mode == "qnn" else "CPUExecutionProvider"
tasks = {"detection", "recognition"}
sessions = []
create_session = GraphSpec.session


def profiled_session(spec, graph, sess_options=None):
    sess_options = sess_options or spec.sess_options()
    task = spec.model_path.parent.name
    if task not in tasks:
        return create_session(spec, graph, sess_options)
    sess_options.enable_profiling = True
    sess_options.profile_file_prefix = str(results / f"{mode}-{task}")
    session = create_session(spec, graph, sess_options)
    sessions.append((task, session))
    return session


entry = {
    "facial-recognition": {
        "detection": {"modelName": "buffalo_l", "options": {"minScore": 0.7}},
        "recognition": {"modelName": "buffalo_l"},
    }
}
with patch.object(GraphSpec, "session", profiled_session), TestClient(app) as client:
    response = client.post(
        "/predict",
        data={"entries": json.dumps(entry)},
        files={"image": ("portrait.jpg", (work / "portrait.jpg").read_bytes(), "image/jpeg")},
    )
assert response.status_code == 200, (response.status_code, response.text[:1000])

observed = set()
for task, session in sessions:
    if mode == "qnn":
        assigned = sum(
            len(part.get_nodes())
            for part in session.get_provider_graph_assignment_info()
            if part.ep_name == provider
        )
        print(f"{task}: {assigned} ONNX nodes assigned to {provider}", flush=True)
        assert assigned, f"{task} has no HTP assignment"
    events = json.loads(Path(session.end_profiling()).read_text())
    executed = Counter(
        event.get("args", {}).get("provider")
        for event in events
        if event.get("cat") == "Node" and event.get("name", "").endswith("_kernel_time")
    )
    assert executed[provider], f"{task} has no runtime profiling event for {provider}: {executed}"
    print(f"{task}: {executed[provider]} executed {provider} profiling events", flush=True)
    observed.add(task)
assert observed == tasks, f"Expected both face models, got {observed}"

faces = response.json()["facial-recognition"]
assert faces, "No face detected"
embeddings = [np.asarray(json.loads(face["embedding"]), dtype=np.float32) for face in faces]
assert all(vector.shape == (512,) and np.isfinite(vector).all() for vector in embeddings)
if mode == "qnn":
    references = json.loads((results / "cpu.json").read_text())["facial-recognition"]
    assert len(references) == len(faces), (len(references), len(faces))
    for face, reference, vector in zip(faces, references, embeddings, strict=True):
        base = np.asarray(json.loads(reference["embedding"]), dtype=np.float32)
        cosine = float(np.dot(base, vector) / (np.linalg.norm(base) * np.linalg.norm(vector)))
        box_error = max(abs(face["boundingBox"][key] - value) for key, value in reference["boundingBox"].items())
        print(f"CPU reference agreement: embedding cosine={cosine:.6f}, maximum box delta={box_error}", flush=True)
        assert cosine >= 0.98, "Embedding drift exceeded the probe threshold"

(results / f"{mode}.json").write_text(response.text)
print(f"{mode}: /predict {response.status_code}, {len(faces)} faces, 512-dimensional embeddings", flush=True)
