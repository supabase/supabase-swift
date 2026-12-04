import Crypto
import Foundation
import Testing
import CryptoExtras

@testable import Auth
@testable import Helpers

struct ES256TestSigner {
  let privateKey = P256.Signing.PrivateKey()

  var jwk: JWK {
    let coordinates = privateKey.publicKey.x963Representation.dropFirst()
    return JWK(
      kty: "EC",
      keyOps: ["verify"],
      alg: "ES256",
      kid: "es256-test-kid",
      n: nil,
      e: nil,
      crv: "P-256",
      x: Base64URL.encode(coordinates.prefix(32)),
      y: Base64URL.encode(coordinates.suffix(32)),
      k: nil
    )
  }

  func sign(header: String, payload: String) throws -> String {
    let headerB64 = Base64URL.encode(Data(header.utf8))
    let payloadB64 = Base64URL.encode(Data(payload.utf8))
    let signature = try privateKey.signature(for: Data("\(headerB64).\(payloadB64)".utf8))
    return "\(headerB64).\(payloadB64).\(Base64URL.encode(signature.rawRepresentation))"
  }
}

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

  func jwk(alg: String?, crv: String?) -> JWK {
    let coordinates = publicKeyX963.dropFirst()
    return JWK(
      kty: "EC",
      keyOps: ["verify"],
      alg: alg,
      kid: "ec-test-kid",
      crv: crv,
      x: Base64URL.encode(coordinates.prefix(curve.coordinateLength)),
      y: Base64URL.encode(coordinates.suffix(curve.coordinateLength))
    )
  }

  func sign(payload: String) throws -> String {
    let headerB64 = Base64URL.encode(Data(header.utf8))
    let payloadB64 = Base64URL.encode(Data(payload.utf8))
    let signature = try signRaw(Data("\(headerB64).\(payloadB64)".utf8))
    return "\(headerB64).\(payloadB64).\(Base64URL.encode(signature))"
  }
}

struct Ed25519TestSigner {
  let privateKey = Curve25519.Signing.PrivateKey()

  var jwk: JWK {
    JWK(
      kty: "OKP",
      keyOps: ["verify"],
      alg: "EdDSA",
      kid: "eddsa-test-kid",
      crv: "Ed25519",
      x: Base64URL.encode(privateKey.publicKey.rawRepresentation)
    )
  }

  func sign(header: String, payload: String) throws -> String {
    let headerB64 = Base64URL.encode(Data(header.utf8))
    let payloadB64 = Base64URL.encode(Data(payload.utf8))
    let signature = try privateKey.signature(for: Data("\(headerB64).\(payloadB64)".utf8))
    return "\(headerB64).\(payloadB64).\(Base64URL.encode(signature))"
  }
}

@Suite
struct JWTVerifierTests {
  private let header = #"{"alg":"ES256","kid":"es256-test-kid","typ":"JWT"}"#
  private let payload = #"{"sub":"1234567890","role":"authenticated"}"#
  private let rs256Header = ["alg": "RS256", "kid": "rs256-test-kid", "typ": "JWT"]
  private let rs256Payload = ["sub": "1234567890", "role": "authenticated"]

