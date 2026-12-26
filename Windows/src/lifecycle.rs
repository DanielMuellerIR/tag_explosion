use serde_json::{json, Value};
use std::{
    collections::HashSet,
    sync::{Arc, Mutex},
    time::Duration,
};
use tag_explosion_desktop_core::engine::{Engine, EngineCallError};
use tokio::sync::Mutex as AsyncMutex;

const DEFAULT_CLOSE_TIMEOUT: Duration = Duration::from_secs(10);

struct LifecycleState {
    open_windows: HashSet<String>,
    closing: HashSet<String>,
    shutting_down: bool,
    shutdown_done: bool,
    unresponsive: bool,
}

/// Zentral koordinierte Fenster- und Beendigungssteuerung für den Windows-Host.
///
/// Garantiert:
/// 1. `shutdown` (E1-Sitzungssicherungs-Bereinigung) läuft höchstens einmal,
///    erst nachdem das letzte Fenster tatsächlich abgemeldet wurde (`remove() == true`),
///    und sperrt konkurrierende Fensterregistrierungen während/nach dem Shutdown.
/// 2. Bei Recovery (`uncertain_mutation`), fehlender/abgestürzter Engine oder
///    dauerhaft hängendem Worker bleibt ein zeitlich begrenzter, bestätigter
///    Schließweg offen, der niemals Sitzungssicherungen löscht.
/// 3. Das Schließen eines einzelnen Fensters lässt andere Fenster unberührt.
pub struct WindowLifecycle {
    state: Mutex<LifecycleState>,
    shutdown_lock: AsyncMutex<()>,
    close_timeout: Duration,
}

#[derive(Debug, PartialEq)]
pub struct CloseOutcome {
    pub allow_native_close: bool,
    pub payload: Value,
}

impl WindowLifecycle {
    pub fn new(initial_window: &str) -> Self {
        Self::with_close_timeout(initial_window, DEFAULT_CLOSE_TIMEOUT)
    }

    pub fn with_close_timeout(initial_window: &str, close_timeout: Duration) -> Self {
        let mut open_windows = HashSet::new();
        open_windows.insert(initial_window.to_owned());
        Self {
            state: Mutex::new(LifecycleState {
                open_windows,
                closing: HashSet::new(),
                shutting_down: false,
                shutdown_done: false,
                unresponsive: false,
            }),
            shutdown_lock: AsyncMutex::new(()),
            close_timeout,
        }
    }

    /// Registriert ein neues Fenster. Wird abgelehnt, sobald der endgültige
    /// App-Shutdown begonnen hat oder abgeschlossen ist.
    pub fn register_window(&self, label: &str) -> Result<(), String> {
        let mut state = self
            .state
            .lock()
            .map_err(|_| "Fensterzustand nicht verfügbar".to_owned())?;
        if state.shutting_down || state.shutdown_done {
            return Err("Die Anwendung wird bereits beendet.".to_owned());
        }
        state.open_windows.insert(label.to_owned());
        Ok(())
    }

    pub fn unregister_window(&self, label: &str) -> bool {
        self.state
            .lock()
            .map(|mut state| state.open_windows.remove(label))
            .unwrap_or(false)
    }

    /// Macht eine vorab erfolgte Fensterregistrierung nach fehlgeschlagenem
    /// Fensteraufbau koordiniert rückgängig. Falls zwischenzeitlich alle
    /// übrigen Fenster geschlossen wurden, wird der reguläre App-Shutdown
    /// (inkl. E1-Bereinigung) nachgeholt.
    pub async fn cancel_window_registration(&self, engine: &Arc<Engine>, label: &str) {
        let _guard = self.shutdown_lock.lock().await;
        let should_shutdown = {
            let Ok(mut state) = self.state.lock() else {
                return;
            };
            let removed = state.open_windows.remove(label);
            let should = removed
                && state.open_windows.is_empty()
                && !state.shutting_down
                && !state.shutdown_done
                && !state.unresponsive
                && !engine.recovery_required()
                && !engine.is_failed();
            if should {
                state.shutting_down = true;
            }
            should
        };
        if should_shutdown {
            let _ = engine.shutdown().await;
            if let Ok(mut state) = self.state.lock() {
                state.shutting_down = false;
                state.shutdown_done = true;
            }
        }
    }

    #[cfg(test)]
    pub fn open_window_count(&self) -> usize {
        self.state
            .lock()
            .map(|state| state.open_windows.len())
            .unwrap_or_default()
    }

