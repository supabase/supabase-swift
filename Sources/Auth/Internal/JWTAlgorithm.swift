//
//  JWTVerifier.swift
//  Supabase
//
//  Created by Claude on 06/10/25.
//

import Crypto
import Foundation

enum JWTAlgorithm: String {
  case rs256 = "RS256"
  /// ECDSA over P-384 with SHA-384.
  case es384 = "ES384"
  /// ECDSA over P-521 (not P-512) with SHA-512.
  case es512 = "ES512"

  /// Binds the algorithm from the key, never from the token header. An EC key binds by its curve,
  /// and a present `alg` must name that same algorithm.
  init?(jwk: JWK) {
    switch (jwk.kty, jwk.crv, jwk.alg) {
    case ("EC", "P-384", nil), ("EC", "P-384", "ES384"):
      self = .es384
    case ("EC", "P-521", nil), ("EC", "P-521", "ES512"):
      self = .es512
    case (_, _, "RS256"):
      self = .rs256
    default:
      return nil
    }
  }

  func verify(
    jwt: DecodedJWT,
    jwk: JWK
  ) -> Bool {
    let message = "\(jwt.raw.header).\(jwt.raw.payload)".data(using: .utf8)!
    switch self {
    case .rs256:
      #if canImport(Security)
        guard let publicKey = jwk.rsaPublishKey else { return false }
        return SecKeyVerifySignature(
          publicKey,
          .rsaSignatureMessagePKCS1v15SHA256,
          message as CFData,
          jwt.signature as CFData,
          nil
        )
      #else
        return false
      #endif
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
    }
  }
}
