import AudioToolbox
import Foundation

enum FinderSound: String, CaseIterable {
    // The Dock cue starts with a short hit. Finder's similarly named file is a longer sequence.
    case moveToTrash = "dock/drag to trash"
    case emptyTrash = "finder/empty trash"

    var url: URL {
        URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds")
            .appendingPathComponent(rawValue).appendingPathExtension("aif")
    }

    func play() {
        // The system controls UI sound preferences. A missing resource on
        // another macOS version must never fail a completed file operation.
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr else { return }
        AudioServicesPlaySystemSoundWithCompletion(id) { [id] in
            AudioServicesDisposeSystemSoundID(id)
        }
    }
}
