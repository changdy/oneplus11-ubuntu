import argparse
import io
import json
import os
import socket
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

os.environ["HF_HUB_OFFLINE"] = "1"

import numpy as np
from fastapi.testclient import TestClient
from PIL import Image, ImageOps

from immich_ml.config import settings
from immich_ml.main import app
from immich_ml.models.facial_recognition.detection import FaceDetector
from immich_ml.schemas import ModelType, Shape
from immich_ml.sessions.bionic import FRAME, MAGIC, BionicFaceSession
from immich_ml.sessions.ort import OrtSession


ENTRY = {
    "facial-recognition": {
        "detection": {"modelName": "buffalo_l", "options": {"minScore": 0.7}},
        "recognition": {"modelName": "buffalo_l"},
    }
}


def predict(client, image):
    response = client.post(
        "/predict", data={"entries": json.dumps(ENTRY)}, files={"image": ("portrait.jpg", image, "image/jpeg")}
    )
    assert response.status_code == 200, response.text
    return response.json()


def compare(label, reference, response):
    assert reference["imageWidth"] == response["imageWidth"]
    assert reference["imageHeight"] == response["imageHeight"]
    [expected] = reference["facial-recognition"]
    [actual] = response["facial-recognition"]
    expected_box = expected["boundingBox"]
    box_delta = max(abs(value - expected_box[key]) for key, value in actual["boundingBox"].items())
    score_delta = abs(actual["score"] - expected["score"])
    expected_vector, actual_vector = (
        np.asarray(json.loads(face["embedding"]), dtype=np.float64) for face in (expected, actual)
    )
    assert actual_vector.shape == expected_vector.shape == (512,)
    assert np.isfinite(actual_vector).all()
    expected_norm, actual_norm = map(np.linalg.norm, (expected_vector, actual_vector))
    cosine = float(np.dot(expected_vector, actual_vector) / (expected_norm * actual_norm))
    norm_delta = abs(expected_norm - actual_norm)
    print(f"{label}: box_delta={box_delta} score_delta={score_delta:.8g} cosine={cosine:.9f} norm_delta={norm_delta:.8g}")
    assert box_delta <= 2 and score_delta <= 0.03
    assert cosine >= 0.99 and norm_delta <= 0.02


def reject_headers(endpoint):
    for label, header in (
        ("protocol", FRAME.pack(b"IBF0", 1, 4915200)),
        ("model", FRAME.pack(MAGIC, 3, 4915200)),
        ("shape", FRAME.pack(MAGIC, 2, 4915200)),
    ):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
            connection.settimeout(4)
            connection.connect(str(endpoint))
            connection.sendall(header)
            assert connection.recv(1) == b"", label
        print(f"IPC rejected unexpected {label}")


