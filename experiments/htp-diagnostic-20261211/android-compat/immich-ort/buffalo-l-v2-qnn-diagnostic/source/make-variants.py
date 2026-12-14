import argparse
from copy import deepcopy
import csv
from pathlib import Path
import shutil

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
import onnxruntime as ort

from compare import TASKS, outputs

SIZES = {"detection": 640, "recognition": 112}
BLOCKS = {"detection": "Relu_16", "recognition": "Add_7"}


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


def save_outputs(folder, values):
    folder.mkdir(parents=True)
    with (folder / "outputs.tsv").open("w", newline="", encoding="utf-8") as stream:
        table = csv.writer(stream, delimiter="\t", lineterminator="\n")
        table.writerow(("name", "file", "shape"))
        for i, (name, array) in enumerate(values.items()):
            file = f"{i}.f32"
            array.astype("<f4", copy=False).tofile(folder / file)
            table.writerow((name, file, ",".join(map(str, array.shape))))


def compare(expected, observed):
    if expected.keys() != observed.keys():
        raise ValueError("Mismatched tensor names")
    for name, baseline in expected.items():
        sample = observed[name]
        if baseline.shape != sample.shape or not np.isfinite(sample).all():
            raise ValueError(f"Invalid tensor {name}: {sample.shape}")
        if not np.isfinite(baseline).all():
            raise ValueError(f"Invalid reference {name}")
        a, b = baseline.ravel().astype(np.float64), sample.ravel().astype(np.float64)
        delta = a - b
        dot_norm = np.linalg.norm(a) * np.linalg.norm(b)
        cosine = (a @ b) / dot_norm if dot_norm else float(np.array_equal(a, b))
        print(f"  {name:12s} max={abs(delta).max():.8g} rmse={np.sqrt(np.mean(delta**2)):.8g} cos={cosine:.8f}")


def specialize(model, shape):
    for dim, size in zip(model.graph.input[0].type.tensor_type.shape.dim, shape, strict=True):
        dim.dim_value = size
    return onnx.shape_inference.infer_shapes(model, strict_mode=True)


def shape_of(value):
    dims = value.type.tensor_type.shape.dim
    if any(not dim.HasField("dim_value") for dim in dims):
        raise ValueError(f"Unresolved shape for {value.name}")
    return tuple(dim.dim_value for dim in dims)


def extracted(model, given, wanted):
    result = onnx.utils.Extractor(model).extract_model([given], wanted)
    if given != "image":
        for node in result.graph.node:
            for i, name in enumerate(node.input):
                if name == given:
                    node.input[i] = "image"
        result.graph.input[0].name = "image"
    return result


def nhwc_input(model, shape):
    result = deepcopy(model)
    graph = result.graph
    for node in graph.node:
        for i, name in enumerate(node.input):
            if name == "image":
                node.input[i] = "diag_nchw_input"
    graph.node.insert(0, helper.make_node("Transpose", ["image"], ["diag_nchw_input"], perm=[0, 3, 1, 2]))
    graph.input[0].CopyFrom(helper.make_tensor_value_info("image", TensorProto.FLOAT, shape))
    return result


def nhwc_output(model, shape, output_name):
    graph = model.graph
    graph.node.append(helper.make_node("Transpose", [graph.output[0].name], [output_name], perm=[0, 2, 3, 1]))
    graph.output[0].CopyFrom(helper.make_tensor_value_info(output_name, TensorProto.FLOAT, shape))
    return model


def lowered_stem(model, conv, centered, output):
    attrs = {a.name: helper.get_attribute_value(a) for a in conv.attribute}
    assert attrs.get("group", 1) == 1 and attrs.get("dilations", [1, 1]) == [1, 1]
    assert attrs.get("auto_pad", b"NOTSET") == b"NOTSET"
    initializers = {item.name: numpy_helper.to_array(item) for item in model.graph.initializer if item.name in conv.input}
    weights, bias = (initializers[name] for name in conv.input[1:])
    channels, inputs, kh, kw = weights.shape
    top, left, bottom, right = attrs["pads"]
    dy, dx = attrs["strides"]
    pad = np.pad(centered, ((0, 0), (top, bottom), (left, right), (0, 0)))
    patches = np.lib.stride_tricks.sliding_window_view(pad, (kh, kw), axis=(1, 2))[:, ::dy, ::dx]
    patches = np.ascontiguousarray(patches.reshape(*output[:3], inputs * kh * kw))
    kernel = np.ascontiguousarray(weights.reshape(channels, -1).T)
    graph = helper.make_graph(
        [helper.make_node("MatMul", ["image", "kernel"], ["matmul"]),
         helper.make_node("Add", ["matmul", "bias"], ["stem_nhwc"])],
        "stem_im2col_matmul",
        [helper.make_tensor_value_info("image", TensorProto.FLOAT, patches.shape)],
        [helper.make_tensor_value_info("stem_nhwc", TensorProto.FLOAT, output)],
        [numpy_helper.from_array(kernel, "kernel"), numpy_helper.from_array(bias, "bias")],
    )
    return helper.make_model(graph, ir_version=model.ir_version, opset_imports=model.opset_import), patches


