import Foundation

/// Complex FFT of a fixed power-of-two size, in place on caller-owned buffers (no allocation per call).
/// The iOS app can provide an Accelerate (vDSP) implementation; this module ships a pure-Swift one.
public protocol FFTTransform: Sendable {
    var size: Int { get }
    /// Forward (or inverse, unnormalized) transform of `real` + i·`imag`, both of length `size`.
    func transform(real: inout [Float], imag: inout [Float], inverse: Bool)
}

/// Factory so detectors can create transforms of the sizes they need.
public typealias FFTFactory = @Sendable (Int) -> any FFTTransform

/// Iterative radix-2 Cooley-Tukey FFT with precomputed twiddles and bit-reversal table.
public struct RadixTwoFFT: FFTTransform {
    public let size: Int
    private let cosTable: [Float]
    private let sinTable: [Float]
    private let bitReversed: [Int]

    public static let factory: FFTFactory = { RadixTwoFFT(size: $0) }

    public init(size: Int) {
        precondition(size >= 2 && size & (size - 1) == 0, "FFT size must be a power of two")
        self.size = size
        cosTable = (0..<size / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sinTable = (0..<size / 2).map { Float(sin(2 * Double.pi * Double($0) / Double(size))) }
        let bits = size.trailingZeroBitCount
        bitReversed = (0..<size).map { i in
            var r = 0
            for b in 0..<bits where i & (1 << b) != 0 { r |= 1 << (bits - 1 - b) }
            return r
        }
    }

    public func transform(real: inout [Float], imag: inout [Float], inverse: Bool) {
        precondition(real.count == size && imag.count == size, "Buffer size mismatch")
        for i in 0..<size {
            let j = bitReversed[i]
            if j > i {
                real.swapAt(i, j)
                imag.swapAt(i, j)
            }
        }
        let sign: Float = inverse ? 1 : -1
        var length = 2
        while length <= size {
            let half = length / 2
            let step = size / length
            var start = 0
            while start < size {
                for k in 0..<half {
                    let wr = cosTable[k * step]
                    let wi = sign * sinTable[k * step]
                    let a = start + k, b = a + half
                    let tr = real[b] * wr - imag[b] * wi
                    let ti = real[b] * wi + imag[b] * wr
                    real[b] = real[a] - tr
                    imag[b] = imag[a] - ti
                    real[a] += tr
                    imag[a] += ti
                }
                start += length
            }
            length <<= 1
        }
    }
}

extension Int {
    /// Smallest power of two ≥ self (minimum 2).
    var nextPowerOfTwo: Int {
        var p = 2
        while p < self { p <<= 1 }
        return p
    }
}
