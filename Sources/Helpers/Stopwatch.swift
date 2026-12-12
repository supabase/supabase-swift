/// Reads the time since this call on `clock`. A generic function opens the existential, so
/// two instants of the same concrete clock can be subtracted.
package func stopwatch(on clock: some Clock<Duration>) -> @Sendable () -> Duration {
  let start = clock.now
  return { start.duration(to: clock.now) }
}
