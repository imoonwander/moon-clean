import CleanCore
import SwiftUI

extension Page {
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .clean: "sparkles"
        case .applications: "app.badge"
        case .large: "doc.text.magnifyingglass"
        case .ai: "cpu"
        case .reports: "chart.bar.doc.horizontal"
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var monitor: StatusMonitor
    @EnvironmentObject private var reports: ReportLibrary
    let compact: Bool
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                AppIconView(size: 30)
                if !compact { Text("Moon Clean").font(.system(size: 16, weight: .semibold, design: .rounded)) }
            }.frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
                .padding(.leading, compact ? 0 : 8).padding(.bottom, 22)
            group("空间检查", [.overview, .reports])
            group("管理", [.clean, .applications, .large, .ai])
            Spacer()
            if !compact, let disk = monitor.snapshot.disk, disk.total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    Label(tr("启动磁盘"), systemImage: "internaldrive").font(.callout.weight(.medium))
                    GeometryReader { proxy in
                        Capsule().fill(.white.opacity(0.18)).overlay(alignment: .leading) {
                            Capsule().fill(Theme.mint).frame(width: proxy.size.width * max(0, min(1, 1 - Double(disk.available) / Double(disk.total))))
                        }
                    }.frame(height: 5)
                    Text(tr("可用 ") + formatBytes(disk.available)).monospacedDigit().font(.caption)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 10)
            }
            Divider().overlay(.white.opacity(0.14)).padding(.bottom, 5)
            row(tr("清理记录"), "clock.arrow.circlepath") { model.reloadHistory(); model.showHistory = true }
            row(tr("设置"), "gearshape") { model.showSettings = true }
        }.padding(.horizontal, compact ? 9 : 14).padding(.top, 18).padding(.bottom, 16)
            .frame(width: compact ? 64 : 188).foregroundStyle(.white)
            .background(LinearGradient(colors: [Theme.forest, Color(red: 0.07, green: 0.19, blue: 0.18)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    @ViewBuilder private func group(_ name: String, _ pages: [Page]) -> some View {
        if compact { Divider().overlay(.white.opacity(0.15)).padding(.vertical, 6) }
        else {
            Text(tr(name)).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                .padding(.leading, 12).padding(.top, 10).padding(.bottom, 4)
        }
        ForEach(pages.filter { model.pages.contains($0) }) { page in
            row(tr(page.rawValue), page.symbol, model.page == page, page == .reports && reports.process != nil) {
                model.page = page
            }.disabled(model.busy || model.executing)
        }
    }

    private func row(_ title: String, _ icon: String, _ active: Bool = false, _ busy: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 15)).frame(width: 20)
                if !compact {
                    Text(title).font(.system(size: 13, weight: active ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if busy { ProgressView().controlSize(.mini) }
                }
            }.padding(.horizontal, 11).frame(maxWidth: .infinity).frame(height: 38)
                .foregroundStyle(active ? Theme.forest : .white.opacity(0.94))
                .background(active ? Theme.mint : .white.opacity(hovered == title ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 ? title : nil }.help(title)
            .accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension View {
    func panelSurface(_ radius: CGFloat = 14) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line).allowsHitTesting(false) }
    }
}

struct SheetHeading: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Theme.green)
                .frame(width: 36, height: 36).background(Theme.mint, in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.system(size: 20, weight: .semibold))
        }
    }
}
