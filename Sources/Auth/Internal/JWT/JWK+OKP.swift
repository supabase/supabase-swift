import Crypto
import Foundation

extension JWK {
  var ed25519PublicKey: Curve25519.Signing.PublicKey? {
    guard kty == "OKP",
      crv == "Ed25519",
      let x,
      let xData = Base64URL.decode(x),
      xData.count == 32
    else {
      return nil
    }

    return try? Curve25519.Signing.PublicKey(rawRepresentation: xData)
  }
}
