import Crypto
import Foundation
import HTTPTypes

enum HTTPRequestVerificationError: Error {
    case missingSigningSecret
    case missingSignature
    case missingTimestamp
    case invalidTimestamp
    case expiredTimestamp
    case invalidSignature
}

struct HTTPRequestVerifier {
    private static let signatureField = HTTPField.Name("x-slack-signature")!
    private static let timestampField = HTTPField.Name("x-slack-request-timestamp")!
    private static let maxAge: TimeInterval = 60 * 5

    let signingSecret: String
    let now: @Sendable () -> Date

    init(signingSecret: String, now: @escaping @Sendable () -> Date = Date.init) {
        self.signingSecret = signingSecret
        self.now = now
    }

    func verify(headerFields: HTTPFields, body: Foundation.Data) throws {
        guard !signingSecret.isEmpty else {
            throw HTTPRequestVerificationError.missingSigningSecret
        }
        guard let signature = headerFields[values: Self.signatureField].first else {
            throw HTTPRequestVerificationError.missingSignature
        }
        guard let timestamp = headerFields[values: Self.timestampField].first else {
            throw HTTPRequestVerificationError.missingTimestamp
        }
        guard let unixTimestamp = Double(timestamp) else {
            throw HTTPRequestVerificationError.invalidTimestamp
        }
        guard abs(now().timeIntervalSince1970 - unixTimestamp) <= Self.maxAge else {
            throw HTTPRequestVerificationError.expiredTimestamp
        }

        guard signature.hasPrefix("v0=") else {
            throw HTTPRequestVerificationError.invalidSignature
        }
        let hexSignature = String(signature.dropFirst(3))
        guard let signatureBytes = Self.decodeHex(hexSignature) else {
            throw HTTPRequestVerificationError.invalidSignature
        }

        let base = "v0:\(timestamp):" + String(decoding: body, as: UTF8.self)
        let key = SymmetricKey(data: Foundation.Data(signingSecret.utf8))
        let baseData = Foundation.Data(base.utf8)

        guard HMAC<SHA256>.isValidAuthenticationCode(signatureBytes, authenticating: baseData, using: key) else {
            throw HTTPRequestVerificationError.invalidSignature
        }
    }
}

extension HTTPRequestVerifier {
    /// Decodes UTF-8 bytes rather than characters: the header comes from an unverified request, and in a value with
    /// multi-byte characters an index that advances by two characters can pass the end of the string and trap.
    private static func decodeHex(_ hex: String) -> Foundation.Data? {
        let digits = Array(hex.utf8)
        guard digits.count.isMultiple(of: 2) else { return nil }

        var data = Foundation.Data(capacity: digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else { return nil }
            data.append(high << 4 | low)
        }
        return data
    }

    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            digit - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"):
            digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"):
            digit - UInt8(ascii: "A") + 10
        default:
            nil
        }
    }
}
