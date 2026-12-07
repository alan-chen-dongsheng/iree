#!/usr/bin/env bash
set -euo pipefail

example_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd -- "$example_dir/../.." && pwd)"
python="$repo/.venv/bin/python"
tools="$repo/build/tools"
out="$example_dir/output"
mkdir -p "$out/phases"

case "${1:-}" in
  "")
    "$python" "$example_dir/generate.py" \
      --model "$out/conv3x3.onnx" --output-dir "$out"
    PYTHONPATH="$repo/build/compiler/bindings/python" \
      "$python" -m iree.compiler.tools.import_onnx "$out/conv3x3.onnx" \
      -o "$out/conv.torch.mlir"

    pipeline='builtin.module(util.func(iree-linalg-ext-convert-conv2d-to-winograd{replace-all-convs}))'
    "$tools/iree-compile" "$out/conv.torch.mlir" \
      --iree-input-type=onnx --iree-hal-target-backends=llvm-cpu \
      --iree-llvmcpu-target-cpu=host \
      --iree-preprocessing-pass-pipeline="$pipeline" \
      --dump-compilation-phases-to="$out/phases" -o "$out/conv.vmfb"
    ;;
  --run-only)
    ;;
  *)
    printf 'Usage: %s [--run-only]\n' "$0" >&2
    exit 2
    ;;
esac

preprocessing="$out/phases/conv_torch.3.preprocessing.mlir"
for op in iree_linalg_ext.winograd.{filter,input,output}_transform linalg.batch_matmul; do
  if ! grep -Fq "$op" "$preprocessing"; then
    printf 'Missing %s in %s\n' "$op" "$preprocessing" >&2
    exit 1
  fi
done

"$tools/iree-run-module" --device=local-task --module="$out/conv.vmfb" \
  --function=conv3x3 --input="@$out/x.npy" --input="@$out/w.npy" \
  --expected_output="@$out/expected.npy" --trace_execution=true \
  --device_replay_output="$out/conv.ireereplay" \
  2>"$out/vm-trace.log" | tee "$out/run.txt"
test -s "$out/vm-trace.log"

"$tools/iree-run-replay" --device=local-task \
  --device_profiling_mode=queue-events,host-execution,executable-metadata \
  --device_profiling_output="$out/conv.ireeprof" "$out/conv.ireereplay"
"$tools/iree-profile" dispatch --dispatch_events --format=jsonl \
  "$out/conv.ireeprof" > "$out/dispatch.jsonl"
grep -Fq '"type":"host_dispatch_event"' "$out/dispatch.jsonl"
printf 'Artifacts: %s\n' "$out"
