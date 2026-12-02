# audx

A macOS menu bar utility for switching audio devices and managing idle Bluetooth audio connections.

## Language

**Multipoint**:
A Bluetooth audio device capability to maintain simultaneous active connections with two or more host devices, distinct from ecosystem handoff features like Apple Automatic Switching.
_Avoid_: Multi-device, dual-connect, multiple device connections

**Multipoint Status**:
`audx`'s classification of whether a Bluetooth audio device supports Multipoint: `Supported`, `Unsupported`, or `Unknown`.
_Avoid_: Multipoint flag, multipoint state

**Idle-Disconnect Policy**:
The per-device rule governing whether `audx` disconnects an idle Bluetooth audio device after the timeout: `Auto` (keep connected when Multipoint Status is `Supported`, otherwise auto-disconnect), `Keep Connected`, or `Auto-Disconnect`.
_Avoid_: Exclusion list, whitelist, multipoint override
