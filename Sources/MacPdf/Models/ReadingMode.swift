import AppKit
import CoreImage

/// Softens bright pages for night reading. Only the display changes; the file is never touched.
enum ReadingMode: String, CaseIterable, Identifiable {
    case normal, night, sepia

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return String(localized: "Normal")
        case .night: return String(localized: "Gece (Koyu Gri)")
        case .sepia: return String(localized: "Sepya")
        }
    }

    var systemImage: String {
        switch self {
        case .normal: return "sun.max"
        case .night: return "moon"
        case .sepia: return "cup.and.saucer"
        }
    }

    /// Night: invert, turn the hues back, then lift black and dim white so the page reads
    /// as dark grey with light grey text. Sepia: warm tone, slightly dimmed.
    var filters: [CIFilter] {
        switch self {
        case .normal:
            return []
        case .night:
            guard let invert = CIFilter(name: "CIColorInvert"),
                  let hue = CIFilter(name: "CIHueAdjust"),
                  let range = CIFilter(name: "CIColorMatrix") else { return [] }
            hue.setValue(Double.pi, forKey: kCIInputAngleKey)
            let scale = Self.nightScale
            range.setValue(CIVector(x: scale, y: 0, z: 0, w: 0), forKey: "inputRVector")
            range.setValue(CIVector(x: 0, y: scale, z: 0, w: 0), forKey: "inputGVector")
            range.setValue(CIVector(x: 0, y: 0, z: scale, w: 0), forKey: "inputBVector")
            range.setValue(CIVector(x: Self.nightBias, y: Self.nightBias, z: Self.nightBias, w: 0), forKey: "inputBiasVector")
            return [invert, hue, range]
        case .sepia:
            guard let sepia = CIFilter(name: "CISepiaTone"),
                  let dim = CIFilter(name: "CIColorMatrix") else { return [] }
            sepia.setValue(0.55, forKey: kCIInputIntensityKey)
            dim.setValue(CIVector(x: 0.96, y: 0, z: 0, w: 0), forKey: "inputRVector")
            dim.setValue(CIVector(x: 0, y: 0.92, z: 0, w: 0), forKey: "inputGVector")
            dim.setValue(CIVector(x: 0, y: 0, z: 0.82, w: 0), forKey: "inputBVector")
            return [sepia, dim]
        }
    }

    private static let nightScale: CGFloat = 0.78
    private static let nightBias: CGFloat = 0.13
}
