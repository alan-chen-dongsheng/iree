# IREE 本地构建与 VS Code 调试

这份指南记录当前工作区的 Linux 构建方式。IREE 使用 Clang、lld、Ninja 和
ccache，启用 LLVM CPU 编译后端、Python 绑定以及 `local-sync`、`local-task`
运行时驱动。命令均从 IREE 仓库根目录执行。

## 1. 恢复 Python 环境

准备 CMake、Ninja、Clang、lld、ccache、Git 和 uv。确保 LLVM、Torch-MLIR 等
子模块已检出，首次配置需要能拉取构建依赖。

```bash
git submodule update --init --recursive
uv venv --managed-python --python 3.12.16 .venv
uv pip sync --python .venv/bin/python requirements-iree-build.lock.txt
```

仓库根目录的 [requirements-iree-build.lock.txt](../requirements-iree-build.lock.txt)
记录构建环境的 Python 包版本。恢复时使用 `uv pip sync`。如需运行 ONNX 示例，
在同步后安装该示例的额外依赖。CMake 和 VS Code 直接指向 `.venv/bin/python`
和 `.venv/bin/pyright`，终端可按需运行 `source .venv/bin/activate`。

## 2. 配置和编译 IREE

以下命令与当前 CMake Tools 构建参数对应：

```bash
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DIREE_ENABLE_ASSERTIONS=ON \
  -DIREE_ENABLE_SPLIT_DWARF=ON \
  -DIREE_ENABLE_LLD=ON \
  -DCMAKE_C_COMPILER=/usr/bin/clang \
  -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  -DCMAKE_C_COMPILER_LAUNCHER=ccache \
  -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
  -DIREE_BUILD_PYTHON_BINDINGS=ON \
  -DPython3_EXECUTABLE="$PWD/.venv/bin/python" \
  -DPYRIGHT_EXECUTABLE="$PWD/.venv/bin/pyright" \
  -DCMAKE_INSTALL_PREFIX=/usr/local/cds_bin \
  -DIREE_TARGET_BACKEND_DEFAULTS=OFF \
  -DIREE_TARGET_BACKEND_LLVM_CPU=ON \
  -DIREE_HAL_DRIVER_DEFAULTS=OFF \
  -DIREE_HAL_DRIVER_LOCAL_SYNC=ON \
  -DIREE_HAL_DRIVER_LOCAL_TASK=ON
cmake --build build --parallel 6
build/tools/iree-compile --version
```

工具产物在 `build/tools/`，Python 模块分别在
`build/compiler/bindings/python/` 和 `build/runtime/bindings/python/`。
`CMAKE_INSTALL_PREFIX` 供以后显式安装使用，日常运行可直接使用 `build/` 内的工具。

```bash
PYTHONPATH="$PWD/build/compiler/bindings/python:$PWD/build/runtime/bindings/python" \
  .venv/bin/python -c 'import iree.compiler, iree.runtime; print(iree.runtime.get_driver("local-task"))'
```

本工作区此前遇到 uv Python 3.12 与系统头文件重定义
`_POSIX_C_SOURCE` 和 `_XOPEN_SOURCE`。本地修复将 Python include 目录标为
运行时绑定目标的系统头文件，保留 IREE 的 `-Werror`。移到新 checkout 时确认
包含 [runtime/bindings/python/CMakeLists.txt](../runtime/bindings/python/CMakeLists.txt)
中的这项修复。

## 3. VS Code 工作区配置

