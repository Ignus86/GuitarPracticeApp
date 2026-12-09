/// Pure-Swift DEFLATE decoder (RFC 1951), written from the specification.
/// Used for Guitar Pro 7/8 `.gp` files (zip archives) on every platform, including Linux and Windows.
enum Inflate {
    enum Failure: Error, Equatable {
        case unexpectedEnd
        case invalidBlockType
        case invalidStoredLength
        case invalidCode
        case invalidDistance
        case outputTooLarge
    }

    /// Decompresses a raw DEFLATE stream.
    /// - Parameter maxOutputSize: hard limit protecting against decompression bombs.
    static func decompress(_ input: [UInt8], expectedSize: Int? = nil, maxOutputSize: Int = 64 << 20) throws -> [UInt8] {
        var reader = BitReader(bytes: input)
        var output: [UInt8] = []
        output.reserveCapacity(min(expectedSize ?? input.count * 4, maxOutputSize))

        var isFinal = false
        while !isFinal {
            isFinal = try reader.bits(1) == 1
            switch try reader.bits(2) {
            case 0:
                try storedBlock(&reader, &output, maxOutputSize)
            case 1:
                try compressedBlock(&reader, &output, Tables.fixedLiteral, Tables.fixedDistance, maxOutputSize)
            case 2:
                let (literal, distance) = try dynamicTables(&reader)
                try compressedBlock(&reader, &output, literal, distance, maxOutputSize)
            default:
                throw Failure.invalidBlockType
            }
        }
        return output
    }

    // MARK: - Blocks

    private static func storedBlock(_ reader: inout BitReader, _ output: inout [UInt8], _ limit: Int) throws {
        reader.alignToByte()
        let length = try reader.bits(16)
        let complement = try reader.bits(16)
        guard length == ~complement & 0xFFFF else { throw Failure.invalidStoredLength }
        guard output.count + length <= limit else { throw Failure.outputTooLarge }
        output.append(contentsOf: try reader.bytes(length))
    }

    private static func compressedBlock(
        _ reader: inout BitReader, _ output: inout [UInt8],
        _ literal: Huffman, _ distance: Huffman, _ limit: Int
    ) throws {
        while true {
            let symbol = try literal.decode(&reader)
            if symbol < 256 {
                guard output.count < limit else { throw Failure.outputTooLarge }
                output.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < Tables.lengthBase.count else { throw Failure.invalidCode }
                let length = Tables.lengthBase[lengthIndex] + (try reader.bits(Tables.lengthExtra[lengthIndex]))
                let distanceSymbol = try distance.decode(&reader)
                guard distanceSymbol < Tables.distanceBase.count else { throw Failure.invalidCode }
                let back = Tables.distanceBase[distanceSymbol] + (try reader.bits(Tables.distanceExtra[distanceSymbol]))
                guard back <= output.count else { throw Failure.invalidDistance }
                guard output.count + length <= limit else { throw Failure.outputTooLarge }
                // Byte-by-byte copy: source and destination may overlap (run-length encoding).
                let start = output.count - back
                for i in 0..<length {
                    output.append(output[start + i])
                }
            }
        }
    }

    private static func dynamicTables(_ reader: inout BitReader) throws -> (Huffman, Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeLengthCount = try reader.bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw Failure.invalidCode }

        var codeLengthLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeLengthCount {
            codeLengthLengths[Tables.codeLengthOrder[i]] = try reader.bits(3)
        }
        let codeLengthCode = try Huffman(lengths: codeLengthLengths)

        var lengths: [Int] = []
        lengths.reserveCapacity(literalCount + distanceCount)
        while lengths.count < literalCount + distanceCount {
            let symbol = try codeLengthCode.decode(&reader)
            switch symbol {
            case 0...15:
                lengths.append(symbol)
            case 16:
                guard let previous = lengths.last else { throw Failure.invalidCode }
                lengths.append(contentsOf: repeatElement(previous, count: 3 + (try reader.bits(2))))
            case 17:
                lengths.append(contentsOf: repeatElement(0, count: 3 + (try reader.bits(3))))
            default:
                lengths.append(contentsOf: repeatElement(0, count: 11 + (try reader.bits(7))))
            }
        }
        guard lengths.count == literalCount + distanceCount, lengths[256] != 0 else { throw Failure.invalidCode }
        return (
            try Huffman(lengths: Array(lengths[0..<literalCount])),
            try Huffman(lengths: Array(lengths[literalCount...]))
        )
    }
}

// MARK: - Bit reader

struct BitReader {
    private let bytes: [UInt8]
    private var position = 0
    private var buffer: UInt32 = 0
    private var count = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Reads `n` (0...16) bits, least significant first.
    mutating func bits(_ n: Int) throws -> Int {
        while count < n {
            guard position < bytes.count else { throw Inflate.Failure.unexpectedEnd }
            buffer |= UInt32(bytes[position]) << UInt32(count)
            position += 1
            count += 8
        }
        let value = Int(buffer & ((1 << UInt32(n)) - 1))
        buffer >>= UInt32(n)
        count -= n
        return value
    }

    /// Drops the remaining bits of the current byte (always fewer than 8 after `bits`).
    mutating func alignToByte() {
        buffer = 0
        count = 0
    }

    /// Reads whole bytes; only valid right after `alignToByte`.
    mutating func bytes(_ n: Int) throws -> ArraySlice<UInt8> {
        guard position + n <= bytes.count else { throw Inflate.Failure.unexpectedEnd }
        defer { position += n }
        return bytes[position..<position + n]
    }
}

// MARK: - Canonical Huffman decoding

struct Huffman {
    private var counts = [Int](repeating: 0, count: 16)
    private var symbols: [Int]

    /// Over-subscribed or incomplete codes are accepted: decoding stays memory-safe
    /// (`code - count < first` only returns indices inside `symbols`) and the zip CRC catches bad output.
    init(lengths: [Int]) throws {
        for length in lengths { counts[length] += 1 }
        counts[0] = 0
        var offsets = [Int](repeating: 0, count: 16)
        for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
        symbols = [Int](repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length != 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
        }
    }

    func decode(_ reader: inout BitReader) throws -> Int {
        var code = 0, first = 0, index = 0
        for length in 1...15 {
            code |= try reader.bits(1)
            let count = counts[length]
            if code - count < first {
                return symbols[index + (code - first)]
            }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        throw Inflate.Failure.invalidCode
    }
}

// MARK: - Static tables (RFC 1951 §3.2.5, §3.2.6, §3.2.7)

private enum Tables {
    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    static let fixedLiteral: Huffman = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        // Lengths are statically valid, so construction cannot fail.
        return try! Huffman(lengths: lengths)
    }()

    static let fixedDistance: Huffman = try! Huffman(lengths: [Int](repeating: 5, count: 30))
}
