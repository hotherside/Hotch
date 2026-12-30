//! Live Claude Code, Codex and Antigravity sessions, from the files and
//! metadata the CLIs already keep. Port of the parts of
//! Sources/Hotch/Providers/SessionMonitor.swift a glance needs. Only names and
//! states are read; transcript text never leaves here.

use crate::usage::{self, home};
use serde_json::{Value, json};
use std::collections::HashSet;
use std::fs;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

/// Sort order is the enum order: what needs a person first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Activity {
    NeedsInput,
    Working,
    Shell,
    Waiting,
    Ended,
}

impl Activity {
    pub fn as_str(self) -> &'static str {
        match self {
            Activity::NeedsInput => "needs input",
            Activity::Working => "working",
            Activity::Shell => "shell",
            Activity::Waiting => "waiting",
            Activity::Ended => "ended",
        }
    }
}

#[derive(Debug, Clone)]
pub struct Session {
    pub id: String,
    pub provider: &'static str,
    pub name: String,
    pub project: String,
    pub activity: Activity,
    /// What a session that needs input is waiting on, in Claude Code's words.
    pub waiting_for: Option<String>,
    pub last_event: SystemTime,
}

impl Session {
    pub fn to_json(&self) -> Value {
        json!({
            "id": self.id,
            "provider": self.provider, "name": self.name, "project": self.project,
            "activity": self.activity.as_str(),
            "waitingFor": self.waiting_for,
            "lastEventAt": self.last_event.duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0),
        })
    }
}

const ACTIVE_WINDOW: Duration = Duration::from_secs(90);
const PENDING_TOOL_GRACE: Duration = Duration::from_secs(60);
const MID_TURN_LIMIT: Duration = Duration::from_secs(600);
const RECENT_CUTOFF: Duration = Duration::from_secs(12 * 3600);
const MAX_SESSIONS: usize = 5;
const TAIL_BYTES: u64 = 256 * 1024;

pub fn scan() -> Vec<Session> {
    let now = SystemTime::now();
    let providers = crate::settings::Settings::load().providers();
    let mut out = if providers.iter().any(|p| p == "claude") {
        claude_sessions(now)
    } else {
        vec![]
    };
    if providers.iter().any(|p| p == "codex") {
        let threads = usage::codex_threads().unwrap_or_default();
        out.extend(codex_sessions(&home().join(".codex"), now, &threads));
    }
    if providers.iter().any(|p| p == "gemini") {
        out.extend(gemini_sessions(&home().join(".gemini/antigravity-cli"), now));
    }
    out.sort_by(|a, b| a.activity.cmp(&b.activity).then(b.last_event.cmp(&a.last_event)));
    out.truncate(MAX_SESSIONS);
    out
}

// MARK: - Claude

fn claude_sessions(now: SystemTime) -> Vec<Session> {
    let root = home().join(".claude");
    let mut seen = Vec::new();
    let mut out = Vec::new();
    for entry in read_dir(&root.join("sessions")) {
        if entry.extension().is_none_or(|e| e != "json") {
            continue;
        }
        let Some(d) = fs::read(&entry)
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        else {
            continue;
        };
        let (Some(id), Some(pid)) = (d["sessionId"].as_str(), d["pid"].as_i64()) else {
            continue;
        };
        if d["kind"] == "daemon" || !process_alive(pid) || seen.iter().any(|s| s == id) {
            continue;
        }
        seen.push(id.to_string());
        let cwd = d["cwd"].as_str().unwrap_or("");
        // Hotch's own usage read runs in the temp dir and registers like a session.
        if Path::new(cwd) == std::env::temp_dir() {
            continue;
        }

        let transcript = transcript_path(&root, id, cwd);
        let tail = transcript.as_deref().map(tail_lines).unwrap_or_default();
        let mtime = transcript.as_deref().and_then(mtime);
        let age = mtime.and_then(|m| now.duration_since(m).ok()).unwrap_or_default();

        let activity = match d["status"].as_str() {
            Some("busy") => Activity::Working,
            Some("shell") => Activity::Shell,
            Some("waiting") => Activity::NeedsInput,
            Some("idle") => Activity::Waiting,
            _ => transcript_activity(&tail, age),
        };
        let registry_name = d["name"].as_str().filter(|n| !n.is_empty());
        let name = match registry_name {
            Some(n) if d["nameSource"] != "derived" => n.to_string(),
            _ => title(&tail)
                .or(registry_name.map(String::from))
                .unwrap_or_else(|| id.chars().take(8).collect()),
        };
        let status_at = d["statusUpdatedAt"].as_f64().map(epoch);
        out.push(Session {
            id: id.to_string(),
            provider: "claude",
            name,
            project: project_name(cwd),
            activity,
            waiting_for: d["waitingFor"]
                .as_str()
                .filter(|w| !w.is_empty() && activity == Activity::NeedsInput)
                .map(String::from),
            last_event: [mtime, status_at].into_iter().flatten().max().unwrap_or(now),
        });
    }
    out
}

