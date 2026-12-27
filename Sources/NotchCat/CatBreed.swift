import AppKit

/// Five handcrafted pixel-art cat breeds with bespoke coats, markings, and jewel eye palettes.
enum CatBreed: String, CaseIterable {
    case calico
    case orange
    case tuxedo
    case siamese
    case british

    private static let defaultsKey = "NotchCatBreed"

    static var saved: CatBreed {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let breed = CatBreed(rawValue: raw) {
                return breed
            }
            return .calico
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    var displayName: String {
        switch self {
        case .calico:  return "三花奶猫"
        case .orange:  return "大橘猫"
        case .tuxedo:  return "奶牛猫"
        case .siamese: return "暹罗猫"
        case .british: return "英短蓝猫"
        }
    }

    /// Small preview swatch color for the breed switcher menu.
    var swatchNSColor: NSColor {
        switch self {
        case .calico:  return NSColor(calibratedRed: 0.94, green: 0.62, blue: 0.36, alpha: 1)
        case .orange:  return NSColor(calibratedRed: 0.95, green: 0.56, blue: 0.22, alpha: 1)
        case .tuxedo:  return NSColor(calibratedRed: 0.28, green: 0.29, blue: 0.34, alpha: 1)
        case .siamese: return NSColor(calibratedRed: 0.56, green: 0.41, blue: 0.32, alpha: 1)
        case .british: return NSColor(calibratedRed: 0.58, green: 0.63, blue: 0.71, alpha: 1)
        }
    }

    struct VisualSpec {
        /// 24×21 pixel grid using symbolic fur tokens:
        /// `F` primary fur, `A` accent patch, `X` deep stripe/mask, `S` fur shadow,
        /// `Z` secondary light belly/muzzle/paws, `Y` light shadow, `P` nose/inner ear, `B` cheek blush
        let grid: [String]
        let furPalette: [Character: CGColor]
        let everydayBlush: CGColor
        let rosyBlush: CGColor
        let iris: CGColor
        let irisLight: CGColor
        let pupil: CGColor
        /// High-contrast line color for `^ ^`, `> <`, blink lid line, and outer lash flick.
        let eyeLine: CGColor
        let lidColor: CGColor
        let mouth: CGColor
        let tongue: CGColor
        let whisker: CGColor
        let tailMain: CGColor
        let tailTip: CGColor
        let pawMain: CGColor
        let pawShade: CGColor
        let toeBean: CGColor
    }

    private static func cg(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: 1).cgColor
    }

