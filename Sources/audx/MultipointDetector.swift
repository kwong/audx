import Foundation
import IOBluetooth

enum BluetoothAddress {
    static func normalize(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: ":")
            .uppercased()
    }
}

enum MultipointStatus: String, Equatable, Codable {
    case supported
    case unsupported
    case unknown

    var displayName: String {
        switch self {
        case .supported:
            return "Multipoint"
        case .unsupported:
            return "Single-host"
        case .unknown:
            return "Unknown"
        }
    }
}

struct BluetoothDeviceMetadata: Equatable {
    let name: String
    let vendorID: UInt16?
    let productID: UInt16?
    let sdpServiceUUIDs: Set<String>
    let sdpServiceNames: Set<String>
}

enum MultipointDetector {
    private static let appleVendorID: UInt16 = 0x004C
    private static let genericChipsetVendorIDs: Set<UInt16> = [
        0x000A, // Qualcomm / CSR
        0x005D, // Realtek
        0x02B0  // Bestechnic (BES)
    ]
    private static let genericProductIDs: Set<UInt16> = [0x0000, 0xFFFF]

    private struct VendorProductKey: Hashable {
        let vendorID: UInt16
        let productID: UInt16
    }

    // Known non-generic PnP (Vendor ID, Product ID) pairs with confirmed Multipoint support.
    private static let knownMultipointVendorProducts: Set<VendorProductKey> = [
        // Sony (0x054C)
        VendorProductKey(vendorID: 0x054C, productID: 0x0D58), // WH-1000XM4
        VendorProductKey(vendorID: 0x054C, productID: 0x0DF0), // WH-1000XM5
        VendorProductKey(vendorID: 0x054C, productID: 0x0DE1), // WF-1000XM4
        VendorProductKey(vendorID: 0x054C, productID: 0x0E63), // WF-1000XM5
        VendorProductKey(vendorID: 0x054C, productID: 0x0DF4), // LinkBuds S
        // Bose (0x009E)
        VendorProductKey(vendorID: 0x009E, productID: 0x4020), // QC35 II
        VendorProductKey(vendorID: 0x009E, productID: 0x4024), // NC 700
        VendorProductKey(vendorID: 0x009E, productID: 0x4081), // QC45
        VendorProductKey(vendorID: 0x009E, productID: 0x408C), // QuietComfort Ultra
        // Sennheiser (0x0495)
        VendorProductKey(vendorID: 0x0495, productID: 0x00A1), // Momentum 4
    ]

    // Unambiguous vendor SDP service UUIDs associated with multipoint-capable product lines.
    private static let knownMultipointVendorServiceUUIDs: Set<String> = [
        "FC4A" // Shokz SPP companion protocol (OpenDots, OpenRun Pro 2, OpenFit 2, etc.)
    ]

    // Curated case-insensitive model-name substrings for major multipoint audio lines.
    private static let knownMultipointNamePatterns: [String] = [
        // Shokz
        "openmove",
        "opendots",
        "openrun",
        "opencomm",
        "openfit",
        "openswim pro",
        // Sony
        "wh-1000xm4",
        "wh-1000xm5",
        "wh-1000xm6",
        "wf-1000xm4",
        "wf-1000xm5",
        "wh-ch720n",
        "wh-ch520",
        "linkbuds s",
        "linkbuds fit",
        "linkbuds open",
        "ult wear",
        // Bose
        "bose qc35",
        "bose qc45",
        "bose nc 700",
        "bose quietcomfort",
        "quietcomfort ultra",
        "quietcomfort headphones",
        // Jabra
        "jabra evolve",
        "jabra elite",
        "jabra speak",
        // Sennheiser
        "momentum 4",
        "momentum tw 4",
        "accentum",
        // Anker Soundcore
        "soundcore space",
        "soundcore liberty 4",
        "soundcore q30",
        "soundcore q35",
        "soundcore q45",
        "soundcore aerofit",
        // Technics
        "eah-az60",
        "eah-az80",
        "eah-az100",
        "eah-a800",
        // Bowers & Wilkins
        "px7 s2",
        "px8",
        "pi8",
        // Marshall
        "major v",
        "monitor iii",
        "motif ii",
        // Nothing / CMF
        "nothing ear",
        "cmf buds",
        // Google
        "pixel buds pro",
        // Poly / Plantronics
        "poly voyager",
        "voyager focus",
        "voyager free"
    ]

