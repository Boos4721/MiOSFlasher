import Foundation

/// F7 导出请求：主题名 + 字节。
struct TourExportRequest: Identifiable, Equatable {
    let id = UUID()
    let themeName: String
    let data: Data
}
