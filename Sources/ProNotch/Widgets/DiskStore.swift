import AppKit
import Foundation

/// 一个宗卷的容量快照（访达「显示简介」同口径）
struct VolumeUsage: Identifiable, Sendable, Equatable {
    let id: String           // 挂载路径
    let name: String
    let total: Int64
    /// 可用（含可清除空间）：访达与「关于本机 → 储存空间」显示的那个数
    let available: Int64
    /// 其中马上能腾出来的部分：iCloud 可移除副本、系统缓存、本地快照等
    let purgeable: Int64
    let isRoot: Bool

    var used: Int64 { max(0, total - available) }
    /// 真正没人占的空间（可用里扣掉可清除）
    var free: Int64 { max(0, available - purgeable) }
    var usedPercent: Double { total > 0 ? Double(used) / Double(total) * 100 : 0 }
    var purgeablePercent: Double { total > 0 ? Double(purgeable) / Double(total) * 100 : 0 }

    /// 字节 → 「994.7 GB」，满 1000 GB 进位 TB（磁盘厂商与访达都按 1000 进制）
    static func size(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        return gb >= 1000 ? String(format: "%.2f TB", gb / 1000) : String(format: "%.1f GB", gb)
    }
}

/// 磁盘占用：启动盘 + 其余本地可写宗卷（外接硬盘、U 盘）。
///
/// 读 `volumeAvailableCapacityForImportantUsage` 要让系统现算可清除空间，
/// 实测单次约 7 ms、枚举一趟约 30 ms——放主线程跟着 3 秒心跳跑会顿，所以整趟丢后台
@MainActor
final class DiskStore: ObservableObject {
    @Published private(set) var volumes: [VolumeUsage] = []

    var root: VolumeUsage? { volumes.first(where: \.isRoot) }
    var others: [VolumeUsage] { volumes.filter { !$0.isRoot } }

    private var task: Task<Void, Never>?

    func refresh() {
        guard task == nil else { return }   // 上一趟没回来就不叠
        task = Task {
            let result = await Task.detached(priority: .utility) { Self.scan() }.value
            if result != volumes { volumes = result }
            task = nil
        }
    }

    nonisolated private static func scan() -> [VolumeUsage] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeLocalizedNameKey,
                                      .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeIsLocalKey, .volumeIsReadOnlyKey,
                                      .volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let list: [VolumeUsage] = urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            let isRoot = v.volumeIsRootFileSystem ?? false
            // 只要本地、可写、访达里看得见的：网络盘读一次可能卡几秒，
            // 只读的多半是装软件的 DMG，列进来只是噪音
            if !isRoot {
                guard v.volumeIsLocal == true, v.volumeIsReadOnly != true,
                      v.volumeIsBrowsable != false else { return nil }
            }
            let raw = Int64(v.volumeAvailableCapacity ?? 0)
            let important = v.volumeAvailableCapacityForImportantUsage ?? raw
            return VolumeUsage(id: url.path,
                               name: v.volumeLocalizedName ?? v.volumeName ?? url.lastPathComponent,
                               total: Int64(total),
                               available: important,
                               purgeable: max(0, important - raw),
                               isRoot: isRoot)
        }
        // 启动盘打头，其余按名字
        return list.sorted { a, b in
            a.isRoot != b.isRoot ? a.isRoot : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

extension VolumeUsage {
    /// 宗卷图标（访达同款），主线程取
    @MainActor
    var icon: NSImage { NSWorkspace.shared.icon(forFile: id) }
}
