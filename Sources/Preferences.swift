import Foundation

extension UserDefaults {
    // Import before registering defaults. The app saves an origin on first launch.
    func importPreviousSettings(from domains:[String] = ["local.deskmuse.DeskMuse", "local.deskmuse.MintPet"]) {
        guard object(forKey:"origin") == nil else { return }
        for domain in domains {
            guard let previous = persistentDomain(forName:domain), !previous.isEmpty else { continue }
            let keys = ["basePose","idlePoses","clickPoses","size","opacity","hideFullscreen",
                        "hooksEnabled","activeCharacter","top","pass","pause","idle","sleep",
                        "lines","reduce","blink","accent","typing","dream","gesture","wander","origin"]
            for key in keys where object(forKey:key) == nil {
                if let value = previous[key] { set(value,forKey:key) }
            }
            if object(forKey:"hooksEnabled") == nil, let legacyHooks = previous["codexEnabled"] {
                set(legacyHooks,forKey:"hooksEnabled")
            }
            for (key, value) in previous where key.hasPrefix("character.") && object(forKey:key) == nil {
                set(value,forKey:key)
            }
            return
        }
    }

    func importPreviousSettings(from domain:String) {
        importPreviousSettings(from:[domain])
    }
}
