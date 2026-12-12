import Foundation

// TidyPaws' Imaging service: see Imaging.swift.

// Reading a file that is only in iCloud would download it: never here, whatever file the Helper hands over.
setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

let delegate = ImagingListener()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
