import SwiftUI

/// Describes the active display arrangement for iPhone Duo, iPad, and standard iPhone windows.
/// Decisions are driven strictly by window size, safe/reserved hinge regions, and hinge posture—never device model names.
public enum DuoLayoutMode: Equatable, Sendable {
    case compactSingle
    case expandedPortrait
    case expandedLandscape
    case tabletop(hingeRect: CGRect)
    case book(hingeRect: CGRect)

    public var isHalfFolded: Bool {
        switch self {
        case .tabletop, .book: return true
        default: return false
        }
    }

    public var isTabletop: Bool {
        if case .tabletop = self { return true }
        return false
    }

    public var isBook: Bool {
        if case .book = self { return true }
        return false
    }

    public var isWide: Bool {
        switch self {
        case .expandedLandscape, .book: return true
        default: return false
        }
    }

    public var hingeRect: CGRect? {
        switch self {
        case .tabletop(let r), .book(let r): return r
        default: return nil
        }
    }

    public var displayBadgeKey: String {
        switch self {
        case .compactSingle: return "duo.mode.compact"
        case .expandedPortrait: return "duo.mode.portrait_wide"
        case .expandedLandscape: return "duo.mode.landscape_wide"
        case .tabletop: return "duo.mode.tabletop"
        case .book: return "duo.mode.book"
        }
    }
}

/// Optional manual preview override so users on propped stands or reviewers can inspect/use Tabletop or Book layout anytime.
public enum DuoPreviewOverride: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case tabletop
    case book

    public var id: String { rawValue }
}

public enum DuoGeometry {
    public static let minimumHingeClearance: CGFloat = 40

    public static func classify(
        windowSize: CGSize,
        divisionRect: CGRect?,
        isPartiallyOpen: Bool,
        previewOverride: DuoPreviewOverride = .automatic
    ) -> DuoLayoutMode {
        let w = windowSize.width.rounded()
        let h = windowSize.height.rounded()

        switch previewOverride {
        case .tabletop:
            let hingeH = max(minimumHingeClearance, 40)
            let rect = CGRect(x: 0, y: ((h - hingeH) / 2).rounded(), width: w, height: hingeH)
            return .tabletop(hingeRect: rect)
        case .book:
            if w >= 580 {
                let hingeW = max(minimumHingeClearance, 40)
                let rect = CGRect(x: ((w - hingeW) / 2).rounded(), y: 0, width: hingeW, height: h)
                return .book(hingeRect: rect)
            }
            return .compactSingle
        case .automatic:
            break
        }

        if let raw = divisionRect, raw.width > 0, raw.height > 0 {
            let expanded = normalizedHingeRect(raw, in: CGSize(width: w, height: h))
            if isPartiallyOpen || expanded.width >= 20 || expanded.height >= 20 {
                if expanded.width > expanded.height {
                    return .tabletop(hingeRect: expanded)
                } else {
                    return .book(hingeRect: expanded)
                }
            }
        }

        if h < 480 {
            return .compactSingle
        }
        if w >= 840 {
            return .expandedLandscape
        }
        if w >= 600 {
            return .expandedPortrait
        }
        return .compactSingle
    }

    public static func normalizedHingeRect(_ rect: CGRect, in windowSize: CGSize) -> CGRect {
        let isHorizontal = rect.width > rect.height
        if isHorizontal {
            let h = max(minimumHingeClearance, rect.height).rounded()
            let y = max(0, min(windowSize.height - h, rect.midY - h / 2)).rounded()
            return CGRect(x: 0, y: y, width: windowSize.width.rounded(), height: h)
        } else {
            let w = max(minimumHingeClearance, rect.width).rounded()
            let x = max(0, min(windowSize.width - w, rect.midX - w / 2)).rounded()
            return CGRect(x: x, y: 0, width: w, height: windowSize.height.rounded())
        }
    }

    /// Computes clean integer heights for Tabletop upper stage and lower control deck without intersecting the hinge.
    public static func tabletopSplits(totalHeight: CGFloat, hingeRect: CGRect) -> (upper: CGFloat, gap: CGFloat, lower: CGFloat) {
        let top = max(120, hingeRect.minY.rounded())
        let gap = max(minimumHingeClearance, hingeRect.height.rounded())
        let bottom = max(120, (totalHeight - hingeRect.maxY).rounded())
        return (top, gap, bottom)
    }

    /// Computes clean integer widths for Book left and right pages without intersecting the hinge.
    public static func bookSplits(totalWidth: CGFloat, hingeRect: CGRect) -> (leading: CGFloat, gap: CGFloat, trailing: CGFloat) {
        let left = max(160, hingeRect.minX.rounded())
        let gap = max(minimumHingeClearance, hingeRect.width.rounded())
        let right = max(160, (totalWidth - hingeRect.maxX).rounded())
        return (left, gap, right)
    }
}

private struct DuoLayoutModeKey: EnvironmentKey {
    static let defaultValue: DuoLayoutMode = .compactSingle
}

private struct DuoTrailingOcclusionKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

public extension EnvironmentValues {
    var duoLayoutMode: DuoLayoutMode {
        get { self[DuoLayoutModeKey.self] }
        set { self[DuoLayoutModeKey.self] = newValue }
    }