  @Test
  func rs256ValidSignatureVerifies() throws {
    let signer = RS256TestSigner()
    let jwt = signer.sign(
      header: ["alg": "RS256", "kid": "rs256-test-kid", "typ": "JWT"],
      payload: ["sub": "1234567890", "role": "authenticated"]
    )
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == true)
  }

  @Test
  func rs256TamperedPayloadFails() throws {
    let signer = RS256TestSigner()
    let jwt = signer.sign(
      header: ["alg": "RS256", "kid": "rs256-test-kid", "typ": "JWT"],
      payload: ["sub": "1234567890", "role": "authenticated"]
    )
    let parts = jwt.split(separator: ".")
    let payloadJSON = try #require(
      Base64URL.decode(String(parts[1])).map { String(decoding: $0, as: UTF8.self) })
    let tamperedPayload = Base64URL.encode(
      Data(payloadJSON.replacingOccurrences(of: "1234567890", with: "1234567891").utf8))
    let decoded = try #require(JWT.decode("\(parts[0]).\(tamperedPayload).\(parts[2])"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func rs256SignatureFromAnotherKeyFails() throws {
    let jwt = RS256TestSigner().sign(header: rs256Header, payload: rs256Payload)
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: RS256TestSigner().jwk) == false)
  }

  @Test
  func rs256TruncatedSignatureFails() throws {
    let signer = RS256TestSigner()
    let parts = signer.sign(header: rs256Header, payload: rs256Payload).split(separator: ".")
    let signature = try #require(Base64URL.decode(String(parts[2])))
    let truncated = Base64URL.encode(signature.dropLast())
    let decoded = try #require(JWT.decode("\(parts[0]).\(parts[1]).\(truncated)"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func rs256WrongLengthSignatureFails() throws {
    let signer = RS256TestSigner()
    let parts = signer.sign(header: rs256Header, payload: rs256Payload).split(separator: ".")
    let shortSignature = Base64URL.encode(Data([0x00, 0x01, 0x02, 0x03]))
    let decoded = try #require(JWT.decode("\(parts[0]).\(parts[1]).\(shortSignature)"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test(
    arguments: [
      (n: nil, e: "valid"),
      (n: "valid", e: nil),
      (n: "!!!", e: "valid"),
      (n: "valid", e: "!!!"),
    ] as [(n: String?, e: String?)])
  func rs256MissingOrInvalidKeyPartsFailClosed(n: String?, e: String?) throws {
    let signer = RS256TestSigner()
    let base = signer.jwk
    let jwk = JWK(
      kty: base.kty,
      keyOps: base.keyOps,
      alg: base.alg,
      kid: base.kid,
      n: n == "valid" ? base.n : n,
      e: e == "valid" ? base.e : e,
      crv: nil,
      x: nil,
      y: nil,
      k: nil
    )
    let decoded = try #require(
      JWT.decode(signer.sign(header: rs256Header, payload: rs256Payload)))

    #expect(jwk.rsaPublicKey == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == false)
  }

  @Test
  func rs256KeyUnder2048BitsFailsClosed() throws {
    let signer = RS256TestSigner(keySize: _RSA.Signing.KeySize(bitCount: 1024))
    let decoded = try #require(
      JWT.decode(signer.sign(header: rs256Header, payload: rs256Payload)))

    #expect(signer.jwk.rsaPublicKey == nil)
    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func rs256KeyUnder2048BitsPaddedTo256BytesFailsClosed() throws {
    let signer = RS256TestSigner(keySize: _RSA.Signing.KeySize(bitCount: 1024))
    let jwk = signer.jwk.withModulusPrefixedByZeroBytes(128)
    let decoded = try #require(
      JWT.decode(signer.sign(header: rs256Header, payload: rs256Payload)))

    #expect(jwk.rsaPublicKey == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == false)
  }

  @Test
  func rs256AllZeroModulusFailsClosed() {
    let jwk = JWK(
      kty: "RSA",
      alg: "RS256",
      kid: "kid",
      n: Base64URL.encode(Data(repeating: 0x00, count: 256)),
      e: "AQAB"
    )

    #expect(jwk.rsaPublicKey == nil)
  }

  @Test
  func rs256ModulusWithLeadingZeroByteVerifies() throws {
    let signer = RS256TestSigner()
    let jwk = signer.jwk.withModulusPrefixedByZeroBytes(1)
    let decoded = try #require(
      JWT.decode(signer.sign(header: rs256Header, payload: rs256Payload)))

    #expect(JWTVerifier.verify(decoded, with: jwk) == true)
  }

  @Test
  func es256ValidSignatureVerifies() throws {
    let signer = ES256TestSigner()
    let jwt = try signer.sign(header: header, payload: payload)
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == true)
  }

  @Test
  func es256TamperedFails() throws {
    let signer = ES256TestSigner()
    let jwt = try signer.sign(header: header, payload: payload)
    let parts = jwt.split(separator: ".")
    let tamperedPayload = Base64URL.encode(Data(#"{"sub":"attacker","role":"service_role"}"#.utf8))
    let decoded = try #require(JWT.decode("\(parts[0]).\(tamperedPayload).\(parts[2])"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func es256SignatureFromAnotherKeyFails() throws {
    let signer = ES256TestSigner()
    let otherSigner = ES256TestSigner()
    let jwt = try signer.sign(header: header, payload: payload)
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: otherSigner.jwk) == false)
  }

  @Test
  func es256MalformedSignatureFails() throws {
    let signer = ES256TestSigner()
    let jwt = try signer.sign(header: header, payload: payload)
    let parts = jwt.split(separator: ".")
    let decoded = try #require(
      JWT.decode("\(parts[0]).\(parts[1]).\(Base64URL.encode(Data([0x00, 0x01, 0x02, 0x03])))")
    )

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func algorithmBoundFromJWKNotHeader() throws {
    let signer = ES256TestSigner()
    let jwt = try signer.sign(
      header: #"{"alg":"RS256","kid":"es256-test-kid","typ":"JWT"}"#,
      payload: payload
    )
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == true)

    let es256Decoded = try #require(JWT.decode(try signer.sign(header: header, payload: payload)))

    #expect(JWTVerifier.verify(es256Decoded, with: RS256TestSigner().jwk) == false)
  }

  @Test
  func algorithmInferredWhenJWKHasNoAlg() {
    let ecJWK = JWK(
      kty: "EC",
      keyOps: nil,
      alg: nil,
      kid: "kid",
      n: nil,
      e: nil,
      crv: "P-256",
      x: "AQAB",
      y: "AQAB",
      k: nil
    )
    let rsaJWK = JWK(
      kty: "RSA",
      keyOps: nil,
      alg: nil,
      kid: "kid",
      n: "AQAB",
      e: "AQAB",
      crv: nil,
      x: nil,
      y: nil,
      k: nil
    )

    #expect(JWTVerifier.algorithm(for: ecJWK) == .es256)
    #expect(JWTVerifier.algorithm(for: rsaJWK) == .rs256)
  }

  @Test
  func unsupportedAlgReturnsNil() throws {
    let signer = ES256TestSigner()
    let base = signer.jwk
    let jwk = JWK(
      kty: base.kty,
      keyOps: base.keyOps,
      alg: "ES512",
      kid: base.kid,
      n: nil,
      e: nil,
      crv: base.crv,
      x: base.x,
      y: base.y,
      k: nil
    )
    let decoded = try #require(JWT.decode(try signer.sign(header: header, payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk) == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == nil)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecValidSignatureVerifies(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTVerifier.algorithm(for: signer.jwk)?.rawValue == curve.alg)
    #expect(decoded.signature.count == curve.coordinateLength * 2)
    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == true)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecBindsKeyWithoutAlgByCurve(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let jwk = signer.jwk(alg: nil, crv: curve.crv)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk)?.rawValue == curve.alg)
    #expect(JWTVerifier.verify(decoded, with: jwk) == true)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecTamperedPayloadFails(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let parts = try signer.sign(payload: payload).split(separator: ".")
    let tamperedPayload = Base64URL.encode(Data(#"{"sub":"attacker","role":"service_role"}"#.utf8))
    let decoded = try #require(JWT.decode("\(parts[0]).\(tamperedPayload).\(parts[2])"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecSignatureFromAnotherKeyFails(curve: ECTestSigner.Curve) throws {
    let decoded = try #require(JWT.decode(try ECTestSigner(curve).sign(payload: payload)))

    #expect(JWTVerifier.verify(decoded, with: ECTestSigner(curve).jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecWrongLengthSignatureFails(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    let parts = try signer.sign(payload: payload).split(separator: ".")
    let signature = try #require(Base64URL.decode(String(parts[2])))
    let truncated = Base64URL.encode(signature.dropLast())
    let decoded = try #require(JWT.decode("\(parts[0]).\(parts[1]).\(truncated)"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func es256SignatureDoesNotVerifyAgainstP384Key() throws {
    let decoded = try #require(
      JWT.decode(try ES256TestSigner().sign(header: header, payload: payload)))

    #expect(JWTVerifier.verify(decoded, with: ECTestSigner(.p384).jwk) == false)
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
  func ecAlgCurveMismatchTakesFallback(curve: ECTestSigner.Curve, alg: String?, crv: String?)
    throws
  {
    let signer = ECTestSigner(curve)
    let jwk = signer.jwk(alg: alg, crv: crv)
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk) == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == nil)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecWrongLengthCoordinatesFailClosed(curve: ECTestSigner.Curve) throws {
    let signer = ECTestSigner(curve)
    var jwk = signer.jwk
    jwk.y = Base64URL.encode(Data(repeating: 0x01, count: curve.coordinateLength - 1))
    let decoded = try #require(JWT.decode(try signer.sign(payload: payload)))

    #expect(JWTVerifier.verify(decoded, with: jwk) == false)
  }

  @Test(arguments: ECTestSigner.Curve.allCases)
  func ecOffCurvePointFailsClosed(curve: ECTestSigner.Curve) throws {
    let zeros = Base64URL.encode(Data(repeating: 0x00, count: curve.coordinateLength))
    let jwk = JWK(kty: "EC", alg: curve.alg, kid: "kid", crv: curve.crv, x: zeros, y: zeros)
    let decoded = try #require(JWT.decode(try ECTestSigner(curve).sign(payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk)?.rawValue == curve.alg)
    #expect(curve == .p384 ? jwk.p384PublicKey == nil : jwk.p521PublicKey == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == false)
  }

  @Test
  func ecPublicKeysAreBoundToTheirCurve() {
    let p384 = ECTestSigner(.p384)
    let p521 = ECTestSigner(.p521)

    #expect(p384.jwk.p384PublicKey != nil)
    #expect(p384.jwk.p521PublicKey == nil)
    #expect(p384.jwk.p256PublicKey == nil)
    #expect(p521.jwk.p521PublicKey != nil)
    #expect(p521.jwk.p384PublicKey == nil)
  }

  @Test
  func algorithmRawValue() {
    #expect(JWTVerifier.Algorithm(rawValue: "ES256") == .es256)
    #expect(JWTVerifier.Algorithm(rawValue: "ES384") == .es384)
    #expect(JWTVerifier.Algorithm(rawValue: "ES512") == .es512)
    #expect(JWTVerifier.Algorithm(rawValue: "RS256") == .rs256)
  }

  @Test
  func p256PublicKeyFromJWK() {
    let signer = ES256TestSigner()

    let publicKey = signer.jwk.p256PublicKey

    #expect(publicKey?.rawRepresentation == signer.privateKey.publicKey.rawRepresentation)
  }

  @Test
  func p256PublicKeyRejectsNonECKey() {
    let jwk = JWK(
      kty: "RSA",
      keyOps: nil,
      alg: "ES256",
      kid: "kid",
      n: "AQAB",
      e: "AQAB",
      crv: "P-256",
      x: "AQAB",
      y: "AQAB",
      k: nil
    )

    #expect(jwk.p256PublicKey == nil)
  }

  @Test
  func p256PublicKeyRejectsOtherCurves() {
    let signer = ES256TestSigner()
    let base = signer.jwk
    let jwk = JWK(
      kty: base.kty,
      keyOps: base.keyOps,
      alg: "ES384",
      kid: base.kid,
      n: nil,
      e: nil,
      crv: "P-384",
      x: base.x,
      y: base.y,
      k: nil
    )

    #expect(jwk.p256PublicKey == nil)
  }

  @Test
  func p256PublicKeyRejectsWrongLengthCoordinates() {
    let signer = ES256TestSigner()
    let base = signer.jwk
    let jwk = JWK(
      kty: base.kty,
      keyOps: base.keyOps,
      alg: base.alg,
      kid: base.kid,
      n: nil,
      e: nil,
      crv: base.crv,
      x: base.x,
      y: Base64URL.encode(Data(repeating: 0x01, count: 31)),
      k: nil
    )

    #expect(jwk.p256PublicKey == nil)
  }

  @Test
  func p256PublicKeyRejectsOffCurvePoint() {
    let jwk = JWK(
      kty: "EC",
      keyOps: nil,
      alg: "ES256",
      kid: "kid",
      n: nil,
      e: nil,
      crv: "P-256",
      x: Base64URL.encode(Data(repeating: 0x00, count: 32)),
      y: Base64URL.encode(Data(repeating: 0x00, count: 32)),
      k: nil
    )

    #expect(jwk.p256PublicKey == nil)
  }

  private let eddsaHeader = #"{"alg":"EdDSA","kid":"eddsa-test-kid","typ":"JWT"}"#

  private func eddsaJWK(from base: JWK, alg: String?, crv: String?) -> JWK {
    JWK(kty: base.kty, keyOps: base.keyOps, alg: alg, kid: base.kid, crv: crv, x: base.x)
  }

  @Test
  func eddsaValidSignatureVerifies() throws {
    let signer = Ed25519TestSigner()
    let decoded = try #require(JWT.decode(try signer.sign(header: eddsaHeader, payload: payload)))

    #expect(JWTVerifier.algorithm(for: signer.jwk) == .eddsa)
    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == true)
  }

  @Test
  func eddsaTamperedPayloadFails() throws {
    let signer = Ed25519TestSigner()
    let parts = try signer.sign(header: eddsaHeader, payload: payload).split(separator: ".")
    let tamperedPayload = Base64URL.encode(Data(#"{"sub":"attacker","role":"service_role"}"#.utf8))
    let decoded = try #require(JWT.decode("\(parts[0]).\(tamperedPayload).\(parts[2])"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test
  func eddsaSignatureFromAnotherKeyFails() throws {
    let jwt = try Ed25519TestSigner().sign(header: eddsaHeader, payload: payload)
    let decoded = try #require(JWT.decode(jwt))

    #expect(JWTVerifier.verify(decoded, with: Ed25519TestSigner().jwk) == false)
  }

  @Test
  func eddsaWrongLengthSignatureFails() throws {
    let signer = Ed25519TestSigner()
    let parts = try signer.sign(header: eddsaHeader, payload: payload).split(separator: ".")
    let shortSignature = Base64URL.encode(Data([0x00, 0x01, 0x02, 0x03]))
    let decoded = try #require(JWT.decode("\(parts[0]).\(parts[1]).\(shortSignature)"))

    #expect(JWTVerifier.verify(decoded, with: signer.jwk) == false)
  }

  @Test(arguments: ["EdDSA", "Ed25519", nil] as [String?])
  func eddsaBindsEd25519KeyByAlgOrInference(alg: String?) throws {
    let signer = Ed25519TestSigner()
    let jwk = eddsaJWK(from: signer.jwk, alg: alg, crv: "Ed25519")
    let decoded = try #require(JWT.decode(try signer.sign(header: eddsaHeader, payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk) == .eddsa)
    #expect(JWTVerifier.verify(decoded, with: jwk) == true)
  }

  @Test(
    arguments: [
      (alg: "EdDSA", crv: "Ed448"),
      (alg: "Ed448", crv: "Ed448"),
      (alg: nil, crv: "Ed448"),
      (alg: "Ed448", crv: "Ed25519"),
      (alg: "Ed25519", crv: "Ed448"),
      (alg: "EdDSA", crv: nil),
      (alg: "EdDSA", crv: "X25519"),
    ] as [(alg: String?, crv: String?)])
  func eddsaUnboundKeyTakesFallback(alg: String?, crv: String?) throws {
    let signer = Ed25519TestSigner()
    let jwk = eddsaJWK(from: signer.jwk, alg: alg, crv: crv)
    let decoded = try #require(JWT.decode(try signer.sign(header: eddsaHeader, payload: payload)))

    #expect(JWTVerifier.algorithm(for: jwk) == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == nil)
  }

  @Test(
    arguments: [
      (kty: "RSA", alg: "ES256", crv: nil),
      (kty: "EC", alg: "RS256", crv: "P-256"),
      (kty: "EC", alg: "ES256", crv: "P-384"),
    ] as [(kty: String, alg: String, crv: String?)])
  func algThatDisagreesWithKeyTypeIsNotBound(kty: String, alg: String, crv: String?) {
    let jwk = JWK(kty: kty, alg: alg, kid: "kid", crv: crv)

    #expect(JWTVerifier.algorithm(for: jwk) == nil)
  }

  @Test
  func eddsaAlgOnNonOKPKeyIsNotBound() {
    let jwk = JWK(kty: "EC", alg: "EdDSA", kid: "kid", crv: "Ed25519", x: "AQAB")

    #expect(JWTVerifier.algorithm(for: jwk) == nil)
  }

  @Test(arguments: [nil, "!!!", Base64URL.encode(Data(repeating: 0x01, count: 31))] as [String?])
  func eddsaMissingOrInvalidPublicKeyFailsClosed(x: String?) throws {
    let signer = Ed25519TestSigner()
    let jwk = JWK(kty: "OKP", alg: "EdDSA", kid: "eddsa-test-kid", crv: "Ed25519", x: x)
    let decoded = try #require(JWT.decode(try signer.sign(header: eddsaHeader, payload: payload)))

    #expect(jwk.ed25519PublicKey == nil)
    #expect(JWTVerifier.verify(decoded, with: jwk) == false)
  }
}
