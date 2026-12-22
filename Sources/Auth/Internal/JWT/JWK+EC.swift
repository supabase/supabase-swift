import Crypto
import Foundation

extension JWK {
  var p256PublicKey: P256.Signing.PublicKey? {
    ecPublicKeyX963(crv: "P-256", coordinateLength: 32)
      .flatMap { try? P256.Signing.PublicKey(x963Representation: $0) }
  }

  var p384PublicKey: P384.Signing.PublicKey? {
    ecPublicKeyX963(crv: "P-384", coordinateLength: 48)
      .flatMap { try? P384.Signing.PublicKey(x963Representation: $0) }
  }

  var p521PublicKey: P521.Signing.PublicKey? {
    ecPublicKeyX963(crv: "P-521", coordinateLength: 66)
      .flatMap { try? P521.Signing.PublicKey(x963Representation: $0) }
  }

  /// The uncompressed point `0x04 || x || y`, when the key is on `crv` and both coordinates have the curve's length.
  private func ecPublicKeyX963(crv expectedCurve: String, coordinateLength: Int) -> Data? {
    guard kty == "EC",
      crv == expectedCurve,
      let x,
      let xData = Base64URL.decode(x),
      let y,
      let yData = Base64URL.decode(y),
      xData.count == coordinateLength,
      yData.count == coordinateLength
    else {
      return nil
    }

    return Data([0x04]) + xData + yData
  }
}
