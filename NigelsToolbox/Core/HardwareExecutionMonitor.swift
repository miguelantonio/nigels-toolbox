import Foundation
import CoreGraphics

/// Queries iPhone hardware capabilities, active core counts, Low Power Mode, and live thermal state
/// so every engine saturates Apple Silicon (ANE / CPU / Media Engine) without triggering memory jetsam or thermal throttling.
public enum HardwareExecutionMonitor {

    /// Bounded concurrency for Vision OCR & PDF page rasterization pipelines.
    /// Vision's Neural Engine backend reaches peak throughput at 2-3 concurrent handlers while keeping RAM bounded.
    public static var optimalVisionConcurrency: Int {
        let processInfo = ProcessInfo.processInfo
        if processInfo.isLowPowerModeEnabled {
            return 1
        }
        switch processInfo.thermalState {
        case .nominal:
            let cores = processInfo.activeProcessorCount
            let gigabytesRAM = Double(processInfo.physicalMemory) / (1024 * 1024 * 1024)
            if cores >= 6 && gigabytesRAM >= 5.5 {
                return 3
            }
            return max(1, min(2, cores / 2))
        case .fair:
            return 2
        case .serious, .critical:
            return 1
        @unknown default:
            return 2
        }
    }

    /// Maximum long-edge pixel dimension for ImageIO hardware downsampling prior to Vision OCR.
    /// 3072px preserves crisp sub-7pt typography while capping RGBA buffers at ~24 MB instead of ~195 MB on 48MP ProRAW photos.
    public static var optimalOCRMaxPixelDimension: Int {
        let processInfo = ProcessInfo.processInfo
        if processInfo.isLowPowerModeEnabled {
            return 2304
        }
        switch processInfo.thermalState {
        case .nominal, .fair:
            return 3072
        case .serious, .critical:
            return 2048
        @unknown default:
            return 2560
        }
    }

    /// Rasterization scale factor when converting scanned PDF pages (72 pt base) to CGImage for Vision OCR.
    /// 3.0x corresponds to 216 DPI, ideal for `VNRecognizeTextRequest` revision 3.
    public static var optimalPDFRasterScale: CGFloat {
        let processInfo = ProcessInfo.processInfo
        if processInfo.isLowPowerModeEnabled || processInfo.thermalState == .serious || processInfo.thermalState == .critical {
            return 2.25
        }
        return 3.0
    }

    /// Concise live status string shown in the workspace hardware status pill.
    public static var liveHardwareStatusBadge: String {
        let info = ProcessInfo.processInfo
        let cores = info.activeProcessorCount
        let thermalLabel: String
        switch info.thermalState {
        case .nominal:    thermalLabel = L10n.tr("Optimal Thermal")
        case .fair:       thermalLabel = L10n.tr("Warm")
        case .serious:    thermalLabel = L10n.tr("Throttled")
        case .critical:   thermalLabel = L10n.tr("Thermal Guard")
        @unknown default: thermalLabel = L10n.tr("Active")
        }
        if info.isLowPowerModeEnabled {
            return L10n.format("%lld-Core Silicon • %@", cores, L10n.tr("Eco Mode"))
        }
        return L10n.format("%lld-Core Silicon • %@", cores, thermalLabel)
    }
}
