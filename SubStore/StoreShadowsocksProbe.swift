import CryptoKit
import Foundation
import Network

// Shadowsocks AEAD UDP datagrams carry an independent salt and authentication tag.
struct StoreShadowsocksProbe {
    private let master: SymmetricKey
    private let identifier = UInt16.random(in: 0...UInt16.max)
    private let destination = Data([1, 1, 1, 1, 1, 0, 53])

    init?(_ node: [String: Any]) {
        guard node["cipher"] as? String == "chacha20-ietf-poly1305",
              let password = node["password"] as? String, !password.isEmpty,
              node["udp"] as? Bool != false, node["plugin"] == nil else { return nil }
        let bytes = Data(password.utf8)
        let first = Data(Insecure.MD5.hash(data: bytes))
        let second = Data(Insecure.MD5.hash(data: first + bytes))
        master = SymmetricKey(data: first + second)
    }

    private func key(_ salt: Data) -> SymmetricKey {
        HKDF<Insecure.SHA1>.deriveKey(inputKeyMaterial: master, salt: salt,
                                      info: Data("ss-subkey".utf8), outputByteCount: 32)
    }

    func query() throws -> Data {
        var payload = destination
        payload.append(contentsOf: [UInt8(identifier >> 8), UInt8(truncatingIfNeeded: identifier),
                                    1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7])
        payload.append(Data("example".utf8))
        payload.append(3)
        payload.append(Data("com".utf8))
        payload.append(contentsOf: [0, 0, 1, 0, 1])
        let salt = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let nonce = try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 12))
        let sealed = try ChaChaPoly.seal(payload, using: key(salt), nonce: nonce)
        return salt + sealed.ciphertext + sealed.tag
    }

    func matches(_ packet: Data) -> Bool {
        guard packet.count >= 32 + 16 + destination.count + 12 else { return false }
        let combined = Data(repeating: 0, count: 12) + packet.dropFirst(32)
        guard let box = try? ChaChaPoly.SealedBox(combined: combined),
              let plaintext = try? ChaChaPoly.open(box, using: key(Data(packet.prefix(32)))),
              plaintext.starts(with: destination) else { return false }
        let response = Array(plaintext.dropFirst(destination.count))
        return response.count >= 12 && response[0] == UInt8(identifier >> 8)
            && response[1] == UInt8(truncatingIfNeeded: identifier) && response[2] & 0x80 != 0
    }

    func send(on connection: NWConnection, completion: @escaping (Bool) -> Void) {
        guard let packet = try? query() else { completion(false); return }
        connection.send(content: packet, completion: .contentProcessed { error in
            guard error == nil else { completion(false); return }
            connection.receiveMessage { data, _, _, error in
                completion(error == nil && data.map(matches) == true)
            }
        })
    }
}
