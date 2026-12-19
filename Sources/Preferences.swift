import Foundation

extension UserDefaults {
    // Import before registering defaults. The app saves an origin on first launch.
    func importPreviousSettings(from domain:String = "local.deskmuse.MintPet") {
        guard object(forKey:"origin") == nil,
              let previous = persistentDomain(forName:domain) else { return }
        let keys = ["basePose","idlePoses","clickPoses","size","top","pass","pause",
                    "idle","sleep","lines","reduce","blink","accent","typing","dream",
                    "gesture","wander","origin"]
        for key in keys where object(forKey:key) == nil {
            if let value = previous[key] { set(value,forKey:key) }
        }
    }
}