/// Claude Code flattens every non-alphanumeric character of the cwd to "-".
/// The scheme is undocumented, so a miss falls back to searching every project.
fn transcript_path(root: &Path, id: &str, cwd: &str) -> Option<PathBuf> {
    let projects = root.join("projects");
    let slug: String = cwd.chars().map(|c| if c.is_alphanumeric() { c } else { '-' }).collect();
    let file = format!("{id}.jsonl");
    let derived = projects.join(slug).join(&file);
    if derived.is_file() {
        return Some(derived);
    }
    read_dir(&projects)
        .into_iter()
        .map(|d| d.join(&file))
        .find(|p| p.is_file())
}

/// Only conversation turns count: Claude Code appends bookkeeping lines
/// (titles, modes) after a turn ends, which must not read as activity.
fn transcript_activity(lines: &[Value], age: Duration) -> Activity {
    let last = lines
        .iter()
        .rev()
        .find(|l| l["type"] == "assistant" || l["type"] == "user");
    match last {
        None if age < ACTIVE_WINDOW => Activity::Working,
        None => Activity::Waiting,
        Some(l) if l["type"] == "assistant" => match l["message"]["stop_reason"].as_str() {
            Some("end_turn") => Activity::Waiting,
            Some("tool_use") | None if age < PENDING_TOOL_GRACE => Activity::Working,
            Some("tool_use") | None => Activity::NeedsInput,
            _ => Activity::Waiting,
        },
        Some(_) if age < MID_TURN_LIMIT => Activity::Working,
        Some(_) => Activity::Waiting,
    }
}

/// A title the person set (`/rename`) beats the generated one; newest of each wins.
fn title(lines: &[Value]) -> Option<String> {
    let pick = |ty: &str, key: &str| {
        lines.iter().rev().filter(|l| l["type"] == ty).find_map(|l| {
            l[key]
                .as_str()
                .map(str::trim)
                .filter(|t| !t.is_empty())
                .map(String::from)
        })
    };
    pick("custom-title", "customTitle").or_else(|| pick("ai-title", "aiTitle"))
}

// MARK: - Codex

