import KyoraCore
import Foundation
import os

/// How much memory the app may still use before iPadOS ends it, checked before any large model
/// is loaded (the voice model, the Deep-Think model): a model that does not fit is not loaded,
/// and Kyora carries on without it instead of being killed in the middle of loading.
enum ModelMemory {
    /// Megabytes this app may still allocate (nil where the system does not say).
    static var availableMB: Int? {
        let bytes: Int = os_proc_available_memory()
        return bytes > 0 ? bytes / 1_048_576 : nil
    }

    /// Why a model needing `neededMB` should not be loaded now, or nil when there is room.
    static func shortfall(neededMB: Int, korean: Bool) -> String? {
        guard let free = availableMB, free < neededMB else { return nil }
        return korean ? "메모리가 부족해 불러오지 않았습니다 (여유 \(free)MB, 필요 \(neededMB)MB)"
                      : "Not loaded: not enough memory (\(free) MB free, \(neededMB) MB needed)"
    }

    /// Total size of the files in a folder, in megabytes.
    static func folderMB(_ url: URL) -> Int {
        guard let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int = 0
        for case let file as URL in items {
            total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total / 1_048_576
    }
}
