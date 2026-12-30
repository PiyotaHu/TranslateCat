import Foundation

/// Zero-latency DSP voice cleaner matching Android `AudioDenoiser.kt`:
/// 80 Hz 2nd-order Butterworth HPF + gentle adaptive noise gate (-9 dB) + soft limiter.
final class AudioDenoiser {
    private let b0, b1, b2, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    private var noiseFloor = 0.008
    private var currentGain = 1.0
    private var hangFrames = 0

    init(sampleRate: Double = 16_000, cutoffHz: Double = 80.0) {
        let omega = 2.0 * Double.pi * cutoffHz / sampleRate
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / (2.0 * (1.0 / sqrt(2.0)))
        let a0 = 1.0 + alpha
        b0 = ((1.0 + cosW) / 2.0) / a0
        b1 = (-(1.0 + cosW)) / a0
        b2 = ((1.0 + cosW) / 2.0) / a0
        a1 = (-2.0 * cosW) / a0
        a2 = (1.0 - alpha) / a0
    }

    func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
        noiseFloor = 0.008
        currentGain = 1.0
        hangFrames = 0
    }

    /// Processes Int16 little-endian mono PCM in-place, returning normalized RMS [0, 1].
    func process(samples: inout [Int16], enabled: Bool) -> Float {
        guard !samples.isEmpty else { return 0 }
        let n = samples.count
        var buf = [Double](repeating: 0, count: n)
        var sumSq = 0.0

        for i in 0..<n {
            let raw = Double(samples[i]) / 32768.0
            let s = enabled ? highPass(raw) : raw
            buf[i] = s
            sumSq += s * s
        }

        let rms = sqrt(sumSq / Double(n))
        guard enabled else {
            return Float(min(1.0, rms * 4.5))
        }

        if rms < noiseFloor {
            noiseFloor = noiseFloor * 0.78 + rms * 0.22
        } else if rms < noiseFloor * 2.2 {
            noiseFloor = noiseFloor * 0.992 + rms * 0.008
        }
        noiseFloor = min(0.09, max(0.002, noiseFloor))

        let openTh = noiseFloor * 1.45
        let closeTh = noiseFloor * 1.15
        let targetGain: Double
        if rms >= openTh {
            hangFrames = 5
            targetGain = 1.0
        } else if hangFrames > 0 {
            hangFrames -= 1
            targetGain = 1.0
        } else if rms <= closeTh {
            targetGain = 0.35
        } else {
            let t = (rms - closeTh) / (openTh - closeTh)
            targetGain = 0.35 + 0.65 * t
        }

        let startGain = currentGain
        let coeff = targetGain > currentGain ? 0.45 : 0.18
        currentGain += (targetGain - currentGain) * coeff
        let endGain = currentGain

        var postSq = 0.0
        for i in 0..<n {
            let g = startGain + (endGain - startGain) * (Double(i) / Double(n))
            var out = buf[i] * g
            let mag = abs(out)
            if mag > 0.85 {
                let sign = out >= 0 ? 1.0 : -1.0
                out = sign * (0.85 + 0.15 * ((mag - 0.85) / (mag - 0.85 + 0.25)))
            }
            postSq += out * out
            samples[i] = Int16(max(-32768.0, min(32767.0, out * 32767.0)))
        }
        return Float(min(1.0, sqrt(postSq / Double(n)) * 4.8))
    }

    private func highPass(_ x0: Double) -> Double {
        let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x0; y2 = y1; y1 = y0
        return y0
    }
}