/// Prefer app-server status. Rollouts fill gaps when the server is unavailable,
/// including old threads resumed in their original dated directory.
fn codex_sessions(root: &Path, now: SystemTime, threads: &[Value]) -> Vec<Session> {
    let names = codex_names(root);
    let mut out: Vec<Session> = threads.iter().filter_map(|t| codex_thread(t, now)).collect();
    let seen: HashSet<String> = threads
        .iter()
        .filter_map(|t| t["id"].as_str().map(String::from))
        .collect();
    for year in read_dir(&root.join("sessions")) {
        for month in read_dir(&year) {
            for day in read_dir(&month) {
                for file in read_dir(&day) {
                    let fname = file.file_name().and_then(|f| f.to_str()).unwrap_or("");
                    let Some(base) = fname.strip_suffix(".jsonl.zst").or(fname.strip_suffix(".jsonl")) else {
                        continue;
                    };
                    if base.len() <= 36 {
                        continue;
                    }
                    let Some(id) = base.get(base.len() - 36..) else {
                        continue;
                    };
                    if seen.contains(id) {
                        continue;
                    }
                    let Some(mtime) = mtime(&file) else {
                        continue;
                    };
                    let age = now.duration_since(mtime).unwrap_or_default();
                    if age >= RECENT_CUTOFF {
                        continue;
                    }
                    out.push(Session {
                        id: id.to_string(),
                        provider: "codex",
                        name: names
                            .iter()
                            .rev()
                            .find(|(i, _)| i == id)
                            .map(|(_, n)| n.clone())
                            .unwrap_or("Codex session".into()),
                        project: if fname.ends_with(".zst") {
                            String::new()
                        } else {
                            codex_project(&file)
                        },
                        activity: rollout_activity(&file, age),
                        waiting_for: None,
                        last_event: mtime,
                    });
                }
            }
        }
    }
    out
}

fn codex_thread(t: &Value, now: SystemTime) -> Option<Session> {
    if t["parentThreadId"].as_str().is_some() {
        return None;
    }
    let id = t["id"].as_str()?;
    let last = usage::date(&t["updatedAt"]).or_else(|| usage::date(&t["createdAt"]))?;
    let last_event = epoch(last as f64);
    let age = now.duration_since(last_event).unwrap_or_default();
    let flags = t["status"]["activeFlags"].as_array();
    let has = |flag: &str| flags.is_some_and(|a| a.iter().any(|v| v == flag));
    let (activity, waiting_for) = match t["status"]["type"].as_str() {
        Some("active") if has("waitingOnApproval") => (Activity::NeedsInput, Some("approval".into())),
        Some("active") if has("waitingOnUserInput") => (Activity::NeedsInput, Some("your input".into())),
        Some("active") => (Activity::Working, None),
        Some("idle") => (Activity::Waiting, None),
        _ if age < Duration::from_secs(2 * 3600) => (Activity::Waiting, None),
        _ => (Activity::Ended, None),
    };
    if activity == Activity::Ended && age >= RECENT_CUTOFF {
        return None;
    }
    Some(Session {
        id: id.into(),
        provider: "codex",
        name: t["name"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or("Codex session")
            .into(),
        project: project_name(t["cwd"].as_str().unwrap_or("")),
        activity,
        waiting_for,
        last_event,
    })
}

fn rollout_activity(file: &Path, age: Duration) -> Activity {
    // File silence alone cannot mean a session ended. A completed turn is idle.
    let completed = tail_lines(file)
        .iter()
        .rev()
        .find_map(|l| {
            if l["type"] != "event_msg" {
                return None;
            }
            match l["payload"]["type"].as_str()? {
                "task_complete" | "turn_complete" | "turn_aborted" => Some(true),
                "task_started" | "turn_started" => Some(false),
                _ => None,
            }
        })
        .unwrap_or(false);
    if !completed && age < ACTIVE_WINDOW {
        Activity::Working
    } else if age < Duration::from_secs(2 * 3600) {
        Activity::Waiting
    } else {
        Activity::Ended
    }
}

fn codex_names(root: &Path) -> Vec<(String, String)> {
    tail_lines(&root.join("session_index.jsonl"))
        .into_iter()
        .filter_map(|l| {
            Some((
                l["id"].as_str()?.to_string(),
                l["thread_name"].as_str().filter(|n| !n.is_empty())?.to_string(),
            ))
        })
        .collect()
}

/// The rollout's first line is session metadata carrying the cwd somewhere.
fn codex_project(file: &Path) -> String {
    let mut head = vec![0; 64 * 1024];
    let n = fs::File::open(file).and_then(|mut f| f.read(&mut head)).unwrap_or(0);
    let first = head[..n].split(|b| *b == b'\n').next().unwrap_or(&[]);
    serde_json::from_slice::<Value>(first)
        .ok()
        .and_then(|v| find_key(&v, "cwd"))
        .map(|c| project_name(&c))
        .unwrap_or_default()
}

fn find_key(v: &Value, key: &str) -> Option<String> {
    match v {
        Value::Object(m) => m
            .get(key)
            .and_then(|c| c.as_str().map(String::from))
            .or_else(|| m.values().find_map(|c| find_key(c, key))),
        Value::Array(a) => a.iter().find_map(|c| find_key(c, key)),
        _ => None,
    }
}

// MARK: - Gemini (Antigravity CLI)

fn gemini_sessions(root: &Path, now: SystemTime) -> Vec<Session> {
    let Some(bin) = usage::locate_agy() else {
        return vec![];
    };
    let mut cmd = usage::agy_command(&bin);
    // The table has minute precision and no time zone. Make its times match parse_ymd_hm.
    cmd.env("TZ", "UTC")
        .args(["conversations", "list", "--limit", "0", "--sort", "age"]);
    let Ok((0, stdout, _)) = usage::run_command_timeout(&mut cmd, Duration::from_secs(5)) else {
        return vec![];
    };
    parse_antigravity_conversations(&stdout, root, now)
}

/// Parses `agy conversations list --limit 0 --sort age` table rows:
/// `ID  SIZE  YYYY-MM-DD HH:MM  active|idle  TITLE`
/// Prefers stat-only `.db` / `.db-wal` modification times when present so
/// activity reflects sub-minute writes without reading any database content.
fn parse_antigravity_conversations(stdout: &str, root: &Path, now: SystemTime) -> Vec<Session> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for raw in stdout.lines() {
        let line = raw.trim();
        let Some((id, is_active, parsed_ts, title)) = parse_conversation_row(line) else {
            continue;
        };
        if !seen.insert(id.clone()) {
            continue;
        }
        let last_event = antigravity_conversation_mtime(root, &id).unwrap_or(parsed_ts);
        let age = now.duration_since(last_event).unwrap_or_default();
        let activity = if is_active {
            if age < ACTIVE_WINDOW {
                Activity::Working
            } else {
                Activity::Waiting
            }
        } else if age < RECENT_CUTOFF {
            Activity::Ended
        } else {
            continue;
        };
        let name = if title.is_empty() || title.eq_ignore_ascii_case("(untitled)") {
            "Antigravity session".into()
        } else {
            title
        };
        out.push(Session {
            id,
            provider: "gemini",
            name,
            project: String::new(),
            activity,
            waiting_for: None,
            last_event,
        });
    }
    out
}

