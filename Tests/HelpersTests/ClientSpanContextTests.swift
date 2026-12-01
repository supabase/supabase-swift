import Testing

@testable import Helpers

@Suite
struct ClientSpanContextTests {
  @Test
  func traceParentJoinsTheVersionIDsAndFlags() {
    #expect(
      ClientSpanContext.traceParent(
        traceId: "4bf92f3577b34da6a3ce929d0e0e4736", spanId: "00f067aa0ba902b7",
        traceFlags: "01")
        == "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01")
  }

  @Test
  func traceParentIsSetOnlyInsideItsTask() async {
    #expect(ClientSpanContext.traceParent == nil)
    await ClientSpanContext.$traceParent.withValue("00-a-b-01") {
      #expect(ClientSpanContext.traceParent == "00-a-b-01")
    }
    #expect(ClientSpanContext.traceParent == nil)
  }
}
