import Foundation

/// Spectral-flux onset detection function (half-wave rectified log-magnitude difference, Hann window).
/// Not thread-safe: owns reusable buffers.
public final class SpectralFlux {
    public let windowSize: Int
    private let fft: any FFTTransform
    private let window: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var previous: [Float]
    private var hasPrevious = false
    /// Only the guitar band counts (fewer noise-only bins, more weight to low notes).
    private let lowBin: Int
    private let highBin: Int
    private let compression: Double

    public init(sampleRate: Double, config: PitchDSPConfig, fftFactory: FFTFactory = RadixTwoFFT.factory) {
        let size = max(Int(config.onsetWindow * sampleRate), 64).nextPowerOfTwo
        windowSize = size
        let binWidth = sampleRate / Double(size)
        compression = config.fluxCompression
        lowBin = max(1, Int(config.fluxLowFrequency / binWidth))
        highBin = max(lowBin + 1, min(size / 2, Int(config.fluxHighFrequency / binWidth)))
        fft = fftFactory(size)
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        real = [Float](repeating: 0, count: size)
        imag = [Float](repeating: 0, count: size)
        previous = [Float](repeating: 0, count: size / 2)
    }

    /// Flux of the last `windowSize` samples against the previous call. Level-independent:
    /// magnitudes are compressed with log(1 + γ|X|) after normalizing to the window size.
    public func flux(_ frame: ArraySlice<Float>) -> Double {
        let x = frame.suffix(windowSize)
        guard x.count == windowSize else { return 0 }
        for (i, v) in x.enumerated() {
            real[i] = v * window[i]
            imag[i] = 0
        }
        fft.transform(real: &real, imag: &imag, inverse: false)
        let norm = 4 / Float(windowSize)
        var sum = 0.0
        for bin in lowBin..<highBin {
            let magnitude = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot() * norm
            let compressed = Float(log1p(compression * Double(magnitude)))
            if hasPrevious { sum += Double(max(0, compressed - previous[bin])) }
            previous[bin] = compressed
        }
        hasPrevious = true
        return sum / Double(highBin - lowBin) * 10
    }

    public func reset() {
        hasPrevious = false
    }
}
