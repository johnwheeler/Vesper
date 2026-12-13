#!/bin/zsh
# All checks are offline unless the optional --app suite is requested.
set -euo pipefail
cd "${0:A:h:h}"
export MACOSX_DEPLOYMENT_TARGET=26.0
config="${CONFIGURATION:-release}"
args=(-c "$config")
if [[ -n "${VESPER_SCRATCH:-}" ]]; then args+=(--scratch-path "$VESPER_SCRATCH"); fi
swift test "$args[@]"
swift build "$args[@]" --product Lab
bin="$(swift build "$args[@]" --show-bin-path)"
mkdir -p .build
run="$(mktemp -d "$PWD/.build/acceptance.XXXXXXXX")"
"$bin/Lab" midi-check "$run/MIDI"
for file in "$run"/MIDI/*.mid; do /usr/bin/python3 Scripts/check-midi.py "$file"; done
if [[ "${1:-}" == "--app" ]]; then
    "$bin/Lab" effects | tee "$run/Effects.txt"
    VESPER_DIST="$run" Scripts/build.sh debug
    app="$run/Vesper.app"
    open -n -g -W --stdout "$run/Integration.txt" --stderr "$run/Integration-errors.txt" "$app" --args --integration
    cat "$run/Integration.txt"
    grep -q "Integration passed" "$run/Integration.txt"
    open -n -g -W --stdout "$run/Open.txt" --stderr "$run/Open-errors.txt" -a "$app" "$run/MIDI/MIDI check.vesper" --args --document-check
    cat "$run/Open.txt"
    grep -q "Document open passed" "$run/Open.txt"
fi
echo "All requested checks passed. Outputs in $run"