    var spec: VisualSpec {
        switch self {
        case .calico:
            return VisualSpec(
                grid: [
                    "........................",
                    "....AA..........FF......",
                    "...AXXA........FPPF.....",
                    "...APPAA......FPPAF.....",
                    "...AAAAAAFFFFFFFAFF.....",
                    "..AAAAAAAAFFFFFFFFFF....",
                    "..AAAFFFFAAFFFFFFFFF....",
                    "..AAFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFBFFFFPPFFFFBFFF....",
                    "..SFFFFFFFFFFFFFFFFS....",
                    "...SFFFFFFFFFFFFFFS.....",
                    "....SSFFFFFFFFFFSS......",
                    ".....FFFFFFFFFFFF.......",
                    "....SFFFFFFFFFFFFS......",
                    "....FFSSFFFFFFSSFF......",
                    "....FFFF......FFFF......",
                    "........................",
                ],
                furPalette: [
                    "F": Self.cg(0.976, 0.949, 0.902),
                    "A": Self.cg(0.940, 0.600, 0.330),
                    "X": Self.cg(0.810, 0.450, 0.200),
                    "S": Self.cg(0.870, 0.800, 0.720),
                    "Z": Self.cg(0.990, 0.980, 0.960),
                    "Y": Self.cg(0.900, 0.860, 0.820),
                    "P": Self.cg(0.965, 0.600, 0.680),
                ],
                everydayBlush: Self.cg(0.980, 0.790, 0.800),
                rosyBlush: Self.cg(0.980, 0.560, 0.640),
                iris: Self.cg(0.360, 0.235, 0.310),
                irisLight: Self.cg(0.580, 0.410, 0.510),
                pupil: Self.cg(0.100, 0.070, 0.115),
                eyeLine: Self.cg(0.240, 0.165, 0.190),
                lidColor: Self.cg(0.976, 0.949, 0.902),
                mouth: Self.cg(0.460, 0.310, 0.275),
                tongue: Self.cg(0.940, 0.530, 0.620),
                whisker: Self.cg(0.870, 0.800, 0.720),
                tailMain: Self.cg(0.940, 0.600, 0.330),
                tailTip: Self.cg(0.810, 0.450, 0.200),
                pawMain: Self.cg(0.976, 0.949, 0.902),
                pawShade: Self.cg(0.870, 0.800, 0.720),
                toeBean: Self.cg(0.965, 0.600, 0.680)
            )

        case .orange:
            return VisualSpec(
                grid: [
                    "........................",
                    "....FF..........FF......",
                    "...FPPF........FPPF.....",
                    "...FPPFF......FFPPF.....",
                    "...FFFFFFFXFFFFFFFF.....",
                    "..FFFFFXFFXFFXFFFFFF....",
                    "..FFFFFFXFXFXFFFFFFF....",
                    "..XFFFFFFFFFFFFFFFFX....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..XXFFFFFFFFFFFFFFXX....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..XFFFFFFZZZZFFFFFFX....",
                    "..FFFBFFZZPPZZFFBFFF....",
                    "..SFFFFZZZZZZZZFFFFS....",
                    "...SFFFZZZZZZZZFFFS.....",
                    "....SSFZZZZZZZZFSS......",
                    ".....FFZZZZZZZZFF.......",
                    "....SFFFZZZZZZFFFS......",
                    "....ZZYYFFFFFFYYZZ......",
                    "....ZZZZ......ZZZZ......",
                    "........................",
                ],
                furPalette: [
                    "F": Self.cg(0.950, 0.620, 0.300),
                    "A": Self.cg(0.950, 0.620, 0.300),
                    "X": Self.cg(0.800, 0.440, 0.170),
                    "S": Self.cg(0.840, 0.500, 0.220),
                    "Z": Self.cg(0.990, 0.935, 0.830),
                    "Y": Self.cg(0.900, 0.810, 0.690),
                    "P": Self.cg(0.970, 0.580, 0.640),
                ],
                everydayBlush: Self.cg(0.990, 0.660, 0.580),
                rosyBlush: Self.cg(0.980, 0.480, 0.500),
                iris: Self.cg(0.360, 0.660, 0.330),
                irisLight: Self.cg(0.640, 0.860, 0.480),
                pupil: Self.cg(0.080, 0.125, 0.070),
                eyeLine: Self.cg(0.300, 0.160, 0.090),
                lidColor: Self.cg(0.950, 0.620, 0.300),
                mouth: Self.cg(0.460, 0.270, 0.190),
                tongue: Self.cg(0.940, 0.520, 0.600),
                whisker: Self.cg(0.990, 0.935, 0.830),
                tailMain: Self.cg(0.950, 0.620, 0.300),
                tailTip: Self.cg(0.800, 0.440, 0.170),
                pawMain: Self.cg(0.990, 0.935, 0.830),
                pawShade: Self.cg(0.900, 0.810, 0.690),
                toeBean: Self.cg(0.970, 0.580, 0.640)
            )

        case .tuxedo:
            return VisualSpec(
                grid: [
                    "........................",
                    "....FF..........FF......",
                    "...FPPF........FPPF.....",
                    "...FPPFF......FFPPF.....",
                    "...FFFFFFFFFFFFFFFF.....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFZZFFFFFFFF....",
                    "..FFFFFFFZZZZFFFFFFF....",
                    "..FFFFFFFZZZZFFFFFFF....",
                    "..FFFFFFZZZZZZFFFFFF....",
                    "..FFFFFFZZZZZZFFFFFF....",
                    "..FFFFFZZZZZZZZFFFFF....",
                    "..FFFFBZZZPPZZZBFFFF....",
                    "..SFFZZZZZZZZZZZZFFS....",
                    "...SFZZZZZZZZZZZZFS.....",
                    "....SSZZZZZZZZZZSS......",
                    ".....FFZZZZZZZZFF.......",
                    "....SFFZZZZZZZZFFS......",
                    "....ZZYYFFFFFFYYZZ......",
                    "....ZZZZ......ZZZZ......",
                    "........................",
                ],
                furPalette: [
                    "F": Self.cg(0.245, 0.250, 0.295),
                    "A": Self.cg(0.245, 0.250, 0.295),
                    "X": Self.cg(0.165, 0.170, 0.205),
                    "S": Self.cg(0.350, 0.355, 0.410),
                    "Z": Self.cg(0.980, 0.972, 0.955),
                    "Y": Self.cg(0.860, 0.850, 0.840),
                    "P": Self.cg(0.970, 0.600, 0.680),
                ],
                everydayBlush: Self.cg(0.980, 0.700, 0.760),
                rosyBlush: Self.cg(0.990, 0.520, 0.620),
                iris: Self.cg(0.790, 0.810, 0.260),
                irisLight: Self.cg(0.940, 0.950, 0.560),
                pupil: Self.cg(0.080, 0.080, 0.060),
                // Light silver-cream line color so `^ ^`, `> <`, and blink lines pop on charcoal fur!
                eyeLine: Self.cg(0.940, 0.925, 0.950),
                lidColor: Self.cg(0.245, 0.250, 0.295),
                mouth: Self.cg(0.300, 0.240, 0.250),
                tongue: Self.cg(0.950, 0.540, 0.630),
                whisker: Self.cg(0.820, 0.820, 0.850),
                tailMain: Self.cg(0.245, 0.250, 0.295),
                tailTip: Self.cg(0.980, 0.972, 0.955),
                pawMain: Self.cg(0.980, 0.972, 0.955),
                pawShade: Self.cg(0.860, 0.850, 0.840),
                toeBean: Self.cg(0.970, 0.600, 0.680)
            )

        case .siamese:
            return VisualSpec(
                grid: [
                    "........................",
                    "....AA..........AA......",
                    "...AXXA........AXXA.....",
                    "...AXXAF......FAXXA.....",
                    "...FAFFFFFFFFFFFFAF.....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFXXXXFFFFFFF....",
                    "..FFFFFFXXXXXXFFFFFF....",
                    "..FFFFFXXXXXXXXFFFFF....",
                    "..FFFFXXXXXXXXXXFFFF....",
                    "..FFFFXXXXXXXXXXFFFF....",
                    "..FFFBXXXXPPXXXXBFFF....",
                    "..SFFFXXXXXXXXXXFFFS....",
                    "...SFFFXXXXXXXXFFFS.....",
                    "....SSFFXXXXXXFFSS......",
                    ".....FFFFFFFFFFFF.......",
                    "....SFFFFFFFFFFFFS......",
                    "....AAXXFFFFFFXXAA......",
                    "....AAAA......AAAA......",
                    "........................",
                ],
                furPalette: [
                    "F": Self.cg(0.960, 0.915, 0.830),
                    "A": Self.cg(0.360, 0.250, 0.200),
                    "X": Self.cg(0.550, 0.400, 0.315),
                    "S": Self.cg(0.860, 0.790, 0.695),
                    "Z": Self.cg(0.990, 0.960, 0.910),
                    "Y": Self.cg(0.880, 0.820, 0.740),
                    "P": Self.cg(0.410, 0.270, 0.250),
                ],
                everydayBlush: Self.cg(0.970, 0.740, 0.740),
                rosyBlush: Self.cg(0.980, 0.540, 0.600),
                iris: Self.cg(0.310, 0.590, 0.970),
                irisLight: Self.cg(0.620, 0.830, 1.000),
                pupil: Self.cg(0.060, 0.095, 0.210),
                eyeLine: Self.cg(0.180, 0.115, 0.100),
                lidColor: Self.cg(0.550, 0.400, 0.315),
                mouth: Self.cg(0.240, 0.155, 0.130),
                tongue: Self.cg(0.940, 0.530, 0.620),
                whisker: Self.cg(0.860, 0.790, 0.695),
                tailMain: Self.cg(0.360, 0.250, 0.200),
                tailTip: Self.cg(0.280, 0.190, 0.150),
                pawMain: Self.cg(0.360, 0.250, 0.200),
                pawShade: Self.cg(0.280, 0.190, 0.150),
                toeBean: Self.cg(0.680, 0.460, 0.480)
            )

        case .british:
            return VisualSpec(
                grid: [
                    "........................",
                    "....FF..........FF......",
                    "...FPPF........FPPF.....",
                    "...FPPFF......FFPPF.....",
                    "...FFFFFFFFFFFFFFFF.....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFFFFFFFFFFF....",
                    "..FFFFFFFFZZFFFFFFFF....",
                    "..FFFBFFFZPPZFFFBFFF....",
                    "..SFFFFZZZZZZZZFFFFS....",
                    "...SFFFZZZZZZZZFFFS.....",
                    "....SSFFZZZZZZFFSS......",
                    ".....FFFFFFFFFFFF.......",
                    "....SFFFFFFFFFFFFS......",
                    "....FFSSFFFFFFSSFF......",
                    "....FFFF......FFFF......",
                    "........................",
                ],
                furPalette: [
                    "F": Self.cg(0.585, 0.625, 0.700),
                    "A": Self.cg(0.585, 0.625, 0.700),
                    "X": Self.cg(0.495, 0.535, 0.610),
                    "S": Self.cg(0.490, 0.530, 0.605),
                    "Z": Self.cg(0.700, 0.740, 0.805),
                    "Y": Self.cg(0.600, 0.640, 0.715),
                    "P": Self.cg(0.870, 0.620, 0.670),
                ],
                everydayBlush: Self.cg(0.880, 0.660, 0.720),
                rosyBlush: Self.cg(0.960, 0.540, 0.640),
                iris: Self.cg(0.940, 0.590, 0.190),
                irisLight: Self.cg(1.000, 0.830, 0.460),
                pupil: Self.cg(0.140, 0.080, 0.030),
                eyeLine: Self.cg(0.220, 0.230, 0.285),
                lidColor: Self.cg(0.585, 0.625, 0.700),
                mouth: Self.cg(0.280, 0.285, 0.345),
                tongue: Self.cg(0.940, 0.530, 0.620),
                whisker: Self.cg(0.760, 0.800, 0.860),
                tailMain: Self.cg(0.585, 0.625, 0.700),
                tailTip: Self.cg(0.490, 0.530, 0.605),
                pawMain: Self.cg(0.585, 0.625, 0.700),
                pawShade: Self.cg(0.490, 0.530, 0.605),
                toeBean: Self.cg(0.870, 0.620, 0.670)
            )
        }
    }
}
