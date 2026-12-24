# Safari links check

    THEOS=$HOME/theos ./build.sh

runs the Safari extension's `open.js` over the addresses in `cases.txt`, in macOS's own JavaScript shell, and gives each
answer to `Shared/Navigation/Links.x` as the tweak compiles it. A line fails when the two together open something else
than the case names: a language part kept, a page that is no song or list handed over, the `vitrine:` scheme not read.
It exits with 1 when a line fails. What it does not cover: Safari's own part (docs/safari-links.md says how to look at that).
