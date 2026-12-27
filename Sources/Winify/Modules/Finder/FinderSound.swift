import AudioToolbox
import Foundation

// Shared by the app and its Finder extension. Finder handles feedback for
// native operations, so only play after Winify completes a change itself.
enum FinderSound: String, CaseIterable {
    // The Dock cue starts with a short hit. Finder's similarly named file is a longer sequence.
    case moveToTrash = "dock/drag to trash"
    case emptyTrash = "finder/empty trash"
    case paste = "system/Volume Mount"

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
