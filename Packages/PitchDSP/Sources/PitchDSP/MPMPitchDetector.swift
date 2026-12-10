import Foundation

public struct PitchEstimate: Sendable, Hashable {
    public var frequency: Double
    /// NSDF peak height, 0...1 (1 = perfectly periodic).
    public var clarity: Double
    /// Other NSDF key maxima at shorter lags (higher pitches) with clarity ≥ 0.5.
    public var alternatives: [PitchEstimate] = []

    public init(frequency: Double, clarity: Double, alternatives: [PitchEstimate] = []) {
        self.frequency = frequency
        self.clarity = clarity
        self.alternatives = alternatives
    }

    public var midi: Double { 69 + 12 * log2(frequency / 440) }
}

/// Pitch detection with the McLeod Pitch Method (normalized square difference function),
/// written from the published algorithm. Autocorrelation is computed with an FFT.
/// Not thread-safe: owns reusable buffers; use one instance per analysis thread.
public final class MPMPitchDetector {
    public let sampleRate: Double
    public let windowSize: Int
    private let minLag: Int
    private let maxLag: Int
    private let k: Double
    private let fft: any FFTTransform
    private var real: [Float]
    private var imag: [Float]
    private var nsdf: [Double]
    private var centered: [Float]

    public init(sampleRate: Double, config: PitchDSPConfig, fftFactory: FFTFactory = RadixTwoFFT.factory) {
        self.sampleRate = sampleRate
        let window = max(Int(config.pitchWindow * sampleRate), 64)
        windowSize = window
        minLag = max(2, Int(sampleRate / config.maxFrequency))
        maxLag = min(window - 2, Int(sampleRate / config.minFrequency) + 1)
        k = config.mpmK
        fft = fftFactory((2 * window).nextPowerOfTwo)
        real = [Float](repeating: 0, count: fft.size)
        imag = [Float](repeating: 0, count: fft.size)
        nsdf = [Double](repeating: 0, count: window)
        centered = [Float](repeating: 0, count: window)
    }

    /// Estimates the pitch of the last `windowSize` samples of `frame` (shorter input returns nil).
    public func estimate(_ frame: ArraySlice<Float>) -> PitchEstimate? {
        guard frame.count >= windowSize, maxLag > minLag else { return nil }
        let x = frame.suffix(windowSize)
        let n = windowSize

        // Remove the window mean: a DC offset (interface offset, decaying excitation) keeps the NSDF
        // positive at every lag, so no key maximum would be found.
        var sum = 0.0
        for v in x { sum += Double(v) }
        let mean = Float(sum / Double(n))
        for (i, v) in x.enumerated() { centered[i] = v - mean }

        // Autocorrelation r(τ) via FFT of the zero-padded window.
        var energy = 0.0
        for i in 0..<n {
            real[i] = centered[i]
            imag[i] = 0
            energy += Double(centered[i]) * Double(centered[i])
        }
        guard energy > 1e-12 else { return nil }
        for i in n..<fft.size { real[i] = 0; imag[i] = 0 }
        fft.transform(real: &real, imag: &imag, inverse: false)
        for i in 0..<fft.size {
            real[i] = real[i] * real[i] + imag[i] * imag[i]
            imag[i] = 0
        }
        fft.transform(real: &real, imag: &imag, inverse: true)
        let scale = 1 / Double(fft.size)

        // NSDF n(τ) = 2 r(τ) / m(τ), with m(τ) = Σ x_j² + x_{j+τ}² updated incrementally.
        var m = 2 * energy
        for tau in 0..<min(maxLag + 2, n) {
            if tau > 0 {
                let a = Double(centered[tau - 1]), b = Double(centered[n - tau])
                m -= a * a + b * b
            }
            nsdf[tau] = m > 1e-12 ? 2 * Double(real[tau]) * scale / m : 0
        }

        // Key maxima: highest point between each positive-going and negative-going zero crossing.
        var peaks: [(lag: Int, value: Double)] = []
        var tau = 1
        let upper = min(maxLag + 1, n - 1)
        while tau < upper && nsdf[tau] > 0 { tau += 1 }        // skip the zero-lag lobe
        while tau < upper {
            while tau < upper && nsdf[tau] <= 0 { tau += 1 }
            var best = tau
            while tau < upper && nsdf[tau] > 0 {
                if nsdf[tau] > nsdf[best] { best = tau }
                tau += 1
            }
            if best >= minLag && best <= maxLag && best < upper && nsdf[best] > 0 { peaks.append((best, nsdf[best])) }
        }
        guard let highest = peaks.map(\.value).max(), highest > 0 else { return nil }
        guard let chosen = peaks.first(where: { $0.value >= k * highest }) else { return nil }

        guard var best = refined(chosen.lag, n: n) else { return nil }
        // Shorter-lag peaks: candidate higher pitches when the chosen one is the common period of two notes.
        best.alternatives = peaks.filter { $0.lag < chosen.lag && $0.value >= 0.5 }.compactMap { refined($0.lag, n: n) }
        return best
    }

    /// Parabolic interpolation around a key maximum.
    private func refined(_ i: Int, n: Int) -> PitchEstimate? {
        var lag = Double(i)
        var value = nsdf[i]
        if i > 0 && i + 1 < n {
            let (a, b, c) = (nsdf[i - 1], nsdf[i], nsdf[i + 1])
            let denom = a - 2 * b + c
            if denom != 0 {
                let shift = 0.5 * (a - c) / denom
                lag += shift
                value = b - 0.25 * (a - c) * shift
            }
        }
        guard lag > 0 else { return nil }
        return PitchEstimate(frequency: sampleRate / lag, clarity: min(value, 1))
    }
}