fn parse_conversation_row(line: &str) -> Option<(String, bool, SystemTime, String)> {
    let mut tokens: Vec<(usize, usize, &str)> = Vec::new();
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        tokens.push((start, i, &line[start..i]));
    }
    if tokens.len() < 5 {
        return None;
    }
    let id = tokens[0].2;
    if id.len() < 8 || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') {
        return None;
    }
    // Find `YYYY-MM-DD HH:MM active|idle` after the variable-width size column.
    for idx in 2..tokens.len().saturating_sub(2) {
        let Some(secs) = parse_ymd_hm(tokens[idx].2, tokens[idx + 1].2) else {
            continue;
        };
        let state = tokens[idx + 2].2;
        let is_active = if state.eq_ignore_ascii_case("active") {
            true
        } else if state.eq_ignore_ascii_case("idle") {
            false
        } else {
            continue;
        };
        let title = line[tokens[idx + 2].1..].trim().to_string();
        return Some((id.to_string(), is_active, epoch(secs as f64), title));
    }
    None
}

fn parse_ymd_hm(date_tok: &str, time_tok: &str) -> Option<i64> {
    let db = date_tok.as_bytes();
    let tb = time_tok.as_bytes();
    if db.len() != 10 || db[4] != b'-' || db[7] != b'-' || tb.len() != 5 || tb[2] != b':' {
        return None;
    }
    let y = date_tok.get(0..4)?.parse::<i64>().ok()?;
    let mo = date_tok.get(5..7)?.parse::<i64>().ok()?;
    let d = date_tok.get(8..10)?.parse::<i64>().ok()?;
    let h = time_tok.get(0..2)?.parse::<i64>().ok()?;
    let mi = time_tok.get(3..5)?.parse::<i64>().ok()?;
    if !(1..=12).contains(&mo) || !(1..=31).contains(&d) || h > 23 || mi > 59 {
        return None;
    }
    Some(usage::days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60)
}

