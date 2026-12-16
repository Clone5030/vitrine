#!/bin/sh
# Fails on the AGENTS.md traps a script can see in the source, so they are caught before a build rather
# than on a phone: an observer that waits for the main queue on a notification other threads post (Spotify
# hangs at launch), a repeating timer with no tolerance, alloc/init through objc_msgSend left to ARC
# (over-release), and a display link capped at 60 Hz (it drags the player's 120 Hz transitions down with it).
# A legitimate exception carries a comment on the line before the statement, in the form each message gives,
# saying why. Diagnostics/ is left out: its code runs only in builds made for debugging. Run from
# tweak/Makefile before every build.
#   scripts/check-traps.sh [path to tweak/Sources]
SOURCES=${1:-"$(dirname "$0")/../tweak/Sources"}
cd "$SOURCES" || exit 1

files() {
    find . -path ./Diagnostics -prune -o -type f \( -name '*.x' -o -name '*.xm' -o -name '*.m' -o -name '*.mm' \
        -o -name '*.h' -o -name '*.inc' \) "$@"
}

hits=$(files -exec awk '
    function out(line, message) { printf "%s:%d: %s\n", file, line, message }
    function allowed(before, form) { return before ~ ("^[ \t]*//[ \t]*" form) }
    # The arguments of the call that starts at the first "(" after "at" in text, split at its top-level commas.
    function args(text, at, list,    i, c, depth, n, part) {
        depth = 0; n = 0; part = ""
        for (i = index(substr(text, at), "(") + at - 1; i <= length(text); i++) {
            c = substr(text, i, 1)
            if (c == "(") { if (depth++ == 0) continue }
            else if (c == ")") { if (--depth == 0) { list[++n] = part; return n } }
            else if (c == "," && depth == 1) { list[++n] = part; part = ""; continue }
            part = part c
        }
        return -1
    }
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    # The last name before the "=" ahead of position at: the variable a call there is stored in.
    function target(text, at,    left) {
        left = substr(text, 1, at - 1)
        if (left !~ /[^=!<>]=[ \t]*\[/) return ""
        sub(/[ \t]*=[ \t]*\[[^=]*$/, "", left)
        return match(left, /[A-Za-z_][A-Za-z0-9_.>-]*$/) ? substr(left, RSTART) : ""
    }
    function flushTimers(upto,    i) {
        for (i in tline) if (upto == 0 || FNR > tline[i] + 15) {
            out(tline[i], "a repeating NSTimer needs a tolerance of 10% of its interval within 15 lines (" tvar[i] \
                ".tolerance = ...), or `// timer: exact (<why>)` on the line before")
            delete tline[i]; delete tvar[i]
        }
    }
    function flushAllocs(upto,    i) {
        for (i in aline) if (upto == 0 || FNR > aline[i] + 5) {
            out(aline[i], "alloc/init through objc_msgSend hands the result to ARC with CFBridgingRelease within 5 lines")
            delete aline[i]
        }
    }
    function sendsInit(text,    name) {
        if (text ~ /@selector\((alloc|init[A-Z:)])|NSSelectorFromString\(@"(alloc|init[A-Z:"])/) return 1
        if (text ~ /\[[^]]*[ \t]alloc[ \t]*\]/) return 1
        for (name in initsel) if (text ~ ("[(,][ \t]*" name "[ \t]*[,)]")) return 1
        return 0
    }
    FNR == 1 {
        if (file != "") { flushTimers(0); flushAllocs(0) }
        for (i in initsel) delete initsel[i]
        file = FILENAME; sub(/^\.\//, "", file)
        prev = ""; observing = 0; timing = 0; leeway = 0
    }
    {
        code = $0
        sub(/[ \t]*\/\/.*/, "", code)
    }

    # 1. An observer block on the main queue makes the posting thread wait for main; at launch main waits on
    # Spotify, so a notification posted off main hangs the app. UIKit posts UIApplication...Notification on
    # main, so those are fine; any other needs a comment naming its poster.
    !observing && code ~ /addObserverForName/ { observing = 1; ostart = FNR; obefore = prev; ojoined = "" }
    observing {
        ojoined = ojoined " " code
        if (code ~ /usingBlock/ || FNR - ostart > 8) {
            observing = 0
            if (ojoined ~ /queue:[ \t]*(NSOperationQueue[ \t]*\.[ \t]*mainQueue|\[[ \t]*NSOperationQueue[ \t]+mainQueue[ \t]*\])/) {
                name = ojoined
                sub(/.*addObserverForName:[ \t]*/, "", name)
                sub(/[ \t].*/, "", name)
                if (name !~ /^UIApplication[A-Za-z]+Notification$/ && !allowed(obefore, "posted on main:[ \t]*[^ \t]"))
                    out(ostart, "an observer on the main queue for " name " hangs Spotify when it is posted off main: " \
                        "use queue:nil and dispatch to main, or put `// posted on main: <who posts it>` on the line before")
            }
        }
    }

    # 2. A repeating NSTimer gets a tolerance so the system can fire it with other timers; a short poll that ends
    # on its own and whose delay the user sees keeps exact timing and says so.
    !timing && code ~ /imerWithTimeInterval/ {
        timing = 1; tstart = FNR; tbefore = prev; tjoined = ""
        tname = target(code, index(code, "imerWithTimeInterval"))
    }
    timing {
        tjoined = tjoined " " code
        if (tjoined ~ /repeats:/ || code ~ /;/ || FNR - tstart > 6) {
            timing = 0
            if (tjoined ~ /repeats:[ \t]*YES/ && !allowed(tbefore, "timer: exact \\(..*\\)")) {
                if (tname == "")
                    out(tstart, "a repeating NSTimer kept in no variable cannot be given a tolerance; keep it, " \
                        "or put `// timer: exact (<why>)` on the line before")
                else { tline[tstart] = tstart; tvar[tstart] = tname }
            }
        }
    }
    {
        for (i in tline)
            if (FNR > tline[i] && (index(code, tvar[i] ".tolerance") || index(code, "[" tvar[i] " setTolerance:"))) {
                delete tline[i]; delete tvar[i]
            }
        flushTimers(1)
    }

    # 2b. A repeating GCD timer gets a leeway too; only DISPATCH_TIME_FOREVER as the interval makes it one-shot.
    !leeway && code ~ /dispatch_source_set_timer[ \t]*\(/ { leeway = 1; lstart = FNR; lbefore = prev; ljoined = "" }
    leeway {
        ljoined = ljoined " " code
        if (code ~ /;/ || FNR - lstart > 6) {
            leeway = 0
            if (args(ljoined, index(ljoined, "dispatch_source_set_timer"), part) == 4 &&
                trim(part[3]) != "DISPATCH_TIME_FOREVER" && trim(part[4]) ~ /^\(?0+[uUlL]*\)?$/ &&
                !allowed(lbefore, "timer: exact \\(..*\\)"))
                out(lstart, "a repeating dispatch timer needs a leeway of at least 10% of its interval, " \
                    "or `// timer: exact (<why>)` on the line before")
        }
    }

    # 3. init consumes its receiver, which ARC does not know through a cast objc_msgSend: alloc and init both
    # go through void * and the result is handed to ARC once. An alloc or init is seen by its selector, written
    # in the call or held in a SEL variable of the same function, or by a [... alloc] receiver; initialize,
    # which consumes nothing, is not one.
    code ~ /SEL[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]*(@selector\((alloc|init[A-Z:)])|NSSelectorFromString\(@"(alloc|init[A-Z:"]))/ {
        name = code
        sub(/^.*SEL[ \t]+/, "", name)
        sub(/[ \t=].*/, "", name)
        initsel[name] = 1
    }
    code ~ /objc_msgSend/ && sendsInit(code) && !allowed(prev, "alloc:[ \t]*[^ \t]") {
        if (code !~ /void[ \t]*\*[ \t]*\([ \t]*\*[ \t]*\)/)
            out(FNR, "alloc/init through objc_msgSend goes through a void *(*) cast, so ARC does not release " \
                "what init consumed, or `// alloc: <why>` on the line before")
        else if (!index(code, "CFBridgingRelease")) aline[FNR] = FNR
    }
    {
        if (index(code, "CFBridgingRelease")) for (i in aline) delete aline[i]
        flushAllocs(/^}/ ? 0 : 1)
        if (/^}/) for (i in initsel) delete initsel[i]
        prev = $0
    }
    END { flushTimers(0); flushAllocs(0) }