    pub fn allow_close_request(&self, label: &str) -> bool {
        self.state
            .lock()
            .map(|mut state| state.closing.remove(label))
            .unwrap_or(false)
    }

    fn is_unresponsive(&self) -> bool {
        self.state
            .lock()
            .map(|state| state.unresponsive)
            .unwrap_or(false)
    }

    fn mark_unresponsive(&self) {
        if let Ok(mut state) = self.state.lock() {
            state.unresponsive = true;
        }
    }

    /// Schließt das Fenster ohne `shutdown`-Aufruf (erhält E1-Sicherungen).
    async fn finalize_without_shutdown(&self, label: &str, payload: Value) -> CloseOutcome {
        let _guard = self.shutdown_lock.lock().await;
        if let Ok(mut state) = self.state.lock() {
            state.open_windows.remove(label);
            state.closing.insert(label.to_owned());
        }
        CloseOutcome {
            allow_native_close: true,
            payload,
        }
    }

    /// Führt das koordinierte, pro Fenster idempotente Schließen durch.
    pub async fn close_window(
        &self,
        engine: &Arc<Engine>,
        label: &str,
        recovery_only: bool,
        discard: bool,
    ) -> Result<CloseOutcome, String> {
        let failed = engine.is_failed();
        let recovering = engine.recovery_required();
        let unresponsive = self.is_unresponsive();

        // 1. Dauerhaft ausgefallener oder bereits als stumm erkannter Worker:
        //    kein erneuter blockierender RPC, nach Bestätigung schließen ohne shutdown.
        if failed || unresponsive {
            if !discard {
                return Ok(CloseOutcome {
                    allow_native_close: false,
                    payload: json!({
                        "closed": false,
                        "engineFailed": failed,
                        "engineUnresponsive": unresponsive,
                        "hasPendingMutation": engine.has_pending_mutations(),
                        "recovery": recovering
                    }),
                });
            }
            return Ok(self
                .finalize_without_shutdown(
                    label,
                    json!({
                        "closed": true,
                        "engineFailed": failed,
                        "engineUnresponsive": unresponsive,
                        "shutdownCleaned": 0
                    }),
                )
                .await);
        }

        if recovering && !discard {
            return Ok(CloseOutcome {
                allow_native_close: false,
                payload: json!({"closed": false, "recovery": true}),
            });
        }
        if !recovering && recovery_only {
            return Ok(CloseOutcome {
                allow_native_close: false,
                payload: json!({"closed": false, "recovery": false}),
            });
        }

        // 2. Begrenzter `close`-RPC an den Worker (verhindert 600s-Hänger).
        //    Fachliche Ablehnungen (`Rpc`, insbesondere `busy` bei laufender
        //    Schreiboperation) sind reguläre Antworten eines lebenden Workers
        //    und dürfen niemals `unresponsive` setzen oder ein erzwungenes
        //    Schließen freischalten.
        let discard_for_recovery = discard && recovering;
        let result = match engine
            .call_with_timeout_detailed(
                label,
                "close",
                json!({"discardForRecovery": discard_for_recovery}),
                self.close_timeout,
            )
            .await
        {
            Ok(value) => value,
            Err(EngineCallError::Rpc { code, message }) => {
                let busy = code.as_deref() == Some("busy");
                return Ok(CloseOutcome {
                    allow_native_close: false,
                    payload: json!({
                        "closed": false,
                        "busy": busy,
                        "errorCode": code,
                        "error": message
                    }),
                });
            }
            Err(EngineCallError::Overloaded(message)) => {
                return Ok(CloseOutcome {
                    allow_native_close: false,
                    payload: json!({
                        "closed": false,
                        "busy": true,
                        "errorCode": "overloaded",
                        "error": message
                    }),
                });
            }
            Err(EngineCallError::Timeout(error)) => {
                self.mark_unresponsive();
                if !discard {
                    return Ok(CloseOutcome {
                        allow_native_close: false,
                        payload: json!({
                            "closed": false,
                            "engineFailed": false,
                            "engineUnresponsive": true,
                            "hasPendingMutation": engine.has_pending_mutations(),
                            "recovery": engine.recovery_required(),
                            "error": error
                        }),
                    });
                }
                return Ok(self
                    .finalize_without_shutdown(
                        label,
                        json!({
                            "closed": true,
                            "engineFailed": false,
                            "engineUnresponsive": true,
                            "shutdownCleaned": 0
                        }),
                    )
                    .await);
            }
            Err(EngineCallError::Transport(error)) => {
                let now_failed = engine.is_failed();
                if !now_failed {
                    self.mark_unresponsive();
                }
                if !discard {
                    return Ok(CloseOutcome {
                        allow_native_close: false,
                        payload: json!({
                            "closed": false,
                            "engineFailed": now_failed,
                            "engineUnresponsive": !now_failed,
                            "hasPendingMutation": engine.has_pending_mutations(),
                            "recovery": engine.recovery_required(),
                            "error": error
                        }),
                    });
                }
                return Ok(self
                    .finalize_without_shutdown(
                        label,
                        json!({
                            "closed": true,
                            "engineFailed": now_failed,
                            "engineUnresponsive": !now_failed,
                            "shutdownCleaned": 0
                        }),
                    )
                    .await);
            }
        };

        if result["closed"] != true {
            return Ok(CloseOutcome {
                allow_native_close: false,
                payload: result,
            });
        }

        // 3. Serialisierter, idempotenter Abschluss:
        //    - Nur wenn `open_windows.remove(label)` tatsächlich `true` liefert,
        //      darf diese Anfrage die letzte-Fenster-Prüfung auslösen.
        //    - `shutting_down` sperrt neue Fensterregistrierungen bis nach dem
        //      abgeschlossenen `shutdown`-Aufruf.
        let _guard = self.shutdown_lock.lock().await;
        let (removed, should_shutdown) = {
            let mut state = self
                .state
                .lock()
                .map_err(|_| "Fensterzustand nicht verfügbar".to_owned())?;
            let removed = state.open_windows.remove(label);
            let should_shutdown = removed
                && state.open_windows.is_empty()
                && !state.shutting_down
                && !state.shutdown_done
                && !state.unresponsive
                && !engine.recovery_required()
                && !engine.is_failed();
            if should_shutdown {
                state.shutting_down = true;
            }
            if !removed {
                state.closing.insert(label.to_owned());
            }
            (removed, should_shutdown)
        };

        if !removed {
            return Ok(CloseOutcome {
                allow_native_close: true,
                payload: json!({"closed": true, "alreadyClosed": true}),
            });
        }

        let mut payload = result;
        if should_shutdown {
            match engine.shutdown().await {
                Ok(shut) if shut["ok"] == true => {
                    if let Some(obj) = payload.as_object_mut() {
                        obj.insert(
                            "shutdownCleaned".into(),
                            shut.get("cleanedSessions").cloned().unwrap_or(json!(0)),
                        );
                    }
                }
                Ok(shut) => {
                    if let Some(obj) = payload.as_object_mut() {
                        obj.insert("shutdownSkipped".into(), json!(true));
                        obj.insert("shutdownResult".into(), shut);
                    }
                }
                Err(error) => {
                    if let Some(obj) = payload.as_object_mut() {
                        obj.insert("shutdownSkipped".into(), json!(true));
                        obj.insert("shutdownError".into(), json!(error));
                    }
                }
            }
            if let Ok(mut state) = self.state.lock() {
                state.shutting_down = false;
                state.shutdown_done = true;
            }
        }

        if let Ok(mut state) = self.state.lock() {
            state.closing.insert(label.to_owned());
        }
        Ok(CloseOutcome {
            allow_native_close: true,
            payload,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn make_mock_worker(mode: &str) -> (tempfile::TempDir, PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let py = dir.path().join("mock_engine.py");
        let counter_file = dir.path().join("shutdown_count.txt");
        let shutdown_started = dir.path().join("shutdown_started.txt");
        let script = format!(
            r#"import json, pathlib, sys, time
mode = {mode:?}
counter = pathlib.Path({counter:?})
started = pathlib.Path({started:?})
for line in sys.stdin:
    req = json.loads(line)
    rid = req["id"]
    m = req["method"]
    if mode == "crash_on_close" and m == "close":
        sys.exit(2)
    if mode == "hang_on_close" and m == "close":
        continue
    if mode == "hang_update" and m == "beginUpdate":
        continue
    if mode == "hold_reads" and m == "state":
        # Hält Leseanfragen offen, bis das Freigabe-Signal kommt (für Queue-Volllauf-Test).
        continue
    if mode == "hold_reads" and m == "release_all":
        sys.stdout.write(json.dumps({{"id": rid, "result": True}}) + "\n")
        sys.stdout.flush()
        continue
    if mode == "busy_then_ok" and m == "close":
        busy_flag = pathlib.Path(str(counter) + ".busy")
        if busy_flag.exists():
            sys.stdout.write(json.dumps({{"id": rid, "error": {{"code": "busy", "message": "Schreiboperation läuft noch."}}}}) + "\n")
            sys.stdout.flush()
            continue
    if m == "close":
        time.sleep(0.03)
        sys.stdout.write(json.dumps({{"id": rid, "result": {{"closed": True}}}}) + "\n")
    elif m == "shutdown":
        started.write_text("1")
        if mode == "slow_shutdown":
            time.sleep(0.35)
        prev = int(counter.read_text()) if counter.exists() else 0
        counter.write_text(str(prev + 1))
        sys.stdout.write(json.dumps({{"id": rid, "result": {{"ok": True, "cleanedSessions": 1}}}}) + "\n")
    else:
        sys.stdout.write(json.dumps({{"id": rid, "result": True}}) + "\n")
    sys.stdout.flush()
"#,
            mode = mode,
            counter = counter_file.to_string_lossy(),
            started = shutdown_started.to_string_lossy()
        );
        std::fs::write(&py, script).unwrap();
        #[cfg(windows)]
        let launcher = {
            let cmd = dir.path().join("mock_engine.cmd");
            std::fs::write(
                &cmd,
                format!("@echo off\r\npython -X utf8 -u \"{}\"\r\n", py.display()),
            )
            .unwrap();
            cmd
        };
        #[cfg(unix)]
        let launcher = {
            use std::os::unix::fs::PermissionsExt;
            let sh = dir.path().join("mock_engine.sh");
            std::fs::write(
                &sh,
                format!("#!/bin/sh\nexec python3 -u \"{}\"\n", py.display()),
            )
            .unwrap();
            std::fs::set_permissions(&sh, std::fs::Permissions::from_mode(0o700)).unwrap();
            sh
        };
        (dir, launcher)
    }

    #[tokio::test]
    async fn closing_window_a_keeps_window_b_open_and_skips_shutdown() {
        let (dir, worker) = make_mock_worker("normal");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");
        lifecycle.register_window("window-1").unwrap();

        let out_a = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(out_a.allow_native_close);
        assert_eq!(lifecycle.open_window_count(), 1);
        assert!(!dir.path().join("shutdown_count.txt").exists());
        assert!(lifecycle.allow_close_request("main"));
        assert!(!lifecycle.allow_close_request("window-1"));
    }

    #[tokio::test]
    async fn parallel_quit_of_two_windows_calls_shutdown_exactly_once() {
        let (dir, worker) = make_mock_worker("normal");
        let engine = Engine::new(worker);
        let lifecycle = Arc::new(WindowLifecycle::new("main"));
        lifecycle.register_window("window-1").unwrap();

        let (res_a, res_b) = tokio::join!(
            lifecycle.close_window(&engine, "main", false, false),
            lifecycle.close_window(&engine, "window-1", false, false)
        );
        let a = res_a.unwrap();
        let b = res_b.unwrap();
        assert!(a.allow_native_close && b.allow_native_close);
        assert_eq!(lifecycle.open_window_count(), 0);

        let shutdown_calls: usize = std::fs::read_to_string(dir.path().join("shutdown_count.txt"))
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        assert_eq!(shutdown_calls, 1);

        let cleaned_total = a.payload["shutdownCleaned"].as_u64().unwrap_or(0)
            + b.payload["shutdownCleaned"].as_u64().unwrap_or(0);
        assert_eq!(cleaned_total, 1);
    }

    #[tokio::test]
    async fn duplicate_close_on_same_last_window_calls_shutdown_only_once() {
        let (dir, worker) = make_mock_worker("normal");
        let engine = Engine::new(worker);
        let lifecycle = Arc::new(WindowLifecycle::new("main"));

        let (res_1, res_2) = tokio::join!(
            lifecycle.close_window(&engine, "main", false, false),
            lifecycle.close_window(&engine, "main", false, false)
        );
        let r1 = res_1.unwrap();
        let r2 = res_2.unwrap();
        assert!(r1.allow_native_close && r2.allow_native_close);

        // Ein dritter verspäteter Aufruf auf dasselbe Fenster darf ebenfalls kein
        // weiteres shutdown auslösen.
        let r3 = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(r3.allow_native_close);
        assert_eq!(r3.payload["alreadyClosed"], true);

        let shutdown_calls: usize = std::fs::read_to_string(dir.path().join("shutdown_count.txt"))
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        assert_eq!(shutdown_calls, 1);
    }

    #[tokio::test]
    async fn register_window_is_rejected_during_and_after_shutdown() {
        let (dir, worker) = make_mock_worker("slow_shutdown");
        let engine = Engine::new(worker);
        let lifecycle = Arc::new(WindowLifecycle::new("main"));

        // Worker vorab warmstarten, damit das Zeitfenster von shutdown deterministisch greift.
        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);

        let lc = lifecycle.clone();
        let eng = engine.clone();
        let close_task =
            tokio::spawn(async move { lc.close_window(&eng, "main", false, false).await });

        let marker = dir.path().join("shutdown_started.txt");
        for _ in 0..400 {
            if marker.exists() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(marker.exists());
        // Während laufendem shutdown darf kein neues Fenster registriert werden.
        assert!(lifecycle.register_window("window-race").is_err());

        let outcome = close_task.await.unwrap().unwrap();
        assert!(outcome.allow_native_close);
        assert_eq!(outcome.payload["shutdownCleaned"], 1);
        // Auch nach abgeschlossenem shutdown bleibt die Registrierung gesperrt.
        assert!(lifecycle.register_window("window-after").is_err());
    }

    #[tokio::test]
    async fn missing_engine_allows_confirmed_close_without_shutdown() {
        let engine = Engine::new(PathBuf::from("nonexistent-tagx-engine-binary-12345"));
        let lifecycle = WindowLifecycle::new("main");

        assert!(engine.call("main", "hello", json!({})).await.is_err());
        assert!(engine.is_failed());

        let first = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(!first.allow_native_close);
        assert_eq!(first.payload["engineFailed"], true);

        let confirmed = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(confirmed.allow_native_close);
        assert_eq!(confirmed.payload["closed"], true);
        assert_eq!(lifecycle.open_window_count(), 0);
    }

    #[tokio::test]
    async fn hanging_worker_allows_confirmed_close_without_blocking_or_deleting_backups() {
        let (dir, worker) = make_mock_worker("hang_on_close");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::with_close_timeout("main", Duration::from_millis(250));

        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);
        let started = tokio::time::Instant::now();
        let first = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(started.elapsed() < Duration::from_secs(3));
        assert!(!first.allow_native_close);
        assert_eq!(first.payload["engineUnresponsive"], true);

        // Bestätigtes Schließen schließt sofort ohne zweiten blockierenden RPC
        // und ohne shutdown (Sicherungen bleiben erhalten).
        let confirm_start = tokio::time::Instant::now();
        let confirmed = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(confirm_start.elapsed() < Duration::from_millis(200));
        assert!(confirmed.allow_native_close);
        assert_eq!(confirmed.payload["engineUnresponsive"], true);
        assert!(!dir.path().join("shutdown_count.txt").exists());
    }

    #[tokio::test]
    async fn worker_crash_during_close_allows_confirmed_close_preserving_backups() {
        let (dir, worker) = make_mock_worker("crash_on_close");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");

        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);
        let first = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(!first.allow_native_close);
        assert_eq!(first.payload["engineFailed"], true);

        let confirmed = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(confirmed.allow_native_close);
        assert!(!dir.path().join("shutdown_count.txt").exists());
    }

    #[tokio::test]
    async fn recovery_mode_allows_confirmed_close_but_never_cleans_session_backups() {
        let (dir, worker) = make_mock_worker("hang_update");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");

        assert!(engine.set_updating("main", true).await.is_err());
        assert!(engine.recovery_required());

        let first = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(!first.allow_native_close);
        assert_eq!(first.payload["recovery"], true);

        let confirmed = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(confirmed.allow_native_close);
        assert_eq!(confirmed.payload["closed"], true);
        assert!(!dir.path().join("shutdown_count.txt").exists());
    }

    #[tokio::test]
    async fn busy_close_rejection_never_marks_unresponsive_or_allows_forced_close() {
        let (dir, worker) = make_mock_worker("busy_then_ok");
        let busy_flag = dir.path().join("shutdown_count.txt.busy");
        std::fs::write(&busy_flag, "1").unwrap();
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");

        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);

        // 1. Reguläre `busy`-Ablehnung des lebenden Workers: kein `unresponsive`!
        let rejected = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(!rejected.allow_native_close);
        assert_eq!(rejected.payload["closed"], false);
        assert_eq!(rejected.payload["busy"], true);
        assert_eq!(rejected.payload["errorCode"], "busy");
        assert!(rejected.payload.get("engineUnresponsive").is_none());
        assert!(!lifecycle.is_unresponsive());

        // 2. Auch mit `discard=true` darf die Worker-Sperre nicht umgangen werden.
        let forced = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(!forced.allow_native_close);
        assert_eq!(forced.payload["busy"], true);
        assert_eq!(lifecycle.open_window_count(), 1);
        assert!(!dir.path().join("shutdown_count.txt").exists());

        // 3. Sobald der Worker nicht mehr beschäftigt ist, klappt der reguläre
        //    Abschluss samt E1-`shutdown` normal.
        std::fs::remove_file(&busy_flag).unwrap();
        let closed = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(closed.allow_native_close);
        assert_eq!(closed.payload["shutdownCleaned"], 1);
    }

