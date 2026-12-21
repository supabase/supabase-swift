import Crypto
import Foundation
import Testing

@testable import Auth
@testable import Helpers

struct ECTestSigner {
  enum Curve: CaseIterable, CustomStringConvertible {
    case p384, p521

    var alg: String { self == .p384 ? "ES384" : "ES512" }
    var crv: String { self == .p384 ? "P-384" : "P-521" }
    var coordinateLength: Int { self == .p384 ? 48 : 66 }
    var description: String { alg }
  }

  let curve: Curve
  private let publicKeyX963: Data
  private let signRaw: (Data) throws -> Data

  init(_ curve: Curve) {
    self.curve = curve
    switch curve {
    case .p384:
      let key = P384.Signing.PrivateKey()
      publicKeyX963 = key.publicKey.x963Representation
      signRaw = { try key.signature(for: $0).rawRepresentation }
    case .p521:
      let key = P521.Signing.PrivateKey()
      publicKeyX963 = key.publicKey.x963Representation
      signRaw = { try key.signature(for: $0).rawRepresentation }
    }
  }

  var header: String {
    #"{"alg":"\#(curve.alg)","kid":"ec-test-kid","typ":"JWT"}"#
  }

  var jwk: JWK { jwk(alg: curve.alg, crv: curve.crv) }

  func jwk(alg: String?, crv: String?, y: String? = nil) -> JWK {
    let coordinates = publicKeyX963.dropFirst()
    return .ec(
      alg: alg,
      crv: crv,
      x: Base64URL.encode(coordinates.prefix(curve.coordinateLength)),
      y: y ?? Base64URL.encode(coordinates.suffix(curve.coordinateLength))
    )
  }

  func sign(payload: String) throws -> String {
    let headerB64 = Base64URL.encode(Data(header.utf8))
    let payloadB64 = Base64URL.encode(Data(payload.utf8))
    let signature = try signRaw(Data("\(headerB64).\(payloadB64)".utf8))
    return "\(headerB64).\(payloadB64).\(Base64URL.encode(signature))"
  }
}

extension JWK {
  fileprivate static func ec(alg: String?, crv: String?, x: String, y: String) -> JWK {
    JWK(
      kty: "EC", keyOps: ["verify"], alg: alg, kid: "ec-test-kid", n: nil, e: nil, crv: crv, x: x,
      y: y, k: nil)
  }
}

@Suite
struct JWTAlgorithmECTests {
  let payload = #"{"sub":"1234567890","role":"authenticated"}"#

  /// `nil` means that the key is not bound to an algorithm, so `getClaims` asks the server.
  private func verify(_ jwt: DecodedJWT, with jwk: JWK) -> Bool? {
    JWTAlgorithm(jwk: jwk)?.verify(jwt: jwt, jwk: jwk)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func validSignatureVerifies(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTAlgorithm(jwk: signer.jwk)?.rawValue == curve.alg)
    #expect(decoded.signature.count == curve.coordinateLength * 2)
    #expect(verify(decoded, with: signer.jwk) == true)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func bindsKeyWithoutAlgByCurve(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let jwk = signer.jwk(alg: nil, crv: curve.crv)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTAlgorithm(jwk: jwk)?.rawValue == curve.alg)
    #expect(verify(decoded, with: jwk) == true)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func tamperedPayloadFails(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let parts = try signer.sign(payload: payload).split(separator: ".")
    let tamperedPayload = Base64URL.encode(Data(#"{"sub":"attacker","role":"service_role"}"#.utf8))
    let decoded = try #require(JWT.decode("\(parts[0]).\(tamperedPayload).\(parts[2])"))

    #expect(verify(decoded, with: signer.jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func signatureFromAnotherKeyFails(curve: ECTestSigner.Curve) throws {
    let decoded = try #require(JWT.decode(try ECTestSigner(curve).sign(payload: payload)))

    #expect(verify(decoded, with: ECTestSigner(curve).jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func wrongLengthSignatureFails(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let parts = try signer.sign(payload: payload).split(separator: ".")
    let signature = try #require(Base64URL.decode(String(parts[2])))
    let truncated = Base64URL.encode(signature.dropLast())
    let decoded = try #require(JWT.decode("\(parts[0]).\(parts[1]).\(truncated)"))

    #expect(verify(decoded, with: signer.jwk) == false)
  }

  @Test(
    arguments: [
      (curve: .p384, alg: "ES512", crv: "P-384"),
      (curve: .p384, alg: "ES256", crv: "P-384"),
      (curve: .p384, alg: "ES384", crv: "P-521"),
      (curve: .p521, alg: "ES384", crv: "P-521"),
      (curve: .p521, alg: "ES512", crv: "P-512"),
      (curve: .p521, alg: "ES512", crv: nil),
    ] as [(curve: ECTestSigner.Curve, alg: String?, crv: String?)])
  func algCurveMismatchTakesFallback(curve: ECTestSigner.Curve, alg: String?, crv: String?) {
    #expect(JWTAlgorithm(jwk: ECTestSigner(curve).jwk(alg: alg, crv: crv)) == nil)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func wrongLengthCoordinatesFailClosed(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let shortY = Base64URL.encode(Data(repeating: 0x01, count: curve.coordinateLength - 1))
    let jwk = signer.jwk(alg: curve.alg, crv: curve.crv, y: shortY)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(verify(decoded, with: jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func offCurvePointFailsClosed(curve: ECTestSigner.Curve) throws {
    let zeros = Base64URL.encode(Data(repeating: 0x00, count: curve.coordinateLength))
    let jwk = JWK.ec(alg: curve.alg, crv: curve.crv, x: zeros, y: zeros)
    let decoded = try #require(JWT.decode(try ECTestSigner(curve).sign(payload: payload)))

    #expect(curve == .p384 ? jwk.p384PublicKey == nil : jwk.p521PublicKey == nil)
    #expect(verify(decoded, with: jwk) == false)
  }

  @Test
  func publicKeysAreBoundToTheirCurve() {
    let p384 = ECTestSigner(.p384)
    let p521 = ECTestSigner(.p521)

    #expect(p384.jwk.p384PublicKey != nil)
    #expect(p384.jwk.p521PublicKey == nil)
    #expect(p521.jwk.p521PublicKey != nil)
    #expect(p521.jwk.p384PublicKey == nil)
  }
}
