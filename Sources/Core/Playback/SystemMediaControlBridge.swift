import UIKit
import MediaPlayer

/// Bridges swipe gestures to real hardware system volume (via hidden MPVolumeView slider)
/// and screen brightness (via active UIWindowScene screen), falling back to gentle dimming below 0%.
@MainActor
public final class SystemMediaControlBridge {
    public static let shared = SystemMediaControlBridge()

    private let volumeView: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        v.clipsToBounds = true
        v.alpha = 0.001
        v.isUserInteractionEnabled = false
        return v
    }()

    private weak var volumeSlider: UISlider?
    private var attached = false

    public init() {}

    public func attachIfNeeded() {
        guard !attached else { return }
        guard let window = activeKeyWindow() else { return }
        window.addSubview(volumeView)
        attached = true
        resolveSlider()
    }

    private func activeWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private func activeKeyWindow() -> UIWindow? {
        guard let scene = activeWindowScene() else { return nil }
        return scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
    }

    private func resolveSlider() {
        if volumeSlider != nil { return }
        for subview in volumeView.subviews {
            if let slider = subview as? UISlider {
                volumeSlider = slider
                return
            }
        }
    }

    public func currentSystemVolume() -> Float {
        attachIfNeeded()
        resolveSlider()
        if let slider = volumeSlider {
            return slider.value
        }
        return AVAudioSession.sharedInstance().outputVolume
    }

    /// Adjusts the real iOS system volume (0.0...1.0) so hardware buttons stay 100% in sync.
    public func setSystemVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        attachIfNeeded()
        resolveSlider()
        if let slider = volumeSlider {
            slider.value = clamped
            slider.sendActions(for: .valueChanged)
        }
    }

    public func currentScreenBrightness() -> CGFloat {
        activeWindowScene()?.screen.brightness ?? 0.7
    }

    /// Sets real screen brightness (0.0...1.0). Values below 0.0 return extra dimming factor (0.0...0.65).
    public func applyBrightness(_ level: CGFloat) -> CGFloat {
        let clamped = max(-0.5, min(1.0, level))
        if clamped >= 0 {
            activeWindowScene()?.screen.brightness = clamped
            return 0.0
        } else {
            activeWindowScene()?.screen.brightness = 0.0
            return min(0.65, abs(clamped) * 1.1)
        }
    }
}