' {} +)

# 4. A display link capped at 60 Hz holds the 120 Hz transitions on screen with it to 60. The links are
# found by what displayLinkWithTarget: is assigned to, so each file is read twice: once for them, then for
# a cap on them.
links=$(files -exec grep -l 'displayLinkWithTarget' {} + | while IFS= read -r path; do
    awk '
        function refers(line, name, property,    at, before) {
            at = index(line, name property)
            if (!at) return 0
            before = at > 1 ? substr(line, at - 1, 1) : ""
            return before !~ /[A-Za-z0-9_.>]/
        }
        FNR == NR {
            at = index($0, "displayLinkWithTarget")
            if (at) {
                left = substr($0, 1, at - 1)
                # Whatever it is sent to: CADisplayLink, or a UIScreen.
                if (sub(/[ \t]*=[ \t]*\[[^=]*$/, "", left) && match(left, /[A-Za-z_][A-Za-z0-9_.>-]*$/))
                    link[substr(left, RSTART)] = 1
            }
            next
        }
        {
            code = $0
            sub(/[ \t]*\/\/.*/, "", code)
            for (name in link) {
                capped = 0
                if (refers(code, name, ".preferredFramesPerSecond") && code ~ /preferredFramesPerSecond[ \t]*=[ \t]*60(\.0*)?[ \t;]*$/) capped = 1
                if (refers(code, "[" name, " setPreferredFramesPerSecond:") && code ~ /setPreferredFramesPerSecond:[ \t]*60(\.0*)?[ \t]*\]/) capped = 1
                if (refers(code, name, ".preferredFrameRateRange") &&
                    code ~ /CAFrameRateRangeMake[ \t]*\([^,]*,[ \t]*60(\.0*)?[ \t]*,/) capped = 1
                if (capped && prev !~ /^[ \t]*\/\/[ \t]*display link: 60 Hz \(..*\)/) {
                    file = FILENAME; sub(/^\.\//, "", file)
                    printf "%s:%d: a display link capped at 60 Hz drags the 120 Hz transitions down with it; " \
                        "let it reach 120, or `// display link: 60 Hz (<why>)` on the line before\n", file, FNR
                }
            }
            prev = $0
        }
    ' "$path" "$path"
done)

hits=$(printf '%s\n%s\n' "$hits" "$links" | sed '/^$/d' | sort -t: -k1,1 -k2,2n)
if [ -n "$hits" ]; then
    echo "traps: AGENTS.md's known traps:" >&2
    echo "$hits" >&2
    exit 1
fi
echo "traps: no main-queue observer of another thread's notification, untolerated repeating timer, alloc/init left to ARC or 60 Hz display link"
