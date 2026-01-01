import Foundation

/// Envuelve un `AudioSource` y retrasa su apertura `delayMs` (solo para el control negativo de 1.5: «apertura tardía del micrófono
/// de 300 ms»). El audio que suena durante el retraso se pierde, como pasaría con un micrófono lento.
public final class DelayedAudioSource: AudioSource {
    private let inner: AudioSource
    private let delay: TimeInterval
    public var sampleRate: Double { inner.sampleRate }
    public init(_ inner: AudioSource, delayMs: Int) { self.inner = inner; delay = Double(delayMs) / 1000 }
    public func start() throws { Thread.sleep(forTimeInterval: delay); try inner.start() }
    public func stop() { inner.stop() }
    public func nextChunk() -> [Float]? { inner.nextChunk() }
}
