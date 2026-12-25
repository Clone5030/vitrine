# Keep Jam auto-invite off checks

    ./build.sh

runs `Shared/Privacy/JamInvites.m` on the Mac over status updates built in the check: "on" becomes "off" without its
tokens for every device, the other fields stay in order, and an update with nothing on, an empty one and bytes that
are no message come back as they were. It prints ok or FAIL per line and exits with the number of failures.

It does not cover the hook in `JamInvites.x` or a real update from Spotify's server.
