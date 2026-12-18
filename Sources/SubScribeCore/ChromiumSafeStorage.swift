import Foundation
import CommonCrypto
import Security

/// Chromium's macOS cookie seal: "v10"-prefixed values, AES-128-CBC under
/// PBKDF2-SHA1(keychain password, "saltysalt", 1003 rounds), IV of sixteen
/// spaces. Cookie-DB version >= 24 prepends a 32-byte hash to the plaintext.
enum ChromiumSafeStorage {
    static func deriveKey(password: Data) -> Data {
        var key = Data(count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        _ = key.withUnsafeMutableBytes { keyPtr in
            password.withUnsafeBytes { passPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.bindMemory(to: Int8.self).baseAddress,
                    password.count,
                    salt,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    1003,
                    keyPtr.bindMemory(to: UInt8.self).baseAddress,
                    kCCKeySizeAES128
                )
            }
        }
        return key
    }

    /// Plain bytes of a sealed value, or nil for anything undecryptable.
    static func decrypt(_ sealed: Data, key: Data, stripHashPrefix: Bool) -> Data? {
        guard sealed.count > 3, sealed.prefix(3) == Data("v10".utf8) else { return nil }
        let body = sealed.dropFirst(3)
        guard !body.isEmpty, body.count % kCCBlockSizeAES128 == 0 else { return nil }
        let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
        var out = Data(count: body.count + kCCBlockSizeAES128)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr in
            body.withUnsafeBytes { bodyPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress,
                            key.count,
                            ivPtr.baseAddress,
                            bodyPtr.baseAddress,
                            body.count,
                            outPtr.baseAddress,
                            outPtr.count,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        var plain = out.prefix(moved)
        if stripHashPrefix, plain.count > 32 {
            plain = plain.dropFirst(32)
        }
        return Data(plain)
    }
}
