#!/bin/sh
# Self-bootstrap check. stage1 is wawk.wasm built by host awk,
# stage2 is built by wawk running on stage1, stage3 by wawk running on stage2.
# stage2 == stage3 is the test. stage1 == stage2 too, while host awk & wawk agree.
# Leaves wawk.wasm as stage1
set -e
export LC_ALL=C
dir=$(mktemp -d)
awk -f rt/make.awk rt/main.wa "$dir/stage1.wasm"
cp "$dir/stage1.wasm" wawk.wasm
node main.js -f rt/make.awk rt/main.wa "$dir/stage2.wasm"
cp "$dir/stage2.wasm" wawk.wasm
node main.js -f rt/make.awk rt/main.wa "$dir/stage3.wasm"
cp "$dir/stage1.wasm" wawk.wasm
cmp "$dir/stage2.wasm" "$dir/stage3.wasm"
echo 'stage2 == stage3'
cmp "$dir/stage1.wasm" "$dir/stage2.wasm" && echo 'stage1 == stage2'
rm -r "$dir"
