import argparse
from array import array
from collections import Counter
import csv
import json
import math
from pathlib import Path
import re
import sys

QNN = "QNNExecutionProvider"
CPU = "CPUExecutionProvider"
TASKS = ("detection", "recognition")


def rows(path):
    with path.open(newline="", encoding="utf-8") as stream:
        yield from csv.DictReader(stream, delimiter="\t" if path.suffix == ".tsv" else ",")


def tensor(path, shape):
    values = array("f")
    values.frombytes(path.read_bytes())
    if sys.byteorder != "little":
        values.byteswap()
    if len(values) != math.prod(shape) or not all(map(math.isfinite, values)):
        raise ValueError(f"Invalid float32 tensor {path} with expected shape {shape}")
    return values


def outputs(directory):
    return {
        row["name"]: (tuple(map(int, row["shape"].split(","))), directory / row["file"])
        for row in rows(directory / "outputs.tsv")
    }


def vector_similarity(expected, actual):
    left_norm = math.sqrt(math.fsum(value * value for value in expected))
    right_norm = math.sqrt(math.fsum(value * value for value in actual))
    if not math.isfinite(left_norm) or not math.isfinite(right_norm) or min(left_norm, right_norm) == 0:
        raise ValueError("Embedding must be finite and nonzero")
    cosine = math.fsum(left * right for left, right in zip(expected, actual, strict=True)) / (left_norm * right_norm)
    return min(1.0, cosine), abs(left_norm - right_norm)


def compare_tensors(task, expected_dir, actual_dir, hardware):
    expected, actual = outputs(expected_dir), outputs(actual_dir)
    if expected.keys() != actual.keys():
        raise ValueError(f"{task} changed output names: {list(expected)}, {list(actual)}")
    limits_passed = True
    for name, (shape, reference) in expected.items():
        if actual[name][0] != shape:
            raise ValueError(f"{name}: expected shape {shape}, got {actual[name][0]}")
        base, observed = tensor(reference, shape), tensor(actual[name][1], shape)
        error = sorted(abs(left - right) for left, right in zip(base, observed, strict=True))
        p99 = error[math.ceil(len(error) * 0.99) - 1]
        rmse = math.sqrt(math.fsum(value * value for value in error) / len(error))
        print(f"{task}/{name}: shape={shape} max_abs={error[-1]:.7g} p99_abs={p99:.7g} rmse={rmse:.7g}")
        if task == "recognition":
            if shape != (1, 512):
                raise ValueError("Unexpected recognition shape")
            cosine, norm_delta = vector_similarity(base, observed)
            print(f"{task}: embedding_cosine={cosine:.8f} norm_delta={norm_delta:.7g}")
            passed = cosine >= 0.99 and norm_delta <= 0.02 if hardware else error[-1] <= 1e-4
        elif name.startswith("scores"):
            passed = error[-1] <= (0.025 if hardware else 1e-4)
        else:
            passed = (p99 <= 0.15 and error[-1] <= 0.5) if hardware else error[-1] <= 1e-4
        limits_passed = limits_passed and passed
    return limits_passed


def ort_events(directory):
    counts = Counter()
    files = list(directory.glob("ort_*.json"))
    if len(files) != 1:
        raise ValueError(f"Expected one ORT trace in {directory}, found {len(files)}")
    for event in json.loads(files[0].read_text(encoding="utf-8")):
        if event.get("cat") == "Node" and event.get("name", "").endswith("_kernel_time"):
            counts[event.get("args", {}).get("provider", "<unknown>")] += 1
    return counts


def hardware_events(directory):
    execute = 0
    device = []
    for row in rows(directory / "qnn.csv"):
        value = float(row["Time"])
        if row["Timing Source"] != "BACKEND" or not math.isfinite(value) or value <= 0:
            continue
        name, identifier, unit = row["Message"], row["Event Identifier"], row["Unit of Measurement"]
        if unit not in {"US", "CYCLES"}:
            continue
        if name == "EXECUTE":
            execute += 1
        accelerator = identifier.casefold().strip()
        if name == "EXECUTE DEVICE" or (
            name == "BACKEND" and accelerator == "accelerator (execute) time"
        ) or (
            name == "BACKEND" and row["Event Level"] == "SUB-EVENT"
            and re.search(r"\baccel(?:erator)?\b.*\bexecut(?:e|ion)\b", accelerator)
            and not re.search(r"finaliz|init|load|power|release|misc|wait|resource", accelerator)
        ):
            device.append((name, identifier, value, unit))
    return execute, device


