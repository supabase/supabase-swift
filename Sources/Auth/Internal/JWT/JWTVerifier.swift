import Crypto
import CryptoExtras
import Foundation
import Helpers

enum JWTVerifier {
  enum Algorithm: String {
    case rs256 = "RS256"
    case es256 = "ES256"
    /// ECDSA over P-384 with SHA-384.
    case es384 = "ES384"
    /// ECDSA over P-521 (not P-512) with SHA-512.
    case es512 = "ES512"
    /// EdDSA over Ed25519 only: swift-crypto has no Ed448.
    case eddsa = "EdDSA"
  }

  /// Binds from the key type, then requires a present `alg` to name that same algorithm.
  static func algorithm(for jwk: JWK) -> Algorithm? {
    let implied: Algorithm? =
      switch (jwk.kty, jwk.crv) {
      case ("RSA", _): .rs256
      case ("EC", "P-256"): .es256
      case ("EC", "P-384"): .es384
      case ("EC", "P-521"): .es512
      case ("OKP", "Ed25519"): .eddsa
      default: nil
      }
    guard let alg = jwk.alg else {
      return implied
    }
    // RFC 9864 names the Ed25519 curve directly; it is equivalent to EdDSA on an Ed25519 key.
    let name = alg == "Ed25519" ? Algorithm.eddsa.rawValue : alg
    return Algorithm(rawValue: name) == implied ? implied : nil
  }

  static func verify(_ jwt: DecodedJWT, with jwk: JWK) -> Bool? {
    guard let algorithm = algorithm(for: jwk) else {
      return nil
    }

    let message = Data("\(jwt.raw.header).\(jwt.raw.payload)".utf8)
    switch algorithm {
    case .rs256:
      guard let publicKey = jwk.rsaPublicKey else {
        return false
      }
      return publicKey.isValidSignature(
        _RSA.Signing.RSASignature(rawRepresentation: jwt.signature),
        for: message,
        padding: .insecurePKCS1v1_5
      )
    case .es256:
      guard
        let publicKey = jwk.p256PublicKey,
        let signature = try? P256.Signing.ECDSASignature(rawRepresentation: jwt.signature)
      else {
        return false
      }
      return publicKey.isValidSignature(signature, for: message)
    case .es384:
      guard
        let publicKey = jwk.p384PublicKey,
        let signature = try? P384.Signing.ECDSASignature(rawRepresentation: jwt.signature)
      else {
        return false
      }
      return publicKey.isValidSignature(signature, for: message)
    case .es512:
      guard
        let publicKey = jwk.p521PublicKey,
        let signature = try? P521.Signing.ECDSASignature(rawRepresentation: jwt.signature)
      else {
        return false
      }
      return publicKey.isValidSignature(signature, for: message)
    case .eddsa:
      guard let publicKey = jwk.ed25519PublicKey else {
        return false
      }
      return publicKey.isValidSignature(jwt.signature, for: message)
    }
  }
}

extension JWK {
  var rsaPublicKey: _RSA.Signing.PublicKey? {
    guard kty == "RSA",
      let n,
      let modulus = Base64URL.decode(n),
      let e,
      let exponent = Base64URL.decode(e),
      // swift-crypto enforces this floor in `init(n:e:)` only from 4.5.2; the package allows 4.0.0.
      Self.bitLength(of: modulus) >= 2048
    else {
      return nil
    }

    return try? _RSA.Signing.PublicKey(n: modulus, e: exponent)
  }

  private static func bitLength(of bytes: Data) -> Int {
    guard let first = bytes.firstIndex(where: { $0 != 0 }) else {
      return 0
    }
    return (bytes.endIndex - first) * 8 - bytes[first].leadingZeroBitCount
  }
}
