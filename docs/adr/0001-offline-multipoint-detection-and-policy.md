---
status: accepted
---

# Offline multipoint detection with separated idle-disconnect policy

Bluetooth Classic defines no standard protocol bit, SDP attribute, or macOS `IOBluetooth` API that reports whether an audio device supports Multipoint, and real-world headsets frequently expose generic chipset PnP IDs (e.g., `0x000A / 0xFFFF`) or allow Multipoint to be toggled off in companion apps. We therefore separate passive, offline **Multipoint Status** classification (`Supported` / `Unsupported` / `Unknown`) from a per-device **Idle-Disconnect Policy** (`Auto` / `Keep Connected` / `Auto-Disconnect`) keyed by normalized Bluetooth MAC address.

Automatic classification uses a bundled, offline layered matcher (non-generic PnP VID/PID, unambiguous vendor SDP UUIDs, and curated model-name patterns), defaulting `Unknown` and Apple Automatic Switching devices to auto-disconnect unless overridden.

## Considered Options

- **Protocol/SDP profile counting**: Rejected because multipoint audio devices expose a single A2DP Sink UUID (`0x110B`), making profile counts indistinguishable from single-host devices.
- **Active vendor RFCOMM/GATT probing**: Rejected because vendor protocols are proprietary, fragile across firmware versions, and opening control channels can wake or disrupt active audio links.
- **Remote device database**: Rejected to keep `audx` strictly offline with zero network dependencies or privacy overhead.
- **Purely manual configuration (no detection)**: Rejected because common multipoint headsets can be handled automatically out of the box while still allowing overrides for unknown or reconfigured devices.
