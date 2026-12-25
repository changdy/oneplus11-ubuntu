"""Transparent runtime hook for immich-machine-learning:qnn on PHB110 Hexagon v73 HTP.

Optimizations applied automatically when MACHINE_LEARNING_QNN=true:
1. Preproc stripping (zero weight duplication):
   QNN HTP mishandles leading uint8 Cast->Transpose(->Sub(127.5)) preprocessing
   nodes in Immich v2 vision models (facial-recognition, CLIP visual, and OCR
   detection/recognition). This hook creates a tiny per-shape float32 NCHW
   wrapper .onnx sidecar next to the original model (reusing model.safetensors)
   and executes the trivial cast/transpose(/sub) on CPU:
   - buffalo_l v2 detection/recognition: 120 / 133 nodes on HTP, box delta 0 px,
     cosine ~0.9991–0.999998.
   - CLIP ViT-B-32__openai v2 visual: 266 nodes on HTP, cosine ~0.99995 (vs 0.458).
   - CLIP v2 textual: untouched, 266 nodes on HTP, cosine ~0.999992.
   - PP-OCRv5_mobile / PP-OCRv6_tiny v2 det & rec: 166–200 / 91–170 nodes on HTP,
     exact EN+ZH text match (vs cos=0.000000 / garbage on unstripped uint8).
2. HTP performance & power tuning:
   Immich's default QNN options omit htp_performance_mode, leaving Hexagon v73
   at low clock (~20 ms det). Using sustained_high_performance (note: 'burst'
   fails CreateHtpPowerConfigId on PHB110 QNN 2.52.0) with post-run power drop
   (low_power_saver), O3 graph finalization, 8 MB VTCM, shared memory allocator,
   FP16 precision + overflow clamping, high context priority, and 100 us RPC
   latency cuts latency ~3-4x further (buffalo_l det 5.8 ms, rec 2.7 ms, batch-4
   rec 10.3 ms = 131x CPU).
3. QNN context binary caching (ep.context_enable=1, ep.context_embed_mode=0):
   Caches compiled HTP context binaries under each graph's /cache/.../qnn/<shape>/
   directory (invalidated automatically when source or options change), cutting
   cold-start load time by 4-8x (160-310 ms vs 700-1900 ms).
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import threading
from pathlib import Path
from typing import Any

import numpy as np

SIDECAR_PREFIX = ".salami-nchw"
_QNN_LOCK = threading.RLock()
DEFAULT_PERF_MODE = "sustained_high_performance"
DEFAULT_POST_RUN_MODE = "low_power_saver"
DEFAULT_VTCM_MB = "8"
DEFAULT_OPT_MODE = "3"
DEFAULT_RPC_LATENCY = "100"


def _read_scalar_float(src_path: Path, tensor: Any) -> float | None:
    from onnx import numpy_helper

    if tensor.data_location == 1:  # TensorProto.EXTERNAL
        ext = {e.key: e.value for e in tensor.external_data}
        loc = ext.get("location")
        if not loc:
            return None
        data_file = src_path.parent / loc
        if not data_file.is_file():
            return None
        offset = int(ext.get("offset", "0"))
        length = int(ext.get("length", "0"))
        raw = bytearray()
        with data_file.open("rb") as fh:
            fh.seek(offset)
            raw = fh.read(length if length > 0 else 8)
        if tensor.data_type == 1 and len(raw) >= 4:  # FLOAT
            return float(np.frombuffer(raw[:4], dtype=np.float32)[0])
        if tensor.data_type == 10 and len(raw) >= 2:  # FLOAT16
            return float(np.frombuffer(raw[:2], dtype=np.float16)[0])
        if tensor.data_type == 11 and len(raw) >= 8:  # DOUBLE
            return float(np.frombuffer(raw[:8], dtype=np.float64)[0])
        return None
    arr = numpy_helper.to_array(tensor)
    if arr.size != 1:
        return None
    return float(arr.item())


def _resolve_nchw_shape(model: Any, pins: dict[str, int], forced_hw: int | None = None) -> list[int] | None:
    inp_shape = model.graph.input[0].type.tensor_type.shape.dim
    if len(inp_shape) != 4:
        return None
    c_dim = inp_shape[3].dim_value
    if c_dim != 3:
        return None

    def _pick(dim: Any, key: str, fallback: int | None = None) -> int:
        if dim.dim_value > 0:
            return int(dim.dim_value)
        if key in pins and pins[key] > 0:
            return int(pins[key])
        if dim.dim_param in pins and pins[dim.dim_param] > 0:
            return int(pins[dim.dim_param])
        if fallback is not None:
            return int(fallback)
        return 0

    b = _pick(inp_shape[0], "batch", 1)
    h = forced_hw if forced_hw is not None else _pick(inp_shape[1], "height")
    w = forced_hw if forced_hw is not None else _pick(inp_shape[2], "width")
    if b <= 0 or h <= 0 or w <= 0:
        return None
    return [b, 3, h, w]


def _shape_label(shape: list[int]) -> str:
    return f"b{shape[0]}_h{shape[2]}_w{shape[3]}"


def _strip_uint8_preproc(
    src_path: Path,
    pins: dict[str, int],
    expect_sub_127_5: bool,
    forced_hw: int | None = None,
) -> Path:
    import onnx
    from onnx import TensorProto, helper

    model = onnx.load(str(src_path), load_external_data=False)
    if model.graph.input[0].type.tensor_type.elem_type != TensorProto.UINT8:
        return src_path

    nchw = _resolve_nchw_shape(model, pins, forced_hw=forced_hw)
    if nchw is None:
        return src_path

    sidecar = src_path.with_name(f"{src_path.stem}{SIDECAR_PREFIX}-{_shape_label(nchw)}.onnx")
    if sidecar.is_file() and sidecar.stat().st_mtime >= src_path.stat().st_mtime:
        return sidecar

    if expect_sub_127_5:
        if len(model.graph.node) < 4:
            return src_path
        cast, trans, sub, conv = model.graph.node[:4]
        if [n.op_type for n in (cast, trans, sub, conv)] != ["Cast", "Transpose", "Sub", "Conv"]:
            return src_path
        sub_init = next((t for t in model.graph.initializer if t.name == sub.input[1]), None)
        if sub_init is None:
            return src_path
        sub_val = _read_scalar_float(src_path, sub_init)
        if sub_val is None or abs(sub_val - 127.5) > 1e-4:
            return src_path
        prefix_len = 3
        old_out = sub.output[0]
        removed = {cast.output[0], trans.output[0], sub.output[0]}
        drop_init = sub.input[1]
    else:
        if len(model.graph.node) < 3:
            return src_path
        cast, trans, conv = model.graph.node[:3]
        if [n.op_type for n in (cast, trans, conv)] != ["Cast", "Transpose", "Conv"]:
            return src_path
        prefix_len = 2
        old_out = trans.output[0]
        removed = {cast.output[0], trans.output[0]}
        drop_init = None

    for node in model.graph.node[prefix_len:]:
        for idx, name in enumerate(node.input):
            if name == old_out:
                node.input[idx] = "image"
    del model.graph.node[:prefix_len]

    if drop_init is not None:
        still_used = {inp for n in model.graph.node for inp in n.input}
        kept_inits = [t for t in model.graph.initializer if t.name != drop_init or t.name in still_used]
        del model.graph.initializer[:]
        model.graph.initializer.extend(kept_inits)

    new_in = helper.make_tensor_value_info("image", TensorProto.FLOAT, nchw)
    model.graph.input[0].CopyFrom(new_in)

    kept_vi = [vi for vi in model.graph.value_info if vi.name not in removed]
    del model.graph.value_info[:]
    model.graph.value_info.extend(kept_vi)

    tmp = sidecar.with_name(f".{sidecar.name}.{os.getpid()}.tmp")
    onnx.save(model, str(tmp))
    tmp.replace(sidecar)
    return sidecar


def _build_qnn_options(base_opts: dict[str, Any]) -> dict[str, Any]:
    opts = dict(base_opts)
    if opts.get("backend_type", "htp") != "htp":
        return opts

    perf_mode = os.environ.get("SALAMI_QNN_PERF_MODE", DEFAULT_PERF_MODE).strip()
    if perf_mode:
        opts.setdefault("htp_performance_mode", perf_mode)

    post_run = os.environ.get("SALAMI_QNN_PERF_MODE_POST_RUN", DEFAULT_POST_RUN_MODE).strip()
    if post_run:
        opts.setdefault("htp_perf_mode_post_run", post_run)

    opt_mode = os.environ.get("SALAMI_QNN_OPT_MODE", DEFAULT_OPT_MODE).strip()
    if opt_mode:
        opts.setdefault("htp_graph_finalization_optimization_mode", opt_mode)

    fp16 = os.environ.get("SALAMI_QNN_FP16", "1").strip()
    if fp16 in {"0", "1"}:
        opts.setdefault("enable_htp_fp16_precision", fp16)
        if fp16 == "1":
            opts.setdefault("enable_htp_fp16_clamp_overflow", "1")

    vtcm = os.environ.get("SALAMI_QNN_VTCM_MB", DEFAULT_VTCM_MB).strip()
    if vtcm:
        opts.setdefault("vtcm_mb", vtcm)

    if os.environ.get("SALAMI_QNN_SHARED_MEM", "1") != "0":
        opts.setdefault("enable_htp_shared_memory_allocator", "1")

    prio = os.environ.get("SALAMI_QNN_PRIORITY", "high").strip()
    if prio:
        opts.setdefault("qnn_context_priority", prio)

    rpc_lat = os.environ.get("SALAMI_QNN_RPC_LATENCY", DEFAULT_RPC_LATENCY).strip()
    if rpc_lat:
        opts.setdefault("rpc_control_latency", rpc_lat)

    return opts


def _ctx_fingerprint(graph: Path, opts: dict[str, Any], pins: dict[str, int]) -> str:
    import onnxruntime as ort
    import onnxruntime_qnn as qnn

    st = graph.stat()
    # Exclude runtime-only perf/power/profiling knobs from the compiled binary key
    compile_keys = {
        "backend_type",
        "htp_graph_finalization_optimization_mode",
        "enable_htp_fp16_precision",
        "enable_htp_fp16_clamp_overflow",
        "vtcm_mb",
        "enable_htp_shared_memory_allocator",
    }
    payload = {
        "graph": graph.name,
        "size": st.st_size,
        "mtime_ns": st.st_mtime_ns,
        "pins": sorted(pins.items()),
        "ort": ort.__version__,
        "qnn": getattr(qnn, "__version__", ""),
        "opts": {k: v for k, v in sorted(opts.items()) if k in compile_keys},
    }
    return hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()[:16]


def _is_enabled(env_name: str, default: str = "1") -> bool:
    return os.environ.get(env_name, default).lower() not in {"0", "false", "no"}


def install() -> None:
    if os.environ.get("MACHINE_LEARNING_QNN", "").lower() not in {"1", "true", "yes"}:
        return
    if not _is_enabled("SALAMI_QNN_NCHW_FIX", "1"):
        return

    import math

    import cv2
    import onnxruntime as ort
    from immich_ml.config import log
    from immich_ml.models.clip import visual as clip_vis_mod
    from immich_ml.models.facial_recognition import detection as det_mod
    from immich_ml.models.facial_recognition import recognition as rec_mod
    from immich_ml.models.facial_recognition._ops import ALIGNED_SIZE, align_face, decode_scrfd, nms
    from immich_ml.models.ocr import detection as ocr_det_mod
    from immich_ml.models.ocr import recognition as ocr_rec_mod
    from immich_ml.models.transforms import decode_pil, letterbox, widen
    from immich_ml.schemas import Shape
    from immich_ml.sessions import ort as ort_mod
    from immich_ml.sessions.policy import runs
    from PIL import Image

    orig_session = ort_mod.GraphSpec.session
    orig_provider_options = ort_mod.GraphSpec.provider_options.func  # cached_property underlying function

    def patched_provider_options(self: Any) -> list[dict[str, Any]]:
        opts_list = list(orig_provider_options(self))
        if self.provider == ort_mod.QNN_PROVIDER and opts_list:
            opts_list[0] = _build_qnn_options(opts_list[0])
        return opts_list

    def _maybe_strip_for_qnn(self: Any, graph: Path) -> Path:
        s = graph.as_posix()
        if SIDECAR_PREFIX in graph.name or s.endswith(".ctx.onnx"):
            return graph
        pins = dict(self.pins)
        if "/facial-recognition/" in s and "/detection/" in s:
            return _strip_uint8_preproc(graph, pins, expect_sub_127_5=True, forced_hw=pins.get("height", 640))
        if "/facial-recognition/" in s and "/recognition/" in s:
            return _strip_uint8_preproc(graph, pins, expect_sub_127_5=True, forced_hw=112)
        if "/clip/" in s and "/visual/" in s:
            return _strip_uint8_preproc(graph, pins, expect_sub_127_5=False)
        if "/ocr/" in s and "/detection/" in s:
            return _strip_uint8_preproc(graph, pins, expect_sub_127_5=True)
        if "/ocr/" in s and "/recognition/" in s:
            return _strip_uint8_preproc(graph, pins, expect_sub_127_5=True)
        return graph

    def _create_qnn_session(
        self: Any,
        model_path: Path,
        opts: dict[str, Any],
        ctx_save_path: Path | None = None,
    ) -> ort.InferenceSession:
        device = ort_mod._plugin_device(ort_mod.QNN_PROVIDER)
        if device is None:
            raise RuntimeError(f"{ort_mod.QNN_PROVIDER} has no compatible device")
        so = self.sess_options()
        so.add_session_config_entry("session.record_ep_graph_assignment_info", "1")
        if ctx_save_path is not None:
            so.add_session_config_entry("ep.context_enable", "1")
            so.add_session_config_entry("ep.context_file_path", ctx_save_path.as_posix())
            so.add_session_config_entry("ep.context_embed_mode", "0")
        so.add_provider_for_devices([device], opts)
        return ort.InferenceSession(
            model_path.as_posix(),
            sess_options=so,
            disabled_optimizers=self.disabled_optimizers,
        )

    def patched_session(self: Any, graph: Path, sess_options: Any = None) -> Any:
        if self.provider != ort_mod.QNN_PROVIDER or sess_options is not None:
            return orig_session(self, graph, sess_options)

        with _QNN_LOCK:
            return _patched_qnn_session_locked(self, graph)

    def _patched_qnn_session_locked(self: Any, graph: Path) -> Any:
        graph = _maybe_strip_for_qnn(self, graph)
        opts = _build_qnn_options(self.provider_options[0])
        use_ctx = _is_enabled("SALAMI_QNN_CTX_CACHE", "1") and opts.get("backend_type", "htp") == "htp"

        if use_ctx:
            ctx_dir = self.directory / "ctx"
            ctx_onnx = ctx_dir / "model.ctx.onnx"
            meta_path = ctx_dir / "meta.json"
            fp = _ctx_fingerprint(graph, opts, dict(self.pins))
            # Check if a fresh compiled context binary already exists
            if ctx_onnx.is_file() and meta_path.is_file():
                try:
                    meta = json.loads(meta_path.read_text(encoding="utf-8"))
                    if meta.get("fingerprint") == fp:
                        session = _create_qnn_session(self, ctx_onnx, opts)
                        info = session.get_provider_graph_assignment_info()
                        npu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == ort_mod.QNN_PROVIDER)
                        cpu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == "CPUExecutionProvider")
                        log.info(
                            f"Loaded cached QNN context for {graph.name} {dict(self.pins)} "
                            f"(ep_ctx={npu_nodes}, cpu={cpu_nodes}, mode={opts.get('htp_performance_mode')})"
                        )
                        return session
                except Exception as exc:
                    log.warning(f"QNN context cache load failed for {graph.name}, recompiling: {exc}")

            # Compile and persist context binary
            try:
                if ctx_dir.exists():
                    shutil.rmtree(ctx_dir, ignore_errors=True)
                ctx_dir.mkdir(parents=True, exist_ok=True)
                session = _create_qnn_session(self, graph, opts, ctx_save_path=ctx_onnx)
                if ctx_onnx.is_file():
                    meta_path.write_text(json.dumps({"fingerprint": fp}), encoding="utf-8")
                info = session.get_provider_graph_assignment_info()
                npu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == ort_mod.QNN_PROVIDER)
                cpu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == "CPUExecutionProvider")
                log.info(
                    f"Compiled & cached QNN context for {graph.name} {dict(self.pins)} "
                    f"(qnn={npu_nodes}, cpu={cpu_nodes}, mode={opts.get('htp_performance_mode')})"
                )
                return session
            except Exception as exc:
                log.warning(f"QNN context caching failed for {graph.name}, falling back to direct compile: {exc}")
                shutil.rmtree(ctx_dir, ignore_errors=True)

        session = _create_qnn_session(self, graph, opts)
        info = session.get_provider_graph_assignment_info()
        npu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == ort_mod.QNN_PROVIDER)
        cpu_nodes = sum(len(sg.get_nodes()) for sg in info if sg.ep_name == "CPUExecutionProvider")
        log.info(
            f"Initialized {graph.name} {dict(self.pins)} on QNN HTP "
            f"(qnn={npu_nodes}, cpu={cpu_nodes}, mode={opts.get('htp_performance_mode')})"
        )
        return session

    orig_det = det_mod.FaceDetector._predict
    orig_rec = rec_mod.FaceRecognizer._predict
    orig_clip_transform = clip_vis_mod.OpenClipVisualEncoder.transform
    orig_ocr_det_transform = ocr_det_mod.TextDetector._transform
    orig_ocr_rec_predict = ocr_rec_mod.TextRecognizer._predict

    def patched_det(self: Any, inputs: Any, options: Any) -> Any:
        session = self.session.for_shape(self.shape_policy.dims[0])
        if session.normalizes_input:
            return orig_det(self, inputs, options)
        det_size = self.shape_policy.dims[0].height or 640
        canvas, scale = letterbox(decode_pil(inputs), det_size)
        blob = np.ascontiguousarray((canvas.astype(np.float32) - np.float32(127.5)).transpose(2, 0, 1)[None])
        heads = [widen(head) for head in session.run(None, {session.get_inputs()[0].name: blob})]
        scores, boxes, kps = decode_scrfd(heads, det_size)
        candidates = scores >= options.min_score
        scores, boxes, kps = scores[candidates], boxes[candidates] / scale, kps[candidates] / scale
        keep = nms(boxes, scores)
        return {"boxes": boxes[keep].round(), "scores": scores[keep], "landmarks": kps[keep].reshape(-1, 5, 2)}

    def patched_rec(self: Any, inputs: Any, faces: Any, options: Any) -> Any:
        if faces["boxes"].shape[0] == 0:
            return []
        image = np.asarray(decode_pil(inputs), dtype=np.uint8)
        landmarks = faces["landmarks"]
        sizes = runs(len(landmarks), self.session.batches)
        if self.session.for_shape(Shape(sizes[0])).normalizes_input:
            return orig_rec(self, inputs, faces, options)
        crops = np.empty((len(landmarks), ALIGNED_SIZE, ALIGNED_SIZE, 3), dtype=np.uint8)
        for crop, kps in zip(crops, landmarks):
            align_face(image, kps, crop)
        crops = np.ascontiguousarray((crops.astype(np.float32) - np.float32(127.5)).transpose(0, 3, 1, 2))
        embeddings = self._predict_batch(crops, sizes)
        return self.postprocess(faces, embeddings)

    def patched_clip_transform(self: Any, session: Any, image: Any) -> Any:
        if session.normalizes_input:
            return orig_clip_transform(self, session, image)
        if os.environ.get("MACHINE_LEARNING_QNN", "").lower() in {"1", "true", "yes"}:
            image = self._resize(image)
            rgb = np.asarray(image if image.mode == "RGB" else image.convert("RGB"), dtype=np.float32)
            return {"image": np.ascontiguousarray(rgb.transpose(2, 0, 1)[None])}
        return orig_clip_transform(self, session, image)

    def patched_ocr_det_transform(self: Any, img: Any, max_resolution: int) -> Any:
        ratio = min(max_resolution / min(img.height, img.width), 1.0)
        content_h = max(self._round32(img.height * ratio), 32)
        content_w = max(self._round32(img.width * ratio), 32)
        canvas = self._canvas(self.session.shapes, content_h, content_w)
        session = self.session.for_shape(Shape(batch=1, height=canvas[0], width=canvas[1]))
        if session.normalizes_input:
            return orig_ocr_det_transform(self, img, max_resolution)
        # v2 OCR stripped sidecar expects raw RGB float32 minus 127.5 in NCHW (BGR + 1/127.5 folded in Conv0)
        scale = min(canvas[0] / content_h, canvas[1] / content_w, 1.0)
        content_h = min(max(self._round32(content_h * scale), 32), canvas[0])
        content_w = min(max(self._round32(content_w * scale), 32), canvas[1])
        resized = img.resize((content_w, content_h), resample=Image.Resampling.LANCZOS)
        if resized.mode != "RGB":
            resized = resized.convert("RGB")
        array = np.asarray(resized, dtype=np.float32)
        height, width = canvas
        out = np.full((1, 3, height, width), np.float32(-127.5), dtype=np.float32)
        out[0, :, :content_h, :content_w] = (array - np.float32(127.5)).transpose(2, 0, 1)
        return session, out, (content_h, content_w)

    def patched_ocr_rec_predict(self: Any, img: Any, texts: Any, options: Any) -> Any:
        boxes, box_scores = texts["boxes"], texts["scores"]
        if boxes.shape[0] == 0:
            return self._empty

        widths, heights, coeffs = self._crop_geometry(boxes)
        upright = heights * 2 >= widths * 3
        ratios = np.where(upright, heights / widths, widths / heights)
        order = np.argsort(ratios)

        text_list: list[str] = [""] * len(order)
        score_list = np.zeros(len(order), dtype=np.float32)
        sized = runs(len(order), self.session.batches)
        bounds = [sum(sized[:index]) for index in range(len(sized))]
        chunked = [order[start : start + size] for start, size in zip(bounds, sized)]
        batch_widths = [self._width(int(ocr_rec_mod.REC_HEIGHT * ratios[chunk[-1]])) for chunk in chunked]
        graphs = [self.session.for_shape(Shape(len(chunk), width=width)) for chunk, width in zip(chunked, batch_widths)]
        if graphs[0].normalizes_input:
            return orig_ocr_rec_predict(self, img, texts, options)

        rec_h = ocr_rec_mod.REC_HEIGHT
        sizes = [len(chunk) * rec_h * width * 3 for chunk, width in zip(chunked, batch_widths)]
        buffer = np.empty(max(sizes), dtype=np.float32)
        for chunk, width, size, session in zip(chunked, batch_widths, sizes, graphs):
            images = buffer[:size].reshape((len(chunk), 3, rec_h, width))
            for i, index in enumerate(chunk):
                crop = self._crop(img, coeffs[index], widths[index], heights[index], upright[index])
                resized_w = max(1, min(width, math.ceil(rec_h * ratios[index])))
                resized = cv2.resize(crop, (resized_w, rec_h))
                images[i, :, :, :resized_w] = (resized.astype(np.float32) - np.float32(127.5)).transpose(2, 0, 1)
                if resized_w < width:
                    images[i, :, :, resized_w:] = np.float32(-0.5)  # matches uint8 pad=127 - 127.5

            outputs = session.run(None, {session.get_inputs()[0].name: images})
            if self.decoder is None:
                self.decoder = self._decoder(session)
            chunk_texts, chunk_scores = self.decoder(outputs)
            for index, text, score in zip(chunk, chunk_texts, chunk_scores):
                text_list[index] = text
                score_list[index] = score

        boxes[:, :, 0] /= img.width
        boxes[:, :, 1] /= img.height
        valid = score_list > options.min_score
        valid_list = valid.tolist()
        return {
            "box": boxes.reshape(-1, 8)[valid].reshape(-1),
            "text": [text for text, keep in zip(text_list, valid_list) if keep],
            "boxScore": box_scores[valid],
            "textScore": score_list[valid],
        }

    orig_ort_graph_init = ort_mod.OrtGraph.__init__

    def patched_ort_graph_init(self: Any, spec: Any) -> None:
        if spec.provider == ort_mod.QNN_PROVIDER:
            with _QNN_LOCK:
                orig_ort_graph_init(self, spec)
            self.lock = _QNN_LOCK
            return
        orig_ort_graph_init(self, spec)

    # Patch provider_options cached_property cleanly
    ort_mod.GraphSpec.provider_options = property(patched_provider_options)  # type: ignore[assignment]
    ort_mod.GraphSpec.session = patched_session
    ort_mod.OrtGraph.__init__ = patched_ort_graph_init
    det_mod.FaceDetector._predict = patched_det
    rec_mod.FaceRecognizer._predict = patched_rec
    clip_vis_mod.OpenClipVisualEncoder.transform = patched_clip_transform
    ocr_det_mod.TextDetector._transform = patched_ocr_det_transform
    ocr_rec_mod.TextRecognizer._predict = patched_ocr_rec_predict
