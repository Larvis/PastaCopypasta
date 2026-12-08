#!/bin/bash
# Тесты логики истории. XCTest не нужен: собирается обычный исполняемый файл.
set -euo pipefail

cd "$(dirname "$0")/.."

mkdir -p .build/module-cache
sources=()
for file in Sources/PastaCopypasta/*.swift; do
    [ "$(basename "$file")" = "main.swift" ] || sources+=("$file")
done

# swiftc принимает верхнеуровневый код только в файле с именем main.swift
mkdir -p .build/tests
cp Tests/HistoryTests.swift .build/tests/main.swift

xcrun --sdk macosx swiftc -swift-version 5 -Onone \
    -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path .build/module-cache \
    "${sources[@]}" .build/tests/main.swift -o .build/history-tests
.build/history-tests