def build_task(source, dest, actual, task):
    n = SIZES[task]
    image = np.fromfile(source / f"{task}.u8", np.uint8).reshape(1, n, n, 3)
    model_path = source / "models" / task / "model.onnx"
    model = specialize(onnx.load(model_path, load_external_data=False), image.shape)
    parameters = onnx.load(model_path)
    variant_dir = dest / "models" / task
    variant_dir.mkdir(parents=True)
    input_dir = dest / "inputs" / task
    input_dir.mkdir(parents=True)

    cast, transpose, sub, conv = list(model.graph.node)[:4]
    assert [node.op_type for node in (cast, transpose, sub, conv)] == ["Cast", "Transpose", "Sub", "Conv"]
    assert cast.input[0] == "image" and transpose.input[0] == cast.output[0] and sub.input[0] == transpose.output[0]
    assert conv.input[0] == sub.output[0] and helper.get_attribute_value(cast.attribute[0]) == TensorProto.FLOAT
    assert list(helper.get_attribute_value(transpose.attribute[0])) == [0, 3, 1, 2]
    mean = numpy_helper.to_array(next(t for t in parameters.graph.initializer if t.name == sub.input[1])).item()
    assert mean == 127.5
    centered = image.astype(np.float32) - np.float32(mean)
    nchw = np.ascontiguousarray(centered.transpose(0, 3, 1, 2))
    for name, arr in (("center-nhwc", centered), ("center-nchw", nchw)):
        arr.astype("<f4", copy=False).tofile(input_dir / f"{name}.f32")
    conv_value = conv.output[0]
    value_info = {item.name: item for item in model.graph.value_info}
    b, c, h, w = shape_of(value_info[conv_value])
    stem_shape = (b, h, w, c)
    final = [item.name for item in model.graph.output]
    block = next(node.output[0] for node in model.graph.node if node.name == BLOCKS[task])
    if task == "detection":
        midpoint = next(node.output[0] for node in model.graph.node if node.name == "Relu_30")
    else:
        midpoint = next(node.output[0] for node in model.graph.node if node.name == "Add_17")
    prep = extracted(model, "image", list(sub.output))
    full = extracted(model, sub.output[0], final)
    stem_alt, patches = lowered_stem(parameters, conv, centered, stem_shape)
    patches.astype("<f4", copy=False).tofile(input_dir / "patches.f32")
    variants = {
        "cast": (extracted(model, "image", list(cast.output)), image),
        "cast-layout": (extracted(model, "image", list(transpose.output)), image),
        "preprocess": (prep, image),
        "stem-u8": (extracted(model, "image", [conv_value]), image),
        "stem-nchw": (extracted(model, sub.output[0], [conv_value]), nchw),
        "stem-nhwc": (nhwc_output(nhwc_input(extracted(model, sub.output[0], [conv_value]), centered.shape),
                                  stem_shape, "stem_nhwc"), centered),
        "stem-matmul": (stem_alt, patches),
        "block": (extracted(model, "image", [block]), image),
        "mid": (extracted(model, "image", [midpoint]), image),
        "full-nchw": (full, nchw),
        "full-nhwc": (nhwc_input(full, centered.shape), centered),
    }
    if task == "recognition":
        variants["trunk"] = (extracted(model, "image", ["679"]), image)
        variants["logits"] = (extracted(model, "image", ["683"]), image)
    else:
        variants["head16"] = (extracted(model, "image", ["scores16", "boxes16", "kps16"]), image)
    external = variant_dir / "model.safetensors"
    shutil.copyfile(model_path.parent / external.name, external)
    def run_variant(name, graph, feed):
        path = variant_dir / f"{name}.onnx"
        onnx.save(graph, path)
        onnx.checker.check_model(str(path))
        return cpu(path, feed)

    try:
        print(f"{task}: ORT={ort.__version__} graph nodes={len(model.graph.node)} conv={conv.name} weights={conv.input[1]} block={block} mid={midpoint}")
        reference = read_outputs(source / "cpu-reference" / task)
        live = read_outputs(actual / task)
        results = {}
        for name, (graph, feed) in variants.items():
            values = run_variant(name, graph, feed)
            results[name] = values
            if not name.startswith("full-"):
                save_outputs(dest / "stage-reference" / name / task, values)
            print(f"{task}/{name} shapes={[(key, value.shape) for key, value in values.items()]}")
        np.testing.assert_array_equal(results["cast"][cast.output[0]], image.astype(np.float32))
        np.testing.assert_array_equal(results["cast-layout"][transpose.output[0]], image.transpose(0, 3, 1, 2))
        np.testing.assert_array_equal(results["preprocess"][sub.output[0]], nchw)
        np.testing.assert_allclose(results["stem-u8"][conv_value], results["stem-nchw"][conv_value], rtol=0, atol=1e-5)
        baseline = results["stem-u8"][conv_value].transpose(0, 2, 3, 1)
        for name in ("stem-nhwc", "stem-matmul"):
            np.testing.assert_allclose(results[name]["stem_nhwc"], baseline, rtol=0, atol=2e-5)
            print(f"{task}/{name} vs original CPU stem:")
            compare({"stem_nhwc": baseline}, results[name])
        for name in ("full-nchw", "full-nhwc"):
            print(f"{task}/{name} vs packaged CPU:")
            compare(reference, results[name])
            for key, baseline in reference.items():
                np.testing.assert_allclose(results[name][key], baseline, rtol=0, atol=1e-4)
        print(f"{task}: CPU hypotheses compared with live HTP")
        for name, feed in {
            "original_rgb": image,
            "swapped_bgr": np.ascontiguousarray(image[..., ::-1]),
            "chw_bytes_read_as_hwc": np.ascontiguousarray(image.transpose(0, 3, 1, 2)).reshape(image.shape),
            "hwc_bytes_read_as_chw": image.reshape(nchw.shape).transpose(0, 2, 3, 1).copy(),
        }.items():
            print(f"{task}/{name} vs live:")
            compare(cpu(model_path, feed), live)
        for name, feed in {
            "no_centering": image.astype(np.float32).transpose(0, 3, 1, 2).copy(),
            "center_and_divide_128": nchw / np.float32(128.0),
        }.items():
            print(f"{task}/{name} vs live:")
            compare(cpu(variant_dir / "full-nchw.onnx", feed), live)

        rounded_names = {name for node in parameters.graph.node if node.op_type in {"Conv", "Gemm"} for name in node.input[1:]}
        for item in parameters.graph.initializer:
            if item.name in rounded_names:
                array = numpy_helper.to_array(item)
                rounded = array.astype(np.float16).astype(np.float32)
                assert np.isfinite(rounded).all()
                item.CopyFrom(numpy_helper.from_array(rounded, item.name))
        scratch = variant_dir / "weights-rounded-cpu-only.onnx"
        try:
            onnx.save(parameters, scratch)
            rounded = cpu(scratch, image)
        finally:
            scratch.unlink(missing_ok=True)
        print(f"{task}/conv_gemm_fp16_weight_bias_roundtrip vs CPU:")
        compare(reference, rounded)
        print(f"{task}/conv_gemm_fp16_weight_bias_roundtrip vs live:")
        compare(rounded, live)
        if task == "recognition":
            trunk = results["trunk"]["679"]
            gemm = next(node for node in parameters.graph.node if node.op_type == "Gemm")
            exact = onnx.load(model_path)
            weights, bias = (numpy_helper.to_array(next(item for item in exact.graph.initializer if item.name == name))
                             for name in gemm.input[1:])
            for name, features in {"chw": trunk, "hwc_misflatten": trunk.transpose(0, 2, 3, 1)}.items():
                logits = features.reshape(1, -1) @ weights.T + bias
                embedding = logits / np.linalg.norm(logits)
                print(f"{task}/{name} CPU flatten vs live:")
                compare({"embedding": embedding}, live)
                if name == "chw":
                    np.testing.assert_allclose(embedding, reference["embedding"], rtol=0, atol=1e-4)
    finally:
        external.unlink()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("original_payload", type=Path)
    parser.add_argument("live_results", type=Path)
    parser.add_argument("overlay_payload", type=Path)
    args = parser.parse_args()
    for task in TASKS:
        build_task(args.original_payload, args.overlay_payload, args.live_results, task)


if __name__ == "__main__":
    main()
