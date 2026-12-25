# Cast scan harness

`Shared/Connect/CastScan.x` over mocks of the Cast SDK's scanner and context, in the simulator without an app: the scan
runs in front, is left out in the background, and runs there too while there is a Cast session. The SDK is asked for that
session only in the background. No device is asked.

    THEOS=$HOME/theos ./build.sh
    xcrun simctl spawn <udid> "$PWD/build/cast"

It ends with `cast scan checks: n of 7 right -- PASS` or `FAIL`.
