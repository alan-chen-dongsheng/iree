"""Generate a single ONNX Conv and deterministic reference tensors."""

import argparse
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()

    input_shape = (1, 4, 16, 16)
    weight_shape = (16, 4, 3, 3)
    output_shape = (1, 16, 14, 14)

    def value_info(name, shape):
        return helper.make_tensor_value_info(name, TensorProto.FLOAT, shape)

    conv = helper.make_node(
        "Conv", ["x", "w"], ["y"],
        kernel_shape=[3, 3], strides=[1, 1], dilations=[1, 1],
        pads=[0, 0, 0, 0], group=1,
    )
    graph = helper.make_graph(
        [conv], "conv3x3",
        [value_info("x", input_shape), value_info("w", weight_shape)],
        [value_info("y", output_shape)],
    )
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 18)])
    onnx.checker.check_model(model)
    onnx.save(model, args.model)

    args.output_dir.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(0)
    x = rng.uniform(-1, 1, input_shape).astype(np.float32)
    w = rng.uniform(-1, 1, weight_shape).astype(np.float32)
    windows = np.lib.stride_tricks.sliding_window_view(x, (3, 3), axis=(2, 3))
    expected = np.einsum("nchwij,fcij->nfhw", windows, w, dtype=np.float64)
    np.save(args.output_dir / "x.npy", x)
    np.save(args.output_dir / "w.npy", w)
    np.save(args.output_dir / "expected.npy", expected.astype(np.float32))


if __name__ == "__main__":
    main()
