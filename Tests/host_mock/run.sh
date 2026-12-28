#!/bin/bash
# Host-side end-to-end test for the SDK dumper.
# Requires macOS with Xcode Command Line Tools (uses Mach-O/vm_read_overwrite and
# the macOS SDK; stub UIKit/MetalKit headers live in ./stubs).
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../.. && pwd)"
SDK="$(xcrun --show-sdk-path)"

OBJCXX=(clang++ -x objective-c++ -std=c++20 -fobjc-arc -isysroot "$SDK" -Istubs -I"$ROOT" -O0 -g
        -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Wno-missing-field-initializers)

rm -rf out *.o gen_main lookup_test header_test home __pycache__
mkdir -p out home

echo "[1/7] Compiling dumper + runtime helpers for host..."
"${OBJCXX[@]}" -c "$ROOT/Dumping/DumpSDK.mm" -o DumpSDK.o
"${OBJCXX[@]}" -c "$ROOT/Runtime/Class.mm" -o Class.o
clang++ -std=c++20 -isysroot "$SDK" -I"$ROOT" -O0 -g -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -c mock_il2cpp.cpp -o mock.o

echo "[2/7] Running dump against the mock IL2CPP runtime..."
"${OBJCXX[@]}" -c gen_main.mm -o gen_main.o
clang++ -isysroot "$SDK" -framework Foundation -o gen_main gen_main.o DumpSDK.o Class.o mock.o
./gen_main > run.log
cat run.log

echo "[3/7] Verifying generated SDK files..."
python3 verify.py

echo "[4/7] Testing generated StaticClasses.h against the mock runtime..."
"${OBJCXX[@]}" -c lookup_main.mm -o lookup_main.o
clang++ -isysroot "$SDK" -framework Foundation -o lookup_test lookup_main.o Class.o mock.o DumpSDK.o
./lookup_test

echo "[5/7] Compiling generated il2cpp.h and checking field layout..."
clang++ -std=c++20 -isysroot "$SDK" header_test.cpp -o header_test
./header_test
clang -x c -std=c11 -isysroot "$SDK" -fsyntax-only out/il2cpp.h
echo "C syntax: OK"

echo "[6/7] Checking generated TypeInfos.h and ida_py3.py..."
clang++ -std=c++20 -isysroot "$SDK" -Wno-pragma-once-outside-header -fsyntax-only -x c++ out/TypeInfos.h
python3 -m py_compile out/ida_py3.py
rm -rf out/__pycache__

echo "[7/7] All host tests passed."
