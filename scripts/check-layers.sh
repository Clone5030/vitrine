#!/bin/sh
# Fails when a source file imports across the layers docs/tweaks.md lays out, so the native look and the
# redesign stay apart: Core <- Settings <- Shared <- Native | Redesigned <- App. Native and Redesigned
# never import each other; only App imports every layer. It also fails when a %ctor in Native/ or Redesigned/
# does not open with its look's gate, so a hook never installs under the other look. Run from tweak/Makefile
# before every build.
#   scripts/check-layers.sh [path to tweak/Sources]
SOURCES=${1:-"$(dirname "$0")/../tweak/Sources"}
cd "$SOURCES" || exit 1
status=0

forbid() {
    layer=$1
    pattern=$2
    [ -d "$layer" ] || return
    hits=$(grep -rnE --include='*.x' --include='*.m' --include='*.h' "#import \"($pattern)/" "$layer")
    if [ -n "$hits" ]; then
        echo "layers: $layer must not import $pattern:" >&2
        echo "$hits" >&2
        status=1
    fi
}

forbid Core "Settings|Shared|Native|Redesigned|App"
forbid Headers "Core|Settings|Shared|Native|Redesigned|App"
forbid Diagnostics "Settings|Shared|Native|Redesigned|App"
forbid Settings "Shared|Native|Redesigned|App"
forbid Shared "Native|Redesigned|App"
forbid Native "Redesigned|App"
forbid Redesigned "Native|App"

# The first statement of every %ctor in a look's layer names that look's gate (AGENTS.md, "Where code goes").
# Redesigned/ also allows SGRLegacyTabBarOn(), which is SGRedesignedUI() below iOS 26. A %ctor that registers
# forced flags (SGRedesignForceFlags) runs under either look so the flag rows can lock to them, and checks
# the gate itself after the registration.
gate() {
    layer=$1
    allowed=$2
    [ -d "$layer" ] || return
    hits=$(find "$layer" -type f \( -name '*.x' -o -name '*.xm' -o -name '*.m' -o -name '*.mm' \) -exec awk -v allowed="$allowed" '
        function report() {
            if (first !~ allowed && !registers) printf "%s:%d: %s\n", file, start, first
            open = 0
        }
        FNR == 1 { if (open) report(); file = FILENAME }
        open && /^}/ { report(); next }
        open && /SGRedesignForceFlags\(/ { registers = 1 }
        open && first == "" && $0 !~ /^[ \t]*(\/\/.*)?$/ { first = $0 }
        /^[ \t]*%ctor[ \t]*\{[ \t]*$/ { open = 1; start = FNR; first = ""; registers = 0 }
        END { if (open) report() }
    ' {} +)
    if [ -n "$hits" ]; then
        echo "layers: a %ctor in $layer must open with its gate:" >&2
        echo "$hits" >&2
        status=1
    fi
}

gate Native 'SGNativeUI[(][)]'
gate Redesigned 'SGRedesignedUI[(][)]|SGRLegacyTabBarOn[(][)]'
exit $status