fn antigravity_conversation_mtime(root: &Path, id: &str) -> Option<SystemTime> {
    let dir = root.join("conversations");
    [dir.join(format!("{id}.db")), dir.join(format!("{id}.db-wal"))]
        .iter()
        .filter_map(|p| mtime(p))
        .max()
}

// MARK: - Shared

/// Cowork runs sessions in generated worktrees under the project; the project
/// is the name a person recognises.
fn project_name(cwd: &str) -> String {
    let path = cwd.split("/.claude/worktrees/").next().unwrap_or(cwd);
    path.rsplit('/').find(|s| !s.is_empty()).unwrap_or("").to_string()
}

fn process_alive(pid: i64) -> bool {
    // ponytail: /proc only; pid reuse is not checked against procStart like the Mac build does.
    pid > 0 && (Path::new(&format!("/proc/{pid}")).exists() || !cfg!(target_os = "linux"))
}

fn read_dir(dir: &Path) -> Vec<PathBuf> {
    fs::read_dir(dir)
        .map(|r| r.flatten().map(|e| e.path()).collect())
        .unwrap_or_default()
}

fn mtime(p: &Path) -> Option<SystemTime> {
    fs::metadata(p).and_then(|m| m.modified()).ok()
}

/// Decoded JSON lines from the last 256 KB, oldest first. The first partial
/// line simply fails to decode.
fn tail_lines(p: &Path) -> Vec<Value> {
    let Ok(mut f) = fs::File::open(p) else { return vec![] };
    let len = f.metadata().map(|m| m.len()).unwrap_or(0);
    let _ = f.seek(SeekFrom::Start(len.saturating_sub(TAIL_BYTES)));
    let mut buf = Vec::new();
    let _ = f.read_to_end(&mut buf);
    buf.split(|b| *b == b'\n')
        .filter_map(|l| serde_json::from_slice(l).ok())
        .collect()
}

