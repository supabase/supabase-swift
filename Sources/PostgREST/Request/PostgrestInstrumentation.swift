//
//  PostgrestInstrumentation.swift
//  PostgREST
//
//  Created by Guilherme Souza on 24/11/26.
//

import Foundation
import HTTPTypes
import Helpers

#if OpenTelemetry
  import ConcurrencyExtras
  import OpenTelemetryApi
  import OpenTelemetrySdk

  /// The client span and duration metric of a PostgREST call, per the OpenTelemetry HTTP client
  /// conventions plus the `supabase.postgrest.*` attributes.
  ///
  /// Telemetry never carries a customer's data: `url.full` goes through
  /// ``PostgrestTelemetry/redactedURL(_:keepingShapingValues:)`` and the metric carries no URL.
  enum PostgrestInstrumentation {
    /// The tracer and meter providers a call records to.
    struct Providers: @unchecked Sendable {
      var tracerProvider: any TracerProvider
      var meterProvider: any MeterProvider
    }

    /// Overrides the global providers for the calls in a task, so a test can record without
    /// registering a provider for the whole process.
    @TaskLocal static var providers: Providers?

    static let scopeName = "supabase.postgrest"

    /// The bucket boundaries the HTTP semantic conventions advise for
    /// `http.client.request.duration`. The SDK's default boundaries are sized for milliseconds.
    static let durationBucketBoundaries: [Double] = [
      0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1, 2.5, 5, 7.5, 10,
    ]

    static func instrument(
      _ call: PostgrestCall,
      method: HTTPTypes.HTTPRequest.Method,
      url: URL,
      stopwatch: () -> () -> Double,
      send: () async throws -> (HTTPTypes.HTTPResponse, Data)
    ) async throws -> (HTTPTypes.HTTPResponse, Data) {
      let providers =
        providers
        ?? Providers(
          tracerProvider: OpenTelemetry.instance.tracerProvider,
          meterProvider: OpenTelemetry.instance.meterProvider)

      var attributes = call.attributes
      attributes["http.request.method"] = .string(method.rawValue)
      attributes["server.address"] = .string(url.host ?? "")
      attributes["server.port"] = .int(url.port ?? (url.scheme == "http" ? 80 : 443))

      let span = providers.tracerProvider
        .get(instrumentationName: scopeName, instrumentationVersion: version)
        .spanBuilder(spanName: "\(method.rawValue) \(url.path)")
        .setSpanKind(spanKind: .client)
        .startSpan()
      // Redacting the URL costs a parse, so a span that does not record skips it.
      if span.isRecording {
        span.setAttributes(attributes)
        span.setAttribute(
          key: "url.full",
          value: .string(
            PostgrestTelemetry.redactedURL(url, keepingShapingValues: call.operation != .rpc)))
      }

      // A span that does not record, such as the one the default no-op tracer returns, has
      // random IDs and is not sampled. Naming it in `traceparent` would turn off server-side
      // sampling, so the app's own active span, if any, is sent instead.
      let traceParent =
        span.isRecording
        ? ClientSpanContext.traceParent(
          traceId: span.context.traceId.hexString, spanId: span.context.spanId.hexString,
          traceFlags: span.context.traceFlags.hexString)
        : ClientSpanContext.traceParent

      let elapsed = stopwatch()
      let result: Result<(HTTPTypes.HTTPResponse, Data), any Error>
      do {
        result = .success(
          try await ClientSpanContext.$traceParent.withValue(traceParent) { try await send() })
      } catch {
        result = .failure(error)
      }
      let seconds = elapsed()

      var outcome: [String: AttributeValue] = [:]
      let errorType: String?
      switch result {
      case .success(let (response, _)):
        let statusCode = response.status.code
        outcome["http.response.status_code"] = .int(statusCode)
        errorType = statusCode >= 400 ? String(statusCode) : nil
      case .failure(let error):
        errorType = PostgrestTelemetry.errorType(of: error)
      }
      if let errorType {
        outcome["error.type"] = .string(errorType)
        span.status = .error(description: errorType)
      }
      span.setAttributes(outcome)
      span.end()

      var metricAttributes = attributes.merging(outcome) { $1 }
      metricAttributes["url.scheme"] = .string(url.scheme ?? "")
      var histogram = requestDuration(providers.meterProvider).histogram
      histogram.record(value: seconds, attributes: metricAttributes)
      return try result.get()
    }

    /// The `http.client.request.duration` histogram and the meter provider it was built from.
    ///
    /// The provider is held weakly, so a provider the app replaced and shut down is not kept
    /// alive. Once it is gone, the reference is `nil` and the next call builds a new histogram.
    ///
    /// It is `@unchecked Sendable` because ``durationHistogram`` reads ``meterProvider`` only
    /// under its lock, and an OpenTelemetry instrument is safe to record to from any thread.
    private final class DurationHistogram: @unchecked Sendable {
      weak var meterProvider: (any MeterProvider)?
      let histogram: any DoubleHistogram

      init(meterProvider: any MeterProvider, histogram: any DoubleHistogram) {
        self.meterProvider = meterProvider
        self.histogram = histogram
      }
    }

    /// The histogram of the last meter provider a call recorded to. The SDK keeps one storage per
    /// instrument but rebuilds the instrument on each `build()`, so a call reuses it.
    private static let durationHistogram = LockIsolated<DurationHistogram?>(nil)

    /// The `http.client.request.duration` histogram of `meterProvider`, built once per provider.
    private static func requestDuration(_ meterProvider: any MeterProvider) -> DurationHistogram {
      let meterProvider = UncheckedSendable(meterProvider)
      return durationHistogram.withValue { cached in
        if let cached, cached.meterProvider === meterProvider.value { return cached }
        let built = DurationHistogram(
          meterProvider: meterProvider.value,
          histogram: buildRequestDuration(meterProvider.value))
        cached = built
        return built
      }
    }

    /// `http.client.request.duration`, in seconds.
    ///
    /// The metrics API cannot set an instrument's unit or description
    /// (open-telemetry/opentelemetry-swift#1315), so they are set only when the app uses the
    /// official SDK, whose builder can.
    private static func buildRequestDuration(_ meterProvider: any MeterProvider)
      -> any DoubleHistogram
    {
      let builder = meterProvider.meterBuilder(name: scopeName)
        .setInstrumentationVersion(instrumentationVersion: version)
        .build()
        .histogramBuilder(name: "http.client.request.duration")
        .setExplicitBucketBoundariesAdvice(durationBucketBoundaries)
      guard let sdkBuilder = builder as? DoubleHistogramMeterBuilderSdk else {
        return builder.build()
      }
      return sdkBuilder.setUnit("s").setDescription("Duration of HTTP client requests.").build()
    }
  }

  extension PostgrestCall {
    /// The `supabase.postgrest.*` attributes, shared by the span and the measurement.
    fileprivate var attributes: [String: AttributeValue] {
      var attributes: [String: AttributeValue] = [
        "supabase.postgrest.operation": .string(operation.rawValue)
      ]
      if let table { attributes["supabase.postgrest.table"] = .string(table) }
      if let function { attributes["supabase.postgrest.function"] = .string(function) }
      return attributes
    }
  }
#endif
