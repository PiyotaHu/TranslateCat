use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use muxiva_types::{FrameId, SequenceId};
use serde::{Deserialize, Serialize};

/// Translation direction inside the Muxiva Graph v1 pipeline.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Direction {
    /// Other person speaks DE/EN -> Chinese subtitle (optional Chinese TTS, default OFF).
    ThemToMe,
    /// User speaks Chinese -> German or English subtitle + voice playback.
    MeToThem,
}

/// Output language selected for `Direction::MeToThem`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TargetLang {
    De,
    En,
}

/// Decision returned by `TranslatorEngine::gate_mic_chunk`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MicGateDecision {
    ForwardThemToMe,
    ForwardMeToThem,
    SuppressEcho,
}

/// Structured state snapshot exchanged over C ABI / JNI as JSON.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct GateResult {
    pub decision: MicGateDecision,
    pub generation: u64,
    pub sequence: u64,
    pub frame_id: String,
}

/// Core stateful orchestrator backing Muxiva Graph v1 nodes (`audio-gate` & `turn-fence`).
///
/// Guarantees:
/// - Generation fencing so late/stale partials never overwrite a newer turn.
/// - Half-duplex echo guard (suppresses mic uplink while speaking foreign audio + tail window).
/// - Deterministic playback routing (inbound Chinese audio is suppressed unless opted in).
pub struct TranslatorEngine {
    active_direction: Direction,
    target_lang: TargetLang,
    play_inbound_zh_audio: bool,
    outbound_speaking: bool,
    guard_until: Option<Instant>,
    half_duplex_guard: Duration,
    generation: AtomicU64,
    sequence: AtomicU64,
    next_frame_id: AtomicU64,
    graph_json_validated: bool,
}

impl TranslatorEngine {
    pub fn new(graph_json: &str, half_duplex_guard_ms: u64) -> Result<Self, String> {
        let doc: muxiva_graph_json::GraphDocument = serde_json::from_str(graph_json)
            .map_err(|e| format!("invalid Muxiva Graph v1 JSON: {e}"))?;
        if doc.version != "muxiva.graph/v1" {
            return Err(format!("unsupported graph version: {}", doc.version));
        }
        Ok(Self {
            active_direction: Direction::ThemToMe,
            target_lang: TargetLang::De,
            play_inbound_zh_audio: false,
            outbound_speaking: false,
            guard_until: None,
            half_duplex_guard: Duration::from_millis(half_duplex_guard_ms.clamp(50, 1500)),
            generation: AtomicU64::new(1),
            sequence: AtomicU64::new(0),
            next_frame_id: AtomicU64::new(1),
            graph_json_validated: true,
        })
    }

    pub fn is_graph_validated(&self) -> bool {
        self.graph_json_validated
    }

    pub fn current_generation(&self) -> u64 {
        self.generation.load(Ordering::SeqCst)
    }

    pub fn set_direction(&mut self, direction: Direction) -> u64 {
        if self.active_direction != direction {
            self.active_direction = direction;
            return self.bump_generation();
        }
        self.current_generation()
    }

    pub fn set_target_lang(&mut self, lang: TargetLang) {
        self.target_lang = lang;
    }

    pub fn set_play_inbound_zh_audio(&mut self, enabled: bool) {
        self.play_inbound_zh_audio = enabled;
    }

    pub fn should_play_audio(&self, direction: Direction) -> bool {
        match direction {
            Direction::ThemToMe => self.play_inbound_zh_audio,
            Direction::MeToThem => true,
        }
    }

    /// Barge-in / turn cancel: increments generation so all in-flight stale frames are dropped.
    pub fn bump_generation(&mut self) -> u64 {
        self.generation.fetch_add(1, Ordering::SeqCst) + 1
    }

    pub fn set_outbound_speaking(&mut self, speaking: bool) {
        self.outbound_speaking = speaking;
        if !speaking {
            self.guard_until = Some(Instant::now() + self.half_duplex_guard);
        }
    }

    pub fn gate_mic_chunk(&self) -> GateResult {
        let now = Instant::now();
        let in_guard = self.guard_until.map(|t| now < t).unwrap_or(false);
        let decision = if self.outbound_speaking || in_guard {
            MicGateDecision::SuppressEcho
        } else {
            match self.active_direction {
                Direction::ThemToMe => MicGateDecision::ForwardThemToMe,
                Direction::MeToThem => MicGateDecision::ForwardMeToThem,
            }
        };
        let raw_id = self.next_frame_id.fetch_add(1, Ordering::Relaxed);
        let frame_id = FrameId::new(format!("frame-{raw_id}"))
            .map(|id| id.as_str().to_owned())
            .unwrap_or_else(|_| format!("frame-{raw_id}"));
        let sequence = SequenceId::new(self.sequence.fetch_add(1, Ordering::Relaxed)).get();
        GateResult {
            decision,
            generation: self.current_generation(),
            sequence,
            frame_id,
        }
    }

    /// Returns true if an incoming subtitle/audio frame belongs to the active generation.
    pub fn accept_generation(&self, frame_generation: u64) -> bool {
        frame_generation == self.current_generation()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const GRAPH_JSON: &str = include_str!("../../graphs/de-zh-translator.v1.json");

    #[test]
    fn validates_graph_and_enforces_defaults() {
        let engine = TranslatorEngine::new(GRAPH_JSON, 250).expect("valid graph");
        assert!(engine.is_graph_validated());
        assert!(!engine.should_play_audio(Direction::ThemToMe));
        assert!(engine.should_play_audio(Direction::MeToThem));
    }

    #[test]
    fn suppresses_echo_during_and_after_outbound_speech() {
        let mut engine = TranslatorEngine::new(GRAPH_JSON, 120).expect("valid graph");
        assert_eq!(engine.gate_mic_chunk().decision, MicGateDecision::ForwardThemToMe);
        engine.set_outbound_speaking(true);
        assert_eq!(engine.gate_mic_chunk().decision, MicGateDecision::SuppressEcho);
        engine.set_outbound_speaking(false);
        assert_eq!(engine.gate_mic_chunk().decision, MicGateDecision::SuppressEcho);
    }

    #[test]
    fn generation_fence_drops_stale_frames() {
        let mut engine = TranslatorEngine::new(GRAPH_JSON, 250).expect("valid graph");
        let g1 = engine.current_generation();
        assert!(engine.accept_generation(g1));
        let g2 = engine.set_direction(Direction::MeToThem);
        assert!(g2 > g1);
        assert!(!engine.accept_generation(g1));
        assert!(engine.accept_generation(g2));
    }
}