fn epoch(n: f64) -> SystemTime {
    let secs = if n > 1e11 { n / 1000.0 } else { n };
    SystemTime::UNIX_EPOCH + Duration::from_secs_f64(secs.max(0.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codex_status_beats_file_age() {
        let now = epoch(10000.0);
        let thread = json!({"id": "a", "name": "Review", "updatedAt": 100,
            "status": {"type": "active", "activeFlags": ["waitingOnApproval"]}});
        let session = codex_thread(&thread, now).unwrap();
        assert_eq!(session.activity, Activity::NeedsInput);
        assert_eq!(session.waiting_for.as_deref(), Some("approval"));
        let mut working = thread.clone();
        working["status"]["activeFlags"] = json!([]);
        assert_eq!(codex_thread(&working, now).unwrap().activity, Activity::Working);
        working["status"] = json!({"type": "idle"});
        assert_eq!(codex_thread(&working, now).unwrap().activity, Activity::Waiting);
        working["parentThreadId"] = json!("parent");
        assert!(codex_thread(&working, now).is_none());
    }

    #[test]
    fn resumed_old_rollout_is_found_and_server_state_is_not_duplicated() {
        let root = std::env::temp_dir().join(format!("hotch-rollout-test-{}", std::process::id()));
        let dir = root.join("sessions/2024/01/01");
        fs::create_dir_all(&dir).unwrap();
        let id = "00000000-0000-0000-0000-000000000001";
        let file = dir.join(format!("rollout-2024-01-01T00-00-00-{id}.jsonl"));
        fs::write(
            &file,
            "{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\"}}\n",
        )
        .unwrap();
        let now = SystemTime::now();
        let local = codex_sessions(&root, now, &[]);
        assert_eq!(local.len(), 1);
        assert_eq!(local[0].activity, Activity::Waiting);
        assert_eq!(rollout_activity(&file, Duration::from_secs(120)), Activity::Waiting);
        let thread = json!({"id": id, "updatedAt": usage::unix_now(),
            "status": {"type": "active", "activeFlags": ["waitingOnUserInput"]}});
        let merged = codex_sessions(&root, now, &[thread]);
        assert_eq!(merged.len(), 1);
        assert_eq!(merged[0].waiting_for.as_deref(), Some("your input"));
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn activity_from_transcript() {
        let end = json!({"type": "assistant", "message": {"stop_reason": "end_turn"}});
        let tool = json!({"type": "assistant", "message": {"stop_reason": "tool_use"}});
        let title = json!({"type": "ai-title", "aiTitle": "Port to Linux"});
        let s = Duration::from_secs;
        assert_eq!(
            transcript_activity(&[end.clone(), title.clone()], s(1)),
            Activity::Waiting
        );
        assert_eq!(
            transcript_activity(std::slice::from_ref(&tool), s(5)),
            Activity::Working
        );
        assert_eq!(transcript_activity(&[tool], s(120)), Activity::NeedsInput);
        assert_eq!(super::title(&[end, title]), Some("Port to Linux".into()));
    }

    #[test]
    fn names_and_dates() {
        assert_eq!(project_name("/home/a/Hotch/.claude/worktrees/upbeat-x"), "Hotch");
        assert_eq!(project_name("/home/a/Hotch/"), "Hotch");
    }

    #[test]
    fn antigravity_conversations_map_states_and_stat_mtime() {
        let root = std::env::temp_dir().join(format!("hotch-agy-test-{}", std::process::id()));
        let convs = root.join("conversations");
        fs::create_dir_all(&convs).unwrap();
        let active_id = "edcccd1c-afcd-4d7a-9556-95cde108b89d";
        fs::write(convs.join(format!("{active_id}.db-wal")), b"").unwrap();

        let table = format!(
            "\
ID                                    SIZE      MODIFIED          STATUS  TITLE
{active_id}  8.5 MB    2026-01-01 00:00  active  Add Gemini support
aaaaaaaa-1111-2222-3333-444444444444  42KB      2026-10-26 13:55  active  (untitled)
bbbbbbbb-1111-2222-3333-444444444444  12 KB     2026-10-26 12:00  idle    Older finished run
cccccccc-1111-2222-3333-444444444444  12 KB     2026-10-20 12:00  idle    Too old
"
        );
        let now = SystemTime::now();
        let live = parse_antigravity_conversations(&table, &root, now);
        let first = live.iter().find(|s| s.id == active_id).unwrap();
        assert_eq!(first.provider, "gemini");
        assert_eq!(first.name, "Add Gemini support");
        assert_eq!(first.activity, Activity::Working);

        // Deterministic timestamp check without `.db` files on disk.
        let fixed_now = epoch(usage::parse_rfc3339("2026-10-26T14:00:00Z").unwrap() as f64);
        let empty = root.join("missing");
        let fixed = parse_antigravity_conversations(&table, &empty, fixed_now);
        let untitled = fixed
            .iter()
            .find(|s| s.id == "aaaaaaaa-1111-2222-3333-444444444444")
            .unwrap();
        assert_eq!(untitled.name, "Antigravity session");
        assert_eq!(untitled.activity, Activity::Waiting);
        let ended = fixed
            .iter()
            .find(|s| s.id == "bbbbbbbb-1111-2222-3333-444444444444")
            .unwrap();
        assert_eq!(ended.activity, Activity::Ended);
        assert!(fixed.iter().all(|s| s.id != "cccccccc-1111-2222-3333-444444444444"));

        fs::remove_dir_all(root).unwrap();
    }
}
