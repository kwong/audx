import Foundation

enum IdleDisconnectPolicy: String, CaseIterable, Codable, Identifiable {
    case auto
    case keepConnected
    case autoDisconnect

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto:
            return "Auto"
        case .keepConnected:
            return "Keep Connected"
        case .autoDisconnect:
            return "Auto-Disconnect"
        }
    }
}

struct SavedDevicePolicy: Codable, Equatable, Identifiable {
    let address: String
    var lastKnownName: String
    var policy: IdleDisconnectPolicy

    var id: String { address }
}

class IdleDisconnectPolicyStore: ObservableObject {
    private static let policiesKey = "idleDisconnectPolicies"
    private static let keepMultipointKey = "keepMultipointConnected"

    @Published private(set) var savedPolicies: [String: SavedDevicePolicy] = [:]
    @Published var keepMultipointConnected: Bool {
        didSet {
            guard oldValue != keepMultipointConnected else { return }
            defaults.set(keepMultipointConnected, forKey: Self.keepMultipointKey)
            onPolicyChanged?()
        }
    }

    var onPolicyChanged: (() -> Void)?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.keepMultipointKey) == nil {
            self.keepMultipointConnected = true
        } else {
            self.keepMultipointConnected = defaults.bool(forKey: Self.keepMultipointKey)
        }
        self.savedPolicies = Self.loadPolicies(from: defaults)
    }

    func policy(for address: String) -> IdleDisconnectPolicy {
        let normalized = BluetoothAddress.normalize(address)
        return savedPolicies[normalized]?.policy ?? .auto
    }

    func setPolicy(_ policy: IdleDisconnectPolicy, for address: String, deviceName: String) {
        let normalized = BluetoothAddress.normalize(address)

        if policy == .auto {
            guard savedPolicies.removeValue(forKey: normalized) != nil else { return }
        } else {
            let entry = SavedDevicePolicy(address: normalized, lastKnownName: deviceName, policy: policy)
            guard savedPolicies[normalized] != entry else { return }
            savedPolicies[normalized] = entry
        }

        persistPolicies()
        onPolicyChanged?()
    }

    func updateLastKnownName(_ name: String, for address: String) {
        let normalized = BluetoothAddress.normalize(address)
        guard var existing = savedPolicies[normalized], existing.lastKnownName != name else { return }
        existing.lastKnownName = name
        savedPolicies[normalized] = existing
        persistPolicies()
    }

    func shouldAutoDisconnect(address: String, multipointStatus: MultipointStatus) -> Bool {
        switch policy(for: address) {
        case .keepConnected:
            return false
        case .autoDisconnect:
            return true
        case .auto:
            return !(keepMultipointConnected && multipointStatus == .supported)
        }
    }

    private func persistPolicies() {
        let values = Array(savedPolicies.values)
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: Self.policiesKey)
    }

    private static func loadPolicies(from defaults: UserDefaults) -> [String: SavedDevicePolicy] {
        guard let data = defaults.data(forKey: Self.policiesKey),
              let entries = try? JSONDecoder().decode([SavedDevicePolicy].self, from: data) else {
            return [:]
        }

        var map: [String: SavedDevicePolicy] = [:]
        for entry in entries where entry.policy != .auto {
            let normalized = BluetoothAddress.normalize(entry.address)
            map[normalized] = SavedDevicePolicy(
                address: normalized,
                lastKnownName: entry.lastKnownName,
                policy: entry.policy
            )
        }
        return map
    }
}