    var duoTrailingOcclusion: CGFloat {
        get { self[DuoTrailingOcclusionKey.self] }
        set { self[DuoTrailingOcclusionKey.self] = newValue }
    }
}

/// Observes live FULL window dimensions (ignoring software keyboard shrinkage),
/// system reserved hinge/occlusion regions (iOS 27.1+), and DeviceHinge state.
public struct DuoPostureReader<Content: View>: View {
    public var previewOverride: DuoPreviewOverride
    @ViewBuilder public var content: (DuoLayoutMode, CGSize) -> Content

    @State private var isPartiallyOpen = false
    @State private var measuredSize: CGSize = .zero
    @State private var measuredDivisionRect: CGRect?
    @State private var measuredTrailingOcclusion: CGFloat = 0

    public init(
        previewOverride: DuoPreviewOverride = .automatic,
        @ViewBuilder content: @escaping (DuoLayoutMode, CGSize) -> Content
    ) {
        self.previewOverride = previewOverride
        self.content = content
    }

    public var body: some View {
        let mode = DuoGeometry.classify(
            windowSize: measuredSize,
            divisionRect: measuredDivisionRect,
            isPartiallyOpen: isPartiallyOpen,
            previewOverride: previewOverride
        )
        content(mode, measuredSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.duoLayoutMode, mode)
            .environment(\.duoTrailingOcclusion, measuredTrailingOcclusion)
            .modifier(HingeStatusObserver(isPartiallyOpen: $isPartiallyOpen))
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            updateMetrics(from: proxy)
                        }
                        .onChange(of: proxy.size) { _, _ in
                            updateMetrics(from: proxy)
                        }
                        .onChange(of: proxy.safeAreaInsets) { _, _ in
                            updateMetrics(from: proxy)
                        }
                }
                .ignoresSafeArea(.keyboard)
            )
    }

    private func updateMetrics(from proxy: GeometryProxy) {
        let newSize = CGSize(width: proxy.size.width.rounded(), height: proxy.size.height.rounded())
        if newSize.width > 0 && newSize.height > 0 && newSize != measuredSize {
            measuredSize = newSize
        }
        let div = extractDivisionRect(from: proxy)
        if div != measuredDivisionRect {
            measuredDivisionRect = div
        }
        let occ = extractTrailingOcclusion(from: proxy)
        if occ != measuredTrailingOcclusion {
            measuredTrailingOcclusion = occ
        }
    }

    private func extractDivisionRect(from proxy: GeometryProxy) -> CGRect? {
        #if DEBUG
        if let pretend = PretendHinge.inWindow, !pretend.isEmpty {
            return pretend
        }
        #endif
        if #available(iOS 27.1, *) {
            let regions = proxy.reservedRegions(kind: .division)
            if let first = regions.first, !first.frame.isEmpty {
                return first.frame
            }
        }
        return nil
    }

    private func extractTrailingOcclusion(from proxy: GeometryProxy) -> CGFloat {
        if #available(iOS 27.1, *) {
            let regions = proxy.reservedRegions(kind: .occlusion)
            let w = proxy.size.width
            var maxInset: CGFloat = 0
            for region in regions where region.isActive {
                let frame = region.frame
                // Check active camera/rail occlusions overlapping the upper-right trailing edge.
                if frame.maxX >= w - 12 && frame.minX > w * 0.5 {
                    let inset = max(0, w - frame.minX + 8)
                    maxInset = max(maxInset, inset)
                }
            }
            return maxInset.rounded()
        }
        return 0
    }
}

private struct HingeStatusObserver: ViewModifier {
    @Binding var isPartiallyOpen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, newContext in
                isPartiallyOpen = (newContext.hinge?.status == .partiallyOpen)
            }
        } else {
            content
        }
    }
}

/// Shared studio cinema design tokens — dark obsidian theater with electric-blue accent (no black+gold).
public enum CinemaTheme {
    public static let stageBlack = Color(red: 0.024, green: 0.027, blue: 0.039)      // #06070A
    public static let surfaceBase = Color(red: 0.067, green: 0.078, blue: 0.106)     // #11141B
    public static let surfaceElevated = Color(red: 0.106, green: 0.122, blue: 0.165) // #1B1F2A
    public static let surfaceGlass = Color(red: 0.133, green: 0.157, blue: 0.212)    // #222836
    public static let borderSubtle = Color.white.opacity(0.09)
    public static let textPrimary = Color(red: 0.957, green: 0.969, blue: 0.988)
    public static let textSecondary = Color(red: 0.643, green: 0.698, blue: 0.788)
    public static let accent = Color(red: 0.220, green: 0.741, blue: 0.973)          // #38BDF8
    public static let accentDeep = Color(red: 0.145, green: 0.388, blue: 0.922)      // #2563EB
    public static let success = Color(red: 0.204, green: 0.827, blue: 0.600)         // #34D399
    public static let warning = Color(red: 0.984, green: 0.749, blue: 0.141)         // #FBBF24
    public static let danger = Color(red: 0.973, green: 0.443, blue: 0.443)          // #F87171

    public static let heroGradient = LinearGradient(
        colors: [
            Color(red: 0.008, green: 0.039, blue: 0.165),
            Color(red: 0.039, green: 0.184, blue: 0.525),
            Color(red: 0.145, green: 0.388, blue: 0.922),
            Color(red: 0.067, green: 0.078, blue: 0.106),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}
