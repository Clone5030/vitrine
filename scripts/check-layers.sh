#!/bin/sh
# Fails when a source file imports across the layers docs/tweaks.md lays out, so the native look and the
# redesign stay apart: Core <- Settings <- Shared <- Native | Redesigned <- App. Native and Redesigned
# never import each other; only App imports every layer. It also fails when a %ctor in Native/ or Redesigned/
# does not open with its look's gate, so a hook never installs under the other look, and when a settings key
# is named outside the mod's prefixes. Run from tweak/Makefile before every build.
#   scripts/check-layers.sh [path to tweak/Sources]
SOURCES=${1:-"$(dirname "$0")/../tweak/Sources"}
cd "$SOURCES" || exit 1
status=0

# Every kind of file a source can be written in or textually include, so a .inc pulled into an .x file is
# held to its layer's rules too.
#   sources <dir> [more find primaries, such as -exec]
sources() {
    dir=$1
    shift
    find "$dir" -type f \( -name '*.x' -o -name '*.xm' -o -name '*.m' -o -name '*.mm' -o -name '*.h' \
        -o -name '*.inc' \) "$@"
}

# An import of a layer by its path from Sources/ (the build's -ISources), in quotes or angle brackets, or by a
# path that climbs out of the file's own layer first.
forbid() {
    layer=$1
    pattern=$2
    [ -d "$layer" ] || return
    hits=$(sources "$layer" -exec grep -nE \
        "^[[:space:]]*#[[:space:]]*(import|include)[[:space:]]*[<\"](\.\./)*($pattern)/" /dev/null {} +)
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

# The first statement of every %ctor in a look's layer is that look's gate (AGENTS.md, "Where code goes"): an
# if that returns unless the look is on, or, in Native/, one whose block holds the whole body. Redesigned/
# also allows SGRLegacyTabBarOn(), which is SGRedesignedUI() below iOS 26. A %ctor that registers forced
# flags (SGRedesignForceFlags) runs under either look so the flag rows can lock to them, and passes only when
# a later statement of it is the gate. Comments are read as nothing, so a gate's name in one does not count.
# The opening may carry a line comment or put its brace on the next line; any other shape is reported rather
# than skipped, since a %ctor the check cannot read goes unchecked.
gate() {
    layer=$1
    allowed=$2
    [ -d "$layer" ] || return
    hits=$(sources "$layer" ! -name '*.h' -exec awk -v allowed="$allowed" '
        # The line with its comments taken out; a block comment left open runs on into the next lines.
        function strip(line,    at, kept) {
            kept = ""
            while (line != "") {
                if (incomment) {
                    at = index(line, "*/")
                    if (!at) return kept
                    line = substr(line, at + 2)
                    incomment = 0
                }
                at = index(line, "/*")
                if (!at) break
                kept = kept substr(line, 1, at - 1) " "
                line = substr(line, at + 2)
                incomment = 1
            }
            line = kept line
            sub(/\/\/.*/, "", line)
            return line
        }
        function report() {
            if (firstCode !~ allowed && !(registers && gatedLater)) printf "%s:%d: %s\n", file, start, first
            open = 0
        }
        function begin() { open = 1; pending = 0; first = ""; firstCode = ""; registers = 0; gatedLater = 0 }
        FNR == 1 {
            if (open) report()
            if (pending) printf "%s:%d: a %%ctor with no opening brace\n", file, start
            open = 0; pending = 0; incomment = 0; file = FILENAME
        }
        { code = strip($0) }
        pending {
            if (code ~ /^[ \t]*$/) next
            if (code ~ /^[ \t]*\{[ \t]*$/) { begin(); next }
            printf "%s:%d: a %%ctor this check cannot read; open it with `%%ctor {`\n", file, start
            pending = 0
        }
        code ~ /^[ \t]*%ctor([^A-Za-z0-9_]|$)/ {
            if (open) report()
            start = FNR
            rest = code
            sub(/^[ \t]*%ctor[ \t]*/, "", rest)
            if (rest ~ /^\{[ \t]*$/) begin()
            else if (rest ~ /^[ \t]*$/) pending = 1
            else printf "%s:%d: a %%ctor this check cannot read; open it with `%%ctor {`\n", file, start
            next
        }
        open && /^}/ { report(); next }
        open && code ~ /SGRedesignForceFlags[ \t]*\(/ { registers = 1 }
        open && registers && code ~ allowed { gatedLater = 1 }
        open && first == "" && code !~ /^[ \t]*$/ { first = $0; firstCode = code }
        END {
            if (open) report()
            if (pending) printf "%s:%d: a %%ctor with no opening brace\n", file, start
        }
    ' {} +)
    if [ -n "$hits" ]; then
        echo "layers: a %ctor in $layer must open with its gate:" >&2
        echo "$hits" >&2
        status=1
    fi
}

gate Native '^[ \t]*if[ \t]*[(][ \t]*([!][ \t]*SGNativeUI[(][)][ \t]*([)][ \t]*return[ \t]*;|[|][|].*[)][ \t]*return[ \t]*;)|SGNativeUI[(][)][ \t]*&&.*[{][ \t]*$)'
gate Redesigned '^[ \t]*if[ \t]*[(][ \t]*[!][ \t]*(SGRedesignedUI|SGRLegacyTabBarOn)[(][)][ \t]*([)][ \t]*return[ \t]*;|[|][|].*[)][ \t]*return[ \t]*;)'

# A C constructor or a +load method runs at load time like a %ctor but outside Logos, so it would bypass
# the gate above and run under both looks. A look's layer does its load-time work in a gated %ctor.
ungated() {
    layer=$1
    [ -d "$layer" ] || return
    hits=$(sources "$layer" -exec awk '
        {
            code = $0
            sub(/\/\/.*/, "", code)
            if (code ~ /__attribute__[ \t]*\(\([^)]*constructor/ ||
                code ~ /^[ \t]*\+[ \t]*\([ \t]*void[ \t]*\)[ \t]*load([^A-Za-z0-9_]|$)/)
                printf "%s:%d: %s\n", FILENAME, FNR, $0
        }
    ' {} +)
    if [ -n "$hits" ]; then
        echo "layers: $layer runs load-time code outside a gated %ctor:" >&2
        echo "$hits" >&2
        status=1
    fi
}

ungated Native
ungated Redesigned

# Settings keys (AGENTS.md, "Where code goes"): every key macro names a key under spotifyglass., a
# redesign-only key macro (SGRKey...) one under spotifyglass.redesign., and Native/ and Shared/ never name a
# redesign key, so neither reads a setting that belongs to the redesign alone. The exception is the
# ...Was macros that hold a key's old name for SGMigrateKey to carry over at launch.
hits=$(sources . -exec awk '
    /^[ \t]*#[ \t]*define[ \t]+SGR?[A-Za-z0-9_]*Key[A-Za-z0-9_]*[ \t]+@"/ {
        name = $0
        sub(/^[ \t]*#[ \t]*define[ \t]+/, "", name)
        sub(/[ \t].*/, "", name)
        value = $0
        sub(/^[^@]*@"/, "", value)
        file = FILENAME
        sub(/^\.\//, "", file)
        if (value !~ /^spotifyglass\./)
            printf "%s:%d: %s does not name a spotifyglass. key\n", file, FNR, name
        else if (name ~ /^SGRKey/ && value !~ /^spotifyglass\.redesign\./)
            printf "%s:%d: %s is a redesign key outside spotifyglass.redesign.\n", file, FNR, name
    }
' {} +)
for layer in Native Shared; do
    [ -d "$layer" ] || continue
    hits="$hits$(sources "$layer" -exec awk '
        /@"spotifyglass\.redesign\./ && $0 !~ /^[ \t]*#[ \t]*define[ \t]+SGR?[A-Za-z0-9_]*Was[ \t]/ {
            printf "\n%s:%d: a redesign key outside Redesigned/: %s", FILENAME, FNR, $0
        }
    ' {} +)"
done
hits=$(printf '%s\n' "$hits" | sed '/^$/d')
if [ -n "$hits" ]; then
    echo "layers: settings keys must use the mod's prefixes:" >&2
    echo "$hits" >&2
    status=1
fi

exit $status
