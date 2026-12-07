# 单算子 ONNX Conv 转 Winograd

`conv3x3.onnx` 只有一个 ONNX `Conv` 节点，opset 为 18。卷积核为
`3×3`，stride 和 dilation 均为 1，无 padding，无 bias，group 为 1。

| 张量 | 形状 | 布局 |
| --- | --- | --- |
| 输入 `x` | `1×4×16×16` | NCHW |
| 权重 `w` | `16×4×3×3` | FCHW |
| 输出 `y` | `1×16×14×14` | NCHW |

全部张量为 FP32。权重是第二个运行时输入，因此 IR 中可以看到
Winograd filter transform。生成脚本使用固定随机种子，并用 NumPy 直接滑窗卷积
计算参考结果。参考计算使用 FP64 累加，然后转换为 FP32。

## 编译、执行和采集 trace

从 IREE 仓库根目录运行以下命令。需要已有的 `.venv` 和 `build/`，
且 IREE 已构建 Python 编译器绑定、ONNX 输入插件、LLVM CPU 后端和
`local-task` 驱动。

```bash
uv pip install --python .venv/bin/python -r alan_iree/onnx_conv_example/requirements.txt
./alan_iree/onnx_conv_example/run.sh
```

脚本重新生成 ONNX 和测试输入，用 IREE 的 ONNX importer 转成 Torch MLIR，
再用 `iree-compile --iree-input-type=onnx` 编译。预处理阶段显式运行
`iree-linalg-ext-convert-conv2d-to-winograd{replace-all-convs}`。
脚本检查 preprocessing IR 中存在三个 Winograd transform 和一个
`linalg.batch_matmul`，然后运行 VMFB 并逐元素对比参考输出。
VMFB 按本机 CPU 编译，换机器后可重新运行脚本生成。

预期结果为 `[SUCCESS] all function outputs matched their expected values.`

## 查看产物

所有运行产物都在 `alan_iree/onnx_conv_example/output/`。其中
`phases/conv_torch.3.preprocessing.mlir` 显示了 Winograd F(6,3) 的
filter transform、input transform、batched matmul 和 output transform。

| 文件 | 内容 |
| --- | --- |
| `conv3x3.onnx` | 仓库样例模型的重新生成版本 |
| `conv.torch.mlir` / `conv.vmfb` | 导入后的 IR / 可执行模块 |
| `x.npy` / `w.npy` / `expected.npy` | 输入、权重和参考输出 |
| `run.txt` / `vm-trace.log` | 数值校验结果 / IREE VM 指令 trace |
| `conv.ireereplay` | HAL 捕获，可用 `iree-run-replay` 重放 |
| `conv.ireeprof` / `dispatch.jsonl` | HAL 重放的 CPU 侧 profile / 逐 dispatch 事件 |

```bash
out=alan_iree/onnx_conv_example/output
rg 'winograd\.|linalg.batch_matmul' "$out/phases/conv_torch.3.preprocessing.mlir"
head -20 "$out/vm-trace.log"
build/tools/iree-dump-replay "$out/conv.ireereplay"
build/tools/iree-profile dispatch --dispatch_events --format=jsonl "$out/conv.ireeprof"
```

VM trace 记录原始运行的字节码指令。CPU dispatch 计时来自 HAL 重放阶段，
可用来查看 dispatch 名称、顺序和各次执行耗时。两种采集都使用已有的 IREE 工具。

## 在 VS Code 调试编译器

1. 首次运行 `./alan_iree/onnx_conv_example/run.sh`，生成 `output/conv.torch.mlir` 和用于校验的张量。
2. 在 CMake Tools 中用 **CMake: Set Debug Target** 选择 `iree-compile`，再用 **CMake: Debug** 启动编译器。当前工作区的 `.vscode/settings.json` 已配置示例参数。每个 stage 的 IR 在 `output/phases/`，每个 MLIR pass 结束后的 IR 按操作保存在 `output/passes/`，编译阶段计时会显示在调试输出里。
3. 编译结束后，通过 **Tasks: Run Task** 运行 **ONNX Conv: run VMFB with tracing**。该任务执行刚生成的 VMFB，校验结果并刷新 VM 指令 trace、HAL replay 和 CPU dispatch 计时。终端等效命令为 `./alan_iree/onnx_conv_example/run.sh --run-only`。
