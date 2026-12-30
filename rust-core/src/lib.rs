//! Android JNI & C-ABI wrapper around `TranslatorEngine` and `muxiva-graph-json`.
//! Reusable as the shared core in Phase 2 (iOS via Swift bridging header / staticlib).

pub mod state;

use std::sync::{Mutex, OnceLock};

use state::{Direction, TargetLang, TranslatorEngine};

static ENGINE: OnceLock<Mutex<TranslatorEngine>> = OnceLock::new();

fn with_engine<R>(f: impl FnOnce(&mut TranslatorEngine) -> R) -> Option<R> {
    let mutex = ENGINE.get()?;
    let mut guard = mutex.lock().unwrap_or_else(|e| e.into_inner());
    Some(f(&mut guard))
}

#[no_mangle]
pub extern "C" fn muxiva_translator_init_default(half_duplex_guard_ms: u64) -> i32 {
    let graph_json = include_str!("../../graphs/de-zh-translator.v1.json");
    match TranslatorEngine::new(graph_json, half_duplex_guard_ms) {
        Ok(engine) => {
            if let Some(existing) = ENGINE.get() {
                *existing.lock().unwrap_or_else(|e| e.into_inner()) = engine;
            } else {
                let _ = ENGINE.set(Mutex::new(engine));
            }
            0
        }
        Err(_) => -1,
    }
}

#[cfg(target_os = "android")]
mod android_jni {
    use super::*;
    use jni::objects::{JClass, JString};
    use jni::sys::{jboolean, jint, jlong, jstring, JNI_FALSE, JNI_TRUE};
    use jni::JNIEnv;

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeInit(
        mut env: JNIEnv,
        _class: JClass,
        graph_json: JString,
        half_duplex_guard_ms: jlong,
    ) -> jint {
        let json = match env.get_string(&graph_json) {
            Ok(s) => s.to_string_lossy().into_owned(),
            Err(_) => return -2,
        };
        let guard_ms = half_duplex_guard_ms.max(50) as u64;
        match TranslatorEngine::new(&json, guard_ms) {
            Ok(engine) => {
                if let Some(existing) = ENGINE.get() {
                    *existing.lock().unwrap_or_else(|e| e.into_inner()) = engine;
                } else {
                    let _ = ENGINE.set(Mutex::new(engine));
                }
                0
            }
            Err(_) => -1,
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeSetDirection(
        _env: JNIEnv,
        _class: JClass,
        is_me_to_them: jboolean,
    ) -> jlong {
        let dir = if is_me_to_them == JNI_TRUE {
            Direction::MeToThem
        } else {
            Direction::ThemToMe
        };
        with_engine(|e| e.set_direction(dir)).unwrap_or(0) as jlong
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeSetTargetLang(
        _env: JNIEnv,
        _class: JClass,
        is_english: jboolean,
    ) {
        let lang = if is_english == JNI_TRUE {
            TargetLang::En
        } else {
            TargetLang::De
        };
        with_engine(|e| e.set_target_lang(lang));
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeSetPlayInboundZh(
        _env: JNIEnv,
        _class: JClass,
        enabled: jboolean,
    ) {
        with_engine(|e| e.set_play_inbound_zh_audio(enabled == JNI_TRUE));
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeSetOutboundSpeaking(
        _env: JNIEnv,
        _class: JClass,
        speaking: jboolean,
    ) {
        with_engine(|e| e.set_outbound_speaking(speaking == JNI_TRUE));
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeBumpGeneration(
        _env: JNIEnv,
        _class: JClass,
    ) -> jlong {
        with_engine(|e| e.bump_generation()).unwrap_or(0) as jlong
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeGateMicChunk(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        let json = with_engine(|e| {
            let result = e.gate_mic_chunk();
            serde_json::to_string(&result).unwrap_or_else(|_| "{}".to_string())
        })
        .unwrap_or_else(|| "{}".to_string());
        env.new_string(json)
            .map(|s| s.into_raw())
            .unwrap_or(std::ptr::null_mut())
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeAcceptGeneration(
        _env: JNIEnv,
        _class: JClass,
        frame_generation: jlong,
    ) -> jboolean {
        let accepted = with_engine(|e| e.accept_generation(frame_generation.max(0) as u64))
            .unwrap_or(false);
        if accepted {
            JNI_TRUE
        } else {
            JNI_FALSE
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_com_muxiva_translator_core_MuxivaNative_nativeShouldPlayAudio(
        _env: JNIEnv,
        _class: JClass,
        is_me_to_them: jboolean,
    ) -> jboolean {
        let dir = if is_me_to_them == JNI_TRUE {
            Direction::MeToThem
        } else {
            Direction::ThemToMe
        };
        let play = with_engine(|e| e.should_play_audio(dir)).unwrap_or(false);
        if play {
            JNI_TRUE
        } else {
            JNI_FALSE
        }
    }
}