    #[tokio::test]
    async fn failed_window_registration_rollback_triggers_shutdown_when_last_window_already_closed()
    {
        let (dir, worker) = make_mock_worker("normal");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");

        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);

        // 1. Fenster B wird vor seinem Aufbau registriert.
        lifecycle.register_window("window-b").unwrap();

        // 2. Fenster A schließt und überspringt `shutdown`, weil B noch registriert ist.
        let closed_a = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(closed_a.allow_native_close);
        assert!(!dir.path().join("shutdown_count.txt").exists());

        // 3. Aufbau von Fenster B scheitert -> koordinierter Rollback holt
        //    den regulären `shutdown` genau einmal nach.
        lifecycle
            .cancel_window_registration(&engine, "window-b")
            .await;
        assert_eq!(lifecycle.open_window_count(), 0);
        let shutdown_calls: usize = std::fs::read_to_string(dir.path().join("shutdown_count.txt"))
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        assert_eq!(shutdown_calls, 1);
        assert!(lifecycle.register_window("window-c").is_err());
    }

    #[tokio::test]
    async fn overloaded_engine_queue_never_marks_unresponsive_or_allows_forced_close() {
        let (dir, worker) = make_mock_worker("hold_reads");
        let engine = Engine::new(worker);
        let lifecycle = WindowLifecycle::new("main");

        assert_eq!(engine.call("main", "hello", json!({})).await.unwrap(), true);

        // 64 offene Leseanfragen belegen die gesamte lokale Warteschlange.
        // Kurzes Yield je Start lässt `write_requests` den mpsc-Puffer direkt
        // leeren, damit alle 64 Anfragen deterministisch in `pending` landen.
        let mut held = Vec::with_capacity(64);
        for _ in 0..64 {
            let eng = engine.clone();
            held.push(tokio::spawn(async move {
                eng.call_with_timeout("main", "state", json!({}), Duration::from_secs(30))
                    .await
            }));
            tokio::task::yield_now().await;
        }
        // Warten, bis alle 64 Tasks die Warteschlange füllen (ohne das Fenster zu schließen).
        let mut queue_full = false;
        for _ in 0..200 {
            if matches!(
                engine
                    .call_with_timeout_detailed("main", "hello", json!({}), Duration::from_secs(1))
                    .await,
                Err(EngineCallError::Overloaded(_))
            ) {
                queue_full = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        assert!(queue_full, "Engine-Warteschlange wurde nicht gefüllt");

        // Volle Warteschlange darf weder `unresponsive` setzen noch mit
        // `discard=true` ein erzwungenes Schließen freischalten.
        let rejected = lifecycle
            .close_window(&engine, "main", false, false)
            .await
            .unwrap();
        assert!(!rejected.allow_native_close);
        assert_eq!(rejected.payload["busy"], true);
        assert_eq!(rejected.payload["errorCode"], "overloaded");
        assert!(rejected.payload.get("engineUnresponsive").is_none());
        assert!(!lifecycle.is_unresponsive());

        let forced = lifecycle
            .close_window(&engine, "main", false, true)
            .await
            .unwrap();
        assert!(!forced.allow_native_close);
        assert_eq!(forced.payload["busy"], true);
        assert_eq!(forced.payload["errorCode"], "overloaded");
        assert_eq!(lifecycle.open_window_count(), 1);
        assert!(!dir.path().join("shutdown_count.txt").exists());

        // Offene Leseanfragen abbrechen -> Warteschlange wieder frei -> reguläres Schließen + shutdown.
        for task in held {
            task.abort();
        }
        tokio::task::yield_now().await;
        for _ in 0..50 {
            let res = lifecycle
                .close_window(&engine, "main", false, false)
                .await
                .unwrap();
            if res.allow_native_close {
                assert_eq!(res.payload["shutdownCleaned"], 1);
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        panic!("Reguläres Schließen nach Freigabe der Warteschlange fehlgeschlagen");
    }
}