    private static let nonMultipointAppleNamePatterns: [String] = [
        "airpods"
    ]

    static func detect(device: IOBluetoothDevice) -> MultipointStatus {
        let metadata = extractMetadata(from: device)
        return detect(metadata: metadata)
    }

    static func detect(metadata: BluetoothDeviceMetadata) -> MultipointStatus {
        // Apple devices use iCloud Automatic Switching rather than Bluetooth Multipoint.
        if metadata.vendorID == appleVendorID {
            return .unsupported
        }

        let lowerName = metadata.name.lowercased()
        if nonMultipointAppleNamePatterns.contains(where: { lowerName.contains($0) }) {
            return .unsupported
        }

        // Layer 1: Non-generic PnP Vendor ID + Product ID lookup.
        if let vid = metadata.vendorID,
           let pid = metadata.productID,
           !genericProductIDs.contains(pid),
           !genericChipsetVendorIDs.contains(vid),
           knownMultipointVendorProducts.contains(VendorProductKey(vendorID: vid, productID: pid)) {
            return .supported
        }

        // Layer 2: Unambiguous vendor SDP service UUIDs.
        if !metadata.sdpServiceUUIDs.isDisjoint(with: knownMultipointVendorServiceUUIDs) {
            return .supported
        }

        // Layer 3: Curated model-name patterns.
        if knownMultipointNamePatterns.contains(where: { lowerName.contains($0) }) {
            return .supported
        }

        return .unknown
    }

    static func extractMetadata(from device: IOBluetoothDevice) -> BluetoothDeviceMetadata {
        let name = device.nameOrAddress ?? "Unknown"
        var vendorID: UInt16?
        var productID: UInt16?
        var serviceUUIDs: Set<String> = []
        var serviceNames: Set<String> = []

        let records = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        for record in records {
            if let serviceName = record.getServiceName(), !serviceName.isEmpty {
                serviceNames.insert(serviceName.lowercased())
            }

            let attrs = (record.attributes as? [NSNumber: IOBluetoothSDPDataElement]) ?? [:]
            var recordUUIDs: Set<String> = []

            if let classListElement = attrs[NSNumber(value: 0x0001)] {
                collectUUIDs(from: classListElement, into: &recordUUIDs)
            }
            serviceUUIDs.formUnion(recordUUIDs)

            // PnP Information Service Record (UUID 0x1200) carries Vendor ID (0x0201) and Product ID (0x0202).
            if recordUUIDs.contains("1200") {
                if let vidNum = attrs[NSNumber(value: 0x0201)]?.getNumberValue() {
                    vendorID = UInt16(truncatingIfNeeded: vidNum.uint32Value)
                }
                if let pidNum = attrs[NSNumber(value: 0x0202)]?.getNumberValue() {
                    productID = UInt16(truncatingIfNeeded: pidNum.uint32Value)
                }
            }
        }

        return BluetoothDeviceMetadata(
            name: name,
            vendorID: vendorID,
            productID: productID,
            sdpServiceUUIDs: serviceUUIDs,
            sdpServiceNames: serviceNames
        )
    }

    private static func collectUUIDs(from element: IOBluetoothSDPDataElement, into result: inout Set<String>) {
        if let uuid = element.getUUIDValue() {
            if let normalized = normalizeUUID(uuid) {
                result.insert(normalized)
            }
            return
        }

        if let array = element.getArrayValue() as? [IOBluetoothSDPDataElement] {
            for child in array {
                collectUUIDs(from: child, into: &result)
            }
        }
    }

    private static func normalizeUUID(_ uuid: IOBluetoothSDPUUID) -> String? {
        let length = Int(uuid.length)
        guard length > 0 else { return nil }
        let bytesPtr = uuid.bytes

        let bytes = UnsafeBufferPointer(start: bytesPtr.assumingMemoryBound(to: UInt8.self), count: length)
        let hex = bytes.map { String(format: "%02X", $0) }.joined()

        // Normalize 32-bit Bluetooth SIG base UUIDs (e.g., 0000FC4A -> FC4A) for concise matching.
        if hex.count == 8 && hex.hasPrefix("0000") {
            return String(hex.dropFirst(4))
        }
        return hex
    }
}
