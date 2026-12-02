import Foundation
import IOBluetooth

struct BluetoothAudioDevice: Identifiable, Equatable {
    let id: String // Normalized MAC Address
    let name: String
    let device: IOBluetoothDevice
    let isConnected: Bool
    let multipointStatus: MultipointStatus
    var batteryLevel: String?
    
    static func == (lhs: BluetoothAudioDevice, rhs: BluetoothAudioDevice) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.isConnected == rhs.isConnected
            && lhs.multipointStatus == rhs.multipointStatus
            && lhs.batteryLevel == rhs.batteryLevel
    }
}

class BluetoothManager: ObservableObject {
    @Published var connectedAudioDevices: [BluetoothAudioDevice] = []
    @Published var pairedAudioDevices: [BluetoothAudioDevice] = []
    
    init() {
        refreshDevices()
    }
    
    func refreshDevices() {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return }
        
        var allAudio: [BluetoothAudioDevice] = []
        var connected: [BluetoothAudioDevice] = []
        
        for device in paired {
            guard isAudioDevice(device) else { continue }
            
            let name = device.nameOrAddress ?? "Unknown"
            let rawAddress = device.addressString ?? "Unknown"
            let address = BluetoothAddress.normalize(rawAddress)
            let isDeviceConnected = device.isConnected()
            let multipointStatus = MultipointDetector.detect(device: device)
            
            if isDeviceConnected {
                let majorClass = device.deviceClassMajor
                let serviceClass = device.serviceClassMajor
                print("[BluetoothManager] connected: \(name) [\(address)] majorClass=0x\(String(majorClass, radix: 16)) serviceClass=0x\(String(serviceClass, radix: 16)) multipoint=\(multipointStatus.rawValue)")
            }
            
            let audioDevice = BluetoothAudioDevice(
                id: address,
                name: name,
                device: device,
                isConnected: isDeviceConnected,
                multipointStatus: multipointStatus
            )
            allAudio.append(audioDevice)
            if isDeviceConnected {
                connected.append(audioDevice)
            }
        }
        
        allAudio.sort { lhs, rhs in
            if lhs.isConnected != rhs.isConnected {
                return lhs.isConnected && !rhs.isConnected
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        
        // Update device lists immediately so idle manager and Settings see current state
        pairedAudioDevices = allAudio
        connectedAudioDevices = connected

        // Fetch battery levels in background and update in-place when done
        var snapshot = connected
        DispatchQueue.global(qos: .userInitiated).async {
            self.fetchBatteryLevels(for: &snapshot)
            DispatchQueue.main.async {
                // Merge battery data into current lists (devices may have changed while fetching)
                for updated in snapshot {
                    if let idx = self.connectedAudioDevices.firstIndex(where: { $0.id == updated.id }) {
                        self.connectedAudioDevices[idx].batteryLevel = updated.batteryLevel
                    }
                    if let idx = self.pairedAudioDevices.firstIndex(where: { $0.id == updated.id }) {
                        self.pairedAudioDevices[idx].batteryLevel = updated.batteryLevel
                    }
                }
            }
        }
    }

    private func isAudioDevice(_ device: IOBluetoothDevice) -> Bool {
        // Major class 4 = Audio/Video.
        // Service class bit 0x100 = Audio (some headsets only set service class, not major class).
        device.deviceClassMajor == kBluetoothDeviceClassMajorAudio
            || (device.serviceClassMajor & 0x100) != 0
    }
    
    private func fetchBatteryLevels(for devices: inout [BluetoothAudioDevice]) {
        let task = Process()
        task.launchPath = "/usr/sbin/system_profiler"
        task.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        task.standardOutput = pipe
        
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            
            if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
               let btData = json["SPBluetoothDataType"] as? [[String: Any]],
               let firstBlock = btData.first,
               let connectedBlock = firstBlock["device_connected"] as? [[String: Any]] {
                
                var batteryMap: [String: String] = [:]
                
                for devDict in connectedBlock {
                    for (_, details) in devDict {
                        if let dict = details as? [String: Any],
                           let rawAddress = dict["device_address"] as? String {
                            let address = BluetoothAddress.normalize(rawAddress)
                            // Can be device_batteryLevelMain or just device_batteryLevel
                            if let level = dict["device_batteryLevelMain"] as? String {
                                batteryMap[address] = level
                            } else if let level = dict["device_batteryLevel"] as? String {
                                batteryMap[address] = level
                            } else if let level = dict["device_batteryLevelLeft"] as? String {
                                let right = dict["device_batteryLevelRight"] as? String ?? ""
                                batteryMap[address] = "L: \(level) R: \(right)"
                            }
                        }
                    }
                }
                
                for i in 0..<devices.count {
                    if let level = batteryMap[devices[i].id] {
                        devices[i].batteryLevel = level
                    }
                }
            }
        } catch {
            print("Failed to fetch Bluetooth battery levels: \(error)")
        }
    }
    
    func disconnect(device: IOBluetoothDevice) {
        device.closeConnection()
        refreshDevices()
    }
}