def execution_evidence(task, actual, hardware):
    assignments = list(rows(actual / "assignment.tsv"))
    counts = Counter(row["provider"] for row in assignments)
    cpu_ops = Counter(row["operator"] for row in assignments if row["provider"] == CPU)
    qnn_ops = Counter(row["operator"] for row in assignments if row["provider"] == QNN)
    qnn_graphs = len({row["partition"] for row in assignments if row["provider"] == QNN})
    print(f"{task}: assignment={dict(counts)} QNN partitions={qnn_graphs}")
    print(f"{task}: CPU operators={dict(sorted(cpu_ops.items()))}")
    print(f"{task}: QNN operators={dict(sorted(qnn_ops.items()))}")
    events = ort_events(actual)
    print(f"{task}: ORT events={dict(events)}")
    if hardware:
        execute, device = hardware_events(actual) if (actual / "qnn.csv").is_file() else (0, [])
        print(f"{task}: QNN positive EXECUTE events={execute} accelerator events={len(device)}")
        for event in device[:8]:
            print(f"{task}: QNN device event={event}")
        return bool(counts[QNN] and events[QNN] and execute and device)
    return bool(counts[CPU] and events[CPU] and not counts[QNN] and not events[QNN])


def check_model(task, reference, actual, hardware):
    accuracy = compare_tensors(task, reference, actual, hardware)
    evidence = execution_evidence(task, actual, hardware)
    passed = accuracy and evidence
    print(f"{task}: {'PASS' if passed else 'FAIL'}")
    return passed


def check_stage(task, reference, actual, hardware):
    expected, observed = outputs(reference), outputs(actual)
    if not expected or expected.keys() != observed.keys():
        raise ValueError("Mismatched stage output tensors")
    for name, (shape, path) in expected.items():
        if shape != observed[name][0]:
            raise ValueError(f"{name}: expected shape {shape}, got {observed[name][0]}")
        a, b = tensor(path, shape), tensor(observed[name][1], shape)
        errors = sorted(abs(left - right) for left, right in zip(a, b, strict=True))
        rms = math.sqrt(math.fsum(e * e for e in errors) / len(errors))
        reference_rms = math.sqrt(math.fsum(v * v for v in a) / len(a))
        p99 = errors[math.ceil(0.99 * len(errors)) - 1]
        print(f"{task}/{name}: shape={shape} max={errors[-1]:.8g} p99={p99:.8g} rms={rms:.8g} cpu_rms={reference_rms:.8g}")
    evidenced = execution_evidence(task, actual, hardware)
    print(f"{task}: diagnostic only, requested provider execution evidenced={evidenced}")
    return evidenced


def face_list(path):
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        return data.get("facial-recognition", [data])
    return data


def embedding(face):
    values = face["embedding"]
    if isinstance(values, str):
        values = json.loads(values)
    if len(values) != 512 or not all(math.isfinite(value) for value in values):
        raise ValueError("Expected a finite 512-dimensional embedding")
    return values


def compare_faces(base, actual):
    print(f"Face counts: CPU={len(base)} candidate={len(actual)}")
    if len(base) != 1 or len(actual) != 1:
        return False
    expected, observed = base[0], actual[0]
    box_delta = max(abs(expected["boundingBox"][axis] - observed["boundingBox"][axis])
                    for axis in ("x1", "y1", "x2", "y2"))
    score_delta = abs(expected["score"] - observed["score"])
    print(f"Box maximum delta={box_delta:.6g} px, score delta={score_delta:.6g}")
    if not (math.isfinite(box_delta) and math.isfinite(score_delta) and box_delta <= 2 and score_delta <= 0.03):
        return False
    if "embedding" in expected and "embedding" in observed:
        cosine, norm_delta = vector_similarity(embedding(expected), embedding(observed))
        print(f"Embedding cosine={cosine:.8f}, norm delta={norm_delta:.6g}")
        return cosine >= 0.99 and norm_delta <= 0.02
    return True


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    for mode in ("cpu", "htp"):
        models = sub.add_parser(mode)
        models.add_argument("reference", type=Path)
        models.add_argument("results", type=Path)
        models.add_argument("--task", choices=TASKS)
    stage = sub.add_parser("stage")
    stage.add_argument("reference", type=Path)
    stage.add_argument("results", type=Path)
    stage.add_argument("--task", required=True, choices=TASKS)
    stage.add_argument("--cpu", action="store_true")
    faces = sub.add_parser("faces")
    faces.add_argument("reference", type=Path)
    faces.add_argument("candidate", type=Path)
    service = sub.add_parser("service")
    service.add_argument("reference", type=Path)
    service.add_argument("candidate", type=Path)
    args = parser.parse_args()
    if args.command in {"faces", "service"}:
        reference, candidate = face_list(args.reference), face_list(args.candidate)
        if args.command == "service":
            for face in (*reference, *candidate):
                embedding(face)
        return 0 if compare_faces(reference, candidate) else 1

    passed = True
    for task in (args.task,) if args.task else TASKS:
        try:
            hardware = args.command == "htp" or (args.command == "stage" and not args.cpu)
            actual = args.results / (task if hardware else f"cpu-{task}")
            if (hardware or args.command == "stage") and (actual / "exit-status").read_text().strip() != "0":
                raise ValueError("Native process did not exit successfully")
            check = check_stage if args.command == "stage" else check_model
            passed = check(task, args.reference / task, actual, hardware) and passed
        except (KeyError, ValueError, OSError) as error:
            print(f"{task}: FAIL: {error}", file=sys.stderr)
            passed = False
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
