import argparse
import csv
import json
from pathlib import Path
import shutil

import cv2
import numpy as np
import onnxruntime as ort
from PIL import Image

SIZE = 640
STRIDES = (8, 16, 32)
TEMPLATE = np.array(
    [[38.2946, 51.6963], [73.5318, 51.5014], [56.0252, 71.7366], [41.5493, 92.3655], [70.7299, 92.2041]],
    dtype=np.float32,
)


def letterbox(image):
    height, width = image.shape[:2]
    if height > width:
        new_height, new_width = SIZE, int(SIZE * width / height)
    else:
        new_width, new_height = SIZE, int(SIZE * height / width)
    canvas = np.zeros((1, SIZE, SIZE, 3), dtype=np.uint8)
    cv2.resize(image, (new_width, new_height), dst=canvas[0, :new_height, :new_width])
    return canvas, new_height / height


def detect(heads, scale):
    scores, boxes, keypoints = [], [], []
    for stride in STRIDES:
        ys, xs = np.mgrid[:SIZE // stride, :SIZE // stride]
        centers = np.repeat(np.stack([xs, ys], axis=-1, dtype=np.float32).reshape(-1, 2) * stride, 2, axis=0)
        score = heads[f"scores{stride}"].reshape(-1)
        distance = heads[f"boxes{stride}"].reshape(-1, 4) * stride
        offsets = heads[f"kps{stride}"].reshape(-1, 10) * stride
        accepted = score >= 0.7
        scores.append(score[accepted])
        boxes.append(np.concatenate([centers - distance[:, :2], centers + distance[:, 2:]], axis=1)[accepted] / scale)
        keypoints.append((np.tile(centers, 5) + offsets)[accepted].reshape(-1, 5, 2) / scale)
    scores, boxes, keypoints = (np.concatenate(items) for items in (scores, boxes, keypoints))
    wh = np.column_stack([boxes[:, :2], boxes[:, 2:] - boxes[:, :2]])
    keep = np.asarray(cv2.dnn.NMSBoxes(wh.tolist(), scores.tolist(), 0.0, 0.4), dtype=np.intp).reshape(-1)
    return scores[keep], boxes[keep].round(), keypoints[keep]


def align(image, src):
    src_mean, dst_mean = src.mean(0), TEMPLATE.mean(0)
    src_c, dst_c = src - src_mean, TEMPLATE - dst_mean
    u, s, vt = np.linalg.svd(dst_c.T @ src_c / len(src))
    diag = np.diag([1.0, np.sign(np.linalg.det(u @ vt))])
    rotation = u @ diag @ vt
    scale = np.trace(np.diag(s) @ diag) / (src_c**2).sum() * len(src)
    translation = dst_mean - scale * rotation @ src_mean
    matrix = np.hstack([scale * rotation, translation[:, None]], dtype=np.float32)
    return cv2.warpAffine(image, matrix, (112, 112))[None]


def infer(model, tensor, output):
    output.mkdir()
    options = ort.SessionOptions()
    options.intra_op_num_threads = 2
    options.inter_op_num_threads = 1
    options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_BASIC
    options.enable_profiling = True
    options.profile_file_prefix = str(output / "ort")
    options.add_free_dimension_override_by_name("batch", 1)
    if tensor.shape[1] == SIZE:
        options.add_free_dimension_override_by_name("height", SIZE)
        options.add_free_dimension_override_by_name("width", SIZE)
    session = ort.InferenceSession(str(model), options, providers=["CPUExecutionProvider"])
    names = [item.name for item in session.get_outputs()]
    values = session.run(names, {"image": tensor})
    session.end_profiling()
    with (output / "outputs.tsv").open("w", newline="", encoding="utf-8") as stream:
        table = csv.writer(stream, delimiter="\t", lineterminator="\n")
        table.writerow(("name", "file", "shape"))
        for index, (name, value) in enumerate(zip(names, values, strict=True)):
            file = f"{index}.f32"
            value.astype("<f4", copy=False).tofile(output / file)
            table.writerow((name, file, ",".join(map(str, value.shape))))
    return dict(zip(names, values, strict=True))


def face_summary(scores, boxes, landmarks):
    return [
        {
            "boundingBox": dict(zip(("x1", "y1", "x2", "y2"), map(float, box), strict=True)),
            "score": float(score),
            "landmarks": points.tolist(),
        }
        for score, box, points in zip(scores, boxes, landmarks, strict=True)
    ]


def fixture(source, output):
    image_path = source / "portrait.jpg"
    image = np.asarray(Image.open(image_path).convert("RGB"))
    shutil.copyfile(image_path, output / "portrait.jpg")
    (output / "models").mkdir()
    folder = source / "cache" / "facial-recognition" / "buffalo_l" / "v2"
    (output / "cpu-reference").mkdir()
    for task in ("detection", "recognition"):
        destination = output / "models" / task
        destination.mkdir()
        for name in ("model.onnx", "model.safetensors"):
            shutil.copyfile(folder / task / name, destination / name)
    detector_input, scale = letterbox(image)
    detector_input.tofile(output / "detection.u8")
    heads = infer(output / "models/detection/model.onnx", detector_input, output / "cpu-reference/detection")
    scores, boxes, landmarks = detect(heads, scale)
    if len(scores) != 1:
        raise RuntimeError(f"Expected one face in fixed fixture, got {len(scores)}")
    recognizer_input = align(image, landmarks[0])
    recognizer_input.tofile(output / "recognition.u8")
    result = infer(output / "models/recognition/model.onnx", recognizer_input, output / "cpu-reference/recognition")
    summary = face_summary(scores, boxes, landmarks)[0]
    summary["embedding"] = result["embedding"].reshape(-1).tolist()
    (output / "cpu-reference" / "face.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(f"ORT {ort.__version__}, OpenCV {cv2.__version__}, NumPy {np.__version__}")
    print(f"Detection heads {[(name, value.shape) for name, value in heads.items()]}")
    print(f"Recognition output {result['embedding'].shape}")


def replay(image_path, detection_dir, output):
    image = np.asarray(Image.open(image_path).convert("RGB"))
    _, scale = letterbox(image)
    with (detection_dir / "outputs.tsv").open(newline="", encoding="utf-8") as stream:
        heads = {
            row["name"]: np.fromfile(detection_dir / row["file"], "<f4").reshape(tuple(map(int, row["shape"].split(","))))
            for row in csv.DictReader(stream, delimiter="\t")
        }
    scores, boxes, landmarks = detect(heads, scale)
    output.mkdir()
    faces = face_summary(scores, boxes, landmarks)
    (output / "faces.json").write_text(json.dumps(faces, indent=2) + "\n", encoding="utf-8")
    if len(faces) != 1:
        raise RuntimeError(f"Expected one face in fixed fixture, got {len(faces)}")
    align(image, landmarks[0]).tofile(output / "recognition.u8")


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    create = sub.add_parser("fixture")
    create.add_argument("source", type=Path)
    create.add_argument("output", type=Path)
    chained = sub.add_parser("replay")
    chained.add_argument("image", type=Path)
    chained.add_argument("detection", type=Path)
    chained.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.command == "fixture":
        fixture(args.source, args.output)
    else:
        replay(args.image, args.detection, args.output)


if __name__ == "__main__":
    main()