def verify(args):
    reference = json.loads(args.reference.read_text())
    image = args.image.read_bytes()
    settings.preload = None
    settings.model_ttl = 0
    settings.request_threads = 4
    settings.bionic_htp_timeout = args.timeout
    settings.bionic_htp_socket = args.socket
    seen = []
    infer = BionicFaceSession._infer

    def capture(session, pixels):
        result = infer(session, pixels)
        if session.model.id == 2:
            seen.append(pixels.copy())
        return result

    if args.hardware:
        with (
            patch.object(BionicFaceSession, "_infer", capture),
            patch.object(OrtSession, "__init__", side_effect=AssertionError("Unexpected fallback")),
            TestClient(app) as client,
        ):
            actual = predict(client, image)
        assert len(seen) == 1, "Expected successful IPC recognition for the aligned face"
        args.output.write_text(json.dumps(actual))
        compare("HTP /predict", reference, actual)
        return

    with Image.open(io.BytesIO(image)) as original:
        flipped = io.BytesIO()
        ImageOps.mirror(original).save(flipped, "JPEG")
        another_image = flipped.getvalue()

    settings.bionic_htp_socket = None
    with TestClient(app) as client:
        base = predict(client, image)
        other_base = predict(client, another_image)
    (args.output / "cpu.json").write_text(json.dumps(base))
    compare("unmodified CPU vs recorded CPU", reference, base)

    settings.bionic_htp_socket = args.socket
    reject_headers(args.socket)
    with patch.object(BionicFaceSession, "_infer", capture), TestClient(app) as client:
        with patch.object(OrtSession, "__init__", side_effect=AssertionError("Unexpected fallback")):
            first = predict(client, image)
            with ThreadPoolExecutor(2) as threads:
                original, flipped = threads.map(lambda data: predict(client, data), (image, another_image))
        assert len(seen) == 3
        assert all(crop.shape == (1, 112, 112, 3) for crop in seen)
        assert sum(np.array_equal(seen[0], crop) for crop in seen) == 2
        print("Three successful IPC recognition calls used two distinct aligned crops")
    compare("IPC /predict", base, first)
    compare("concurrent /predict original", base, original)
    compare("concurrent /predict mirrored", other_base, flipped)
    (args.output / "ipc.json").write_text(json.dumps(first))

    settings.bionic_htp_socket = args.socket.with_suffix(".missing")
    called = []

    def capture_failure(session, pixels):
        called.append(session.model.id)
        return infer(session, pixels)

    with patch.object(BionicFaceSession, "_infer", capture_failure), TestClient(app) as client:
        recovered = predict(client, image)
        compare("socket absent with CPU fallback", base, recovered)
        assert predict(client, image) == recovered
    assert Counter(called) == {1: 1, 2: 1}, "Each model must suppress retries briefly after failure"

    def stalled(listener):
        for _ in range(2):
            connection, _ = listener.accept()
            with connection:
                connection.recv(FRAME.size)
                connection.settimeout(2)
                while connection.recv(65536):
                    pass

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener, ThreadPoolExecutor(1) as threads:
        timeout_socket = args.socket.with_suffix(".timeout")
        listener.bind(str(timeout_socket))
        listener.listen()
        listener.settimeout(10)
        pending = threads.submit(stalled, listener)
        settings.bionic_htp_socket = timeout_socket
        settings.bionic_htp_timeout = 0.15
        with TestClient(app) as client:
            compare("stalled server with CPU fallback", base, predict(client, image))
        pending.result()
        timeout_socket.unlink()

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as listener, ThreadPoolExecutor(1) as threads:
        corrupt_socket = args.socket.with_suffix(".corrupt")
        listener.bind(str(corrupt_socket))
        listener.listen()
        listener.settimeout(10)

        def respond_invalid():
            for _ in range(2):
                connection, _ = listener.accept()
                with connection:
                    with connection.makefile("rb") as stream:
                        _, model, size = FRAME.unpack(stream.read(FRAME.size))
                        assert len(stream.read(size)) == size
                    if model == 1:
                        connection.sendall(FRAME.pack(b"BAD!", model, 0))
                    else:
                        data = np.full(512, np.nan, dtype="<f4").tobytes()
                        connection.sendall(FRAME.pack(MAGIC, model, len(data)) + data)

        pending = threads.submit(respond_invalid)
        settings.bionic_htp_socket = corrupt_socket
        settings.bionic_htp_timeout = args.timeout
        with TestClient(app) as client:
            compare("bad header or non-finite embedding with CPU fallback", base, predict(client, image))
        pending.result()
        corrupt_socket.unlink()

    settings.bionic_htp_socket = args.socket
    detection = FaceDetector("buffalo_l")
    assert BionicFaceSession.match(ModelType.DETECTION, detection.model_path) is not None
    fake = args.output / "model.onnx"
    fake.write_bytes(b"wrong graph")
    assert BionicFaceSession.match(ModelType.DETECTION, fake) is None
    with patch("immich_ml.models.base.OrtSession") as default:
        FaceDetector("buffalo_sc")._make_session()
        default.assert_called_once()
    with np.testing.assert_raises(ValueError):
        detection._make_session().for_shape(Shape(2))
    print("Pinned graph and weights, non-buffalo_l routing and unsupported model shape checked")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("socket", type=Path)
    parser.add_argument("image", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--timeout", type=float, default=6)
    parser.add_argument("--hardware", action="store_true")
    verify(parser.parse_args())
