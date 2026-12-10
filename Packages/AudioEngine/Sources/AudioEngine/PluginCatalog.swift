import AVFoundation
import AudioToolbox

/// An installed Audio Unit effect (e.g. ToneX), identified by its component description.
public struct PluginInfo: Sendable, Hashable, Codable, Identifiable {
    public var name: String
    public var manufacturer: String
    public var type: UInt32
    public var subType: UInt32
    public var manufacturerCode: UInt32

    public init(name: String, manufacturer: String, type: UInt32, subType: UInt32, manufacturerCode: UInt32) {
        self.name = name
        self.manufacturer = manufacturer
        self.type = type
        self.subType = subType
        self.manufacturerCode = manufacturerCode
    }

    public var id: String { "\(type)-\(subType)-\(manufacturerCode)" }

    public var componentDescription: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subType, componentManufacturer: manufacturerCode,
                                  componentFlags: 0, componentFlagsMask: 0)
    }

    /// IK Multimedia ToneX (matched by name, as its codes are not documented).
    public var isToneX: Bool {
        name.lowercased().contains("tonex") || (manufacturer.lowercased().contains("ik multimedia") && name.lowercased().contains("tone"))
    }
}

/// Finds the effect plugins installed on the device.
public enum PluginCatalog {
    /// Installed effect and music-effect Audio Units, ToneX first.
    @MainActor
    public static func effects() -> [PluginInfo] {
        let manager = AVAudioUnitComponentManager.shared()
        let types: [OSType] = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        let found = types.flatMap { type in
            manager.components(matching: AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0,
                                                                   componentFlags: 0, componentFlagsMask: 0))
        }
        let infos = found.map { c -> PluginInfo in
            let d = c.audioComponentDescription
            return PluginInfo(name: c.name, manufacturer: c.manufacturerName, type: d.componentType,
                              subType: d.componentSubType, manufacturerCode: d.componentManufacturer)
        }
        var seen = Set<String>()
        return infos.filter { seen.insert($0.id).inserted }
            .sorted { ($0.isToneX ? 0 : 1, $0.name) < ($1.isToneX ? 0 : 1, $1.name) }
    }

    /// Posted when plugins are installed or removed.
    public static let changedNotification = AVAudioUnitComponentManager.registrationsChangedNotification
}
