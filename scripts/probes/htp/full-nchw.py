"""Move the validated buffalo_l v2 uint8 preprocessing to the CPU."""
import argparse
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
import onnxruntime as ort

from compare import TASKS, outputs

SIZES = {"detection": 640, "recognition": 112}


def cpu(model, image):
    opts = ort.SessionOptions()
    opts.intra_op_num_threads = 2
    opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_BASIC
    if image.dtype == np.uint8:
        for name, value in zip(("batch", "height", "width"), image.shape[:3], strict=True):
            opts.add_free_dimension_override_by_name(name, value)
    session = ort.InferenceSession(str(model), opts, providers=["CPUExecutionProvider"])
    names = [item.name for item in session.get_outputs()]
    return dict(zip(names, session.run(names, {"image": image}), strict=True))


def read_outputs(folder):
    return {name: np.fromfile(file, "<f4").reshape(shape) for name, (shape, file) in outputs(folder).items()}


def specialize(model, shape):
    for dim, size in zip(model.graph.input[0].type.tensor_type.shape.dim, shape, strict=True):
        dim.dim_value = size
    return onnx.shape_inference.infer_shapes(model, strict_mode=True)


def extracted(model, given, wanted):
    result = onnx.utils.Extractor(model).extract_model([given], wanted)
    if given != "image":
        for node in result.graph.node:
            for i, name in enumerate(node.input):
                if name == given:
                    node.input[i] = "image"
        result.graph.input[0].name = "image"
    return result


def convert(folder, task):
    n = SIZES[task]
    image = np.fromfile(folder / f"{task}.u8", np.uint8).reshape(1, n, n, 3)
    model_path = folder / "models" / task / "model.onnx"
    model = specialize(onnx.load(model_path, load_external_data=False), image.shape)
    parameters = onnx.load(model_path)
    cast, transpose, sub, conv = list(model.graph.node)[:4]
    if not (
        [node.op_type for node in (cast, transpose, sub, conv)] == ["Cast", "Transpose", "Sub", "Conv"]
        and cast.input[0] == "image" and transpose.input[0] == cast.output[0]
        and sub.input[0] == transpose.output[0] and conv.input[0] == sub.output[0]
        and helper.get_attribute_value(cast.attribute[0]) == TensorProto.FLOAT
        and list(helper.get_attribute_value(transpose.attribute[0])) == [0, 3, 1, 2]
    ):
        raise ValueError(f"Unexpected {task} preprocessing graph")
    mean = numpy_helper.to_array(next(t for t in parameters.graph.initializer if t.name == sub.input[1])).item()
    if mean != 127.5:
        raise ValueError(f"Unexpected mean {mean}")
    nchw = np.ascontiguousarray((image.astype(np.float32) - np.float32(mean)).transpose(0, 3, 1, 2))
    graph = extracted(model, sub.output[0], [item.name for item in model.graph.output])
    target = model_path.with_name("full-nchw.onnx")
    with target.open("xb") as stream:
        onnx.save(graph, stream)
    onnx.checker.check_model(str(target))
    actual = cpu(target, nchw)
    expected = read_outputs(folder / "cpu-reference" / task)
    if not expected or actual.keys() != expected.keys():
        raise ValueError("Different CPU outputs")
    for name, reference in expected.items():
        np.testing.assert_allclose(actual[name], reference, rtol=0, atol=1e-4, equal_nan=False)
    inputs = folder / "inputs" / task
    inputs.mkdir(parents=True)
    nchw.astype("<f4", copy=False).tofile(inputs / "center-nchw.f32")
    print(f"{task}: full-nchw passed CPU reference")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("payload", type=Path)
    args = parser.parse_args()
    for task in TASKS:
        convert(args.payload, task)