用 VS Code 打开 IREE 仓库根目录。安装 CMake Tools 和适用的 C/C++ 调试扩展，
以及 [LLVM MLIR 扩展](https://marketplace.visualstudio.com/items?itemName=llvm-vs-code-extensions.vscode-mlir)。
本机的 `.vscode/` 由仓库忽略，换 checkout 时需要复制或重建其中的本地配置。

- `.vscode/settings.json` 中的 `cmake.generator` 是 `Ninja`，
  `cmake.buildDirectory` 是 `${workspaceFolder}/build`。`cmake.configureArgs`
  使用上面的 CMake 参数，Python 和 Pyright 路径用 `${workspaceFolder}/.venv/bin/...`。
- 执行 **CMake: Configure**，再执行 **CMake: Build**。当前关闭了自动重新配置，
  修改 CMake 参数后手动执行 **CMake: Configure**。
- 当前工作区使用 clangd 做 C/C++ 代码导航，关闭 Microsoft C/C++ 扩展的
  IntelliSense。调试器仍可用于启动 CMake 目标。

### MLIR、PDLL 和 TableGen

先构建额外的 PDLL 和 TableGen 语言服务器：

```bash
cmake --build build --parallel 6 --target mlir-pdll-lsp-server tblgen-lsp-server
```

将以下设置合并到工作区的 `.vscode/settings.json`：

```json
{
    "mlir.enable": true,
    "mlir.server_path": "build/tools/iree-mlir-lsp-server",
    "mlir.pdll_enable": true,
    "mlir.pdll_server_path": "build/llvm-project/bin/mlir-pdll-lsp-server",
    "mlir.tablegen_enable": true,
    "mlir.tablegen_server_path": "build/llvm-project/bin/tblgen-lsp-server",
    "mlir.tablegen_compilation_databases": ["build/tablegen_compile_commands.yml"]
}
```

IREE 的 MLIR 语言服务器识别 IREE 方言。TableGen 使用构建生成的编译数据库。
PDLL 保留插件的数据库自动发现，当前配置没有生成 `pdll_compile_commands.yml`。

## 4. 调试 ONNX Conv 并保存 IR 和 Trace

```bash
uv pip install --python .venv/bin/python -r alan_iree/onnx_conv_example/requirements.txt
./alan_iree/onnx_conv_example/run.sh
```

脚本生成单算子 ONNX、导入 Torch MLIR、显式执行 Winograd 转换、编译 LLVM
CPU VMFB、用 `local-task` 运行并校验数值。产物位于
`alan_iree/onnx_conv_example/output/`。

在 VS Code 中把 CMake 调试目标选成 `iree-compile`，执行 **CMake: Debug**。
当前的 `cmake.debugConfig` 使用仓库根目录作为 `cwd`，输入和输出位于示例的
`output/`。设置 `args` 时使用下面的参数，每个参数占一个数组元素，
将路径前缀 `output` 替换为
`${workspaceFolder}/alan_iree/onnx_conv_example/output`：

```text
output/conv.torch.mlir
--iree-input-type=onnx
--iree-hal-target-backends=llvm-cpu
--iree-llvmcpu-target-cpu=host
--dump-compilation-phases-to=output/phases
--mlir-print-ir-after-all
--mlir-print-ir-tree-dir=output/passes
-o
output/conv.vmfb
```

`phases/` 保存各编译 stage，`passes/` 保存每次 MLIR pass 后的 IR。
当前 VS Code 调试配置把 Winograd 和 `--mlir-timing` 注释了。调试 Winograd
时取消下行对应参数的注释，调试编译计时时启用 `--mlir-timing`：

```text
--iree-preprocessing-pass-pipeline=builtin.module(util.func(iree-linalg-ext-convert-conv2d-to-winograd{replace-all-convs}))
```

编译后，运行 **Tasks: Run Task → ONNX Conv: run VMFB with tracing**。该任务
执行 `alan_iree/onnx_conv_example/run.sh --run-only`，并检查 preprocessing IR
包含 Winograd。使用这项任务前启用 Winograd 参数并重新编译。终端执行相同命令
会采集 `vm-trace.log`、`conv.ireereplay`、`conv.ireeprof` 和 `dispatch.jsonl`。
这些采集使用 VM 指令跟踪和 HAL replay/profile，当前 IREE 构建的 Tracy
运行时插桩开关为 OFF。

模型规格、输出文件和查看命令见 [ONNX Conv 示例](onnx_conv_example/README.md)。
