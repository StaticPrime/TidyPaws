import AppKit

// TidyPaws Helper: everything that goes on in the background. It scans, cleans, keeps the Activity record and serves
// TidyPaws' window and the tidypaws command. macOS opens it at login, from the launch agent TidyPaws registers, and
// whenever the window connects.

// TidyPaws is in the Trash: the Helper leaves at once. Quitting successfully keeps launchd from opening it again.
if AppRemovalWatch.isInTrash(Bundle.main.bundleURL) { exit(0) }

// Opening a file that is only in iCloud would download it: TidyPaws never does.
setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

#if DEBUG
// `TidyPaws Helper -TPImagingCheck <folder>`: Similar Images over one folder, only looking, then it quits.
if let folder = UserDefaults.standard.string(forKey: "TPImagingCheck") {
    Task {
        print(await ImagingClient.selfCheck(folder: folder, listing: true))
        exit(0)
    }
    dispatchMain()
}
#endif

let application = NSApplication.shared
let delegate = HelperDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
