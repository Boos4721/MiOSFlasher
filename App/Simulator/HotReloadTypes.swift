import Foundation

/// 热重载载荷：主题文件变化后，把新字节推给正在打开的模拟器。
struct SimulatorHotReload: Equatable {
    let id = UUID()
    let title: String
    let data: Data
    let at: Date
}
