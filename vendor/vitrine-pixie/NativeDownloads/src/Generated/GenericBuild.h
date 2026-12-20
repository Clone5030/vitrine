#pragma once
// Host fixtures and profiled builds: tools/build_vitrine_9190.py --generic writes this file for a Spotify build with
// no target profile. It names the executable the build patched and where it wrote the key request argument, so the
// launch check can admit that executable without any of the profile's addresses.
#include <stdint.h>
#define SAP_GENERIC_BUILD 0
#define SAP_GENERIC_SPOTIFY_VERSION ""
#define SAP_GENERIC_SPOTIFY_BUILD ""
#define SAP_GENERIC_UUID_BYTES {0}
#define SAP_GENERIC_KEY_REQUEST_OFFSET UINT64_C(0)
