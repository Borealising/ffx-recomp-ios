#!/bin/bash
# Optional disc coverage needs a previous --target mac build in the same work directory.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
engine="$PWD/framework/engines/ps2-native-recomp"
work="${FFX_WORK:-$HOME/Library/Developer/FFX-Recomp-iOS}"
python3 - "$PWD" "$work" <<'PY'
from pathlib import Path
import sys
root,work=map(lambda p:Path(p).resolve(),sys.argv[1:])
if work==root or root in work.parents:
    sys.exit("Keep generated test files outside the repository.")
PY
tests="$work/tests"
mkdir -p "$tests"
python3 -m unittest discover -s ios/tests
compile=(xcrun clang++ -std=c++20 -O2 -ffp-contract=off -I"$engine/host" -I"$engine/recomp" -I"$engine/runtime/include")
"${compile[@]}" "$engine/tests/stick_map.cpp" -o "$tests/check-sticks"
"$tests/check-sticks"
"${compile[@]}" ios/tests/pad.cpp -o "$tests/check-pad"
"$tests/check-pad"
echo "Touch and controller input passed"
"${compile[@]}" -fsyntax-only ios/tests/picture.cpp
echo "Render limits and filter combinations passed"
"${compile[@]}" -I"$engine/runtime/src" ios/tests/hardware_rules.cpp -o "$tests/check-hardware-rules"
"$tests/check-hardware-rules"
"${compile[@]}" ios/tests/performance.cpp -o "$tests/check-performance"
"$tests/check-performance"
"${compile[@]}" ios/tests/effect_inventory.cpp -o "$tests/check-effect-inventory"
"$tests/check-effect-inventory"
"${compile[@]}" -I"$engine/runtime/src" ios/tests/spatial_glyphs.cpp -o "$tests/check-glyphs"
"$tests/check-glyphs"
"${compile[@]}" -I"$engine/runtime/src" -fobjc-arc -fno-modules ios/tests/native_text.mm -framework Foundation -framework Metal -o "$tests/check-native-text"
"$tests/check-native-text"
"${compile[@]}" -DPS2_AOT_ONLY -I"$engine/runtime/src" "$engine/runtime/src/gs/queue.cpp" ios/tests/queue.cpp -o "$tests/check-queue"
"$tests/check-queue"
"${compile[@]}" "$engine/host/stretch.cpp" "$engine/tests/stretch_test.cpp" -o "$tests/check-stretch"
"$tests/check-stretch" > "$tests/audio-upstream.log" || { grep FAIL "$tests/audio-upstream.log" || true; exit 1; }
tail -1 "$tests/audio-upstream.log"
"${compile[@]}" "$engine/host/stretch.cpp" ios/tests/audio.cpp -o "$tests/check-audio"
"$tests/check-audio"
"${compile[@]}" "$engine/host/stretch.cpp" ios/tests/pipe.cpp -o "$tests/check-pipe"
"$tests/check-pipe"
cmake -S "$engine" -B "$tests" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DPS2_AOT_ONLY=ON
targets=(ps2icachetest ps2dispatchmoduletest ps2savetest ps2savenamestest ps2pacetest ps2mmitest ps2disclayerstest)
cmake --build "$tests" --target "${targets[@]}" --parallel 4
"${compile[@]}" ios/tests/static_dispatch.cpp "$tests/libps2runtime.a" -o "$tests/check-dispatch"
"${compile[@]}" -I"$engine/runtime/src" ios/tests/card_recovery.cpp "$tests/libps2runtime.a" -o "$tests/check-card-recovery"
"${compile[@]}" -I"$engine/runtime/src" ios/tests/quick_choice.cpp "$tests/libps2runtime.a" -o "$tests/check-quick-choice"
"${compile[@]}" -I"$engine/runtime/src" ios/tests/aspect.cpp "$tests/libps2runtime.a" -o "$tests/check-aspect"
for program in "${targets[@]}" check-dispatch check-card-recovery check-quick-choice check-aspect; do
    (cd "$tests" && "./$program" > "$program.log" 2>&1) || { echo "Failed. See $tests/$program.log"; exit 1; }
    echo "$program passed"
done
if [[ $# == 1 ]]; then
    python3 - "$1" "$work/disc.json" <<'PY'
from pathlib import Path
import json,sys
sys.path.insert(0,"ios")
from build import check_translation,sha256
check_translation(Path(sys.argv[2]).parent)
if sha256(Path(sys.argv[1])) != json.loads(Path(sys.argv[2]).read_text())['sha256']:
    sys.exit("Use the original disc for this build.")
PY
    "${compile[@]}" ios/tests/check_effects.cpp "$work/mac-static/libps2game.a" "$work/mac-static/libps2effects.a" \
        "$work/tools/libps2runtime.a" -o "$tests/check-effects"
    "$tests/check-effects" "$1"
elif [[ $# != 0 ]]; then
    echo "Usage: ios/tests/check.sh [disc.iso]" >&2
    exit 2
fi
