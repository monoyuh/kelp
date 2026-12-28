//! Crash-safe transaction journal.
//!
//! Before `add`, `upgrade` or `del` mutates the root, every path and package
//! manifest the transaction may touch is backed up under
//! `<root>/var/lib/dive/txn`, together with the old history length. The
//! journal itself is published with an atomic rename. On success it is
//! deleted; on an ordinary error it is rolled back immediately, and after a
//! crash (power loss, SIGKILL) the next `dive` invocation rolls it back before
//! doing anything else.

use std::collections::BTreeSet;
use std::fs;
use std::path::{Component, Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::state;

const TXN_REL: &str = "var/lib/dive/txn";

#[derive(Debug, Serialize, Deserialize)]
struct Journal {
    started_at: u64,
    action: String,
    /// Existing files/symlinks that may be replaced or removed.
    paths: Vec<String>,
    /// Package manifests that may be written or removed.
    manifests: Vec<String>,
    /// Directories that already existed before the transaction; rollback
    /// never prunes these even if they become empty.
    existing_dirs: Vec<String>,
    /// Size of `history.jsonl` before the transaction.
    history_len: u64,
}

pub struct Transaction {
    root: PathBuf,
    dir: PathBuf,
    journal: Journal,
}

impl Transaction {
    /// Back up everything the transaction may touch and publish the journal.
    pub fn begin(
        root: &Path,
        action: &str,
        paths: &BTreeSet<String>,
        manifests: &[String],
    ) -> Result<Self, String> {
        let dir = root.join(TXN_REL);
        if dir.exists() {
            return Err(format!(
                "unfinished transaction at {}; rerun dive to recover it",
                dir.display()
            ));
        }

        let result = (|| -> Result<Self, String> {
            let files_dir = dir.join("files");
            let manifests_dir = dir.join("manifests");
            fs::create_dir_all(&files_dir)
                .map_err(|e| format!("cannot create {}: {e}", files_dir.display()))?;
            fs::create_dir_all(&manifests_dir)
                .map_err(|e| format!("cannot create {}: {e}", manifests_dir.display()))?;

            let mut existing_dirs = BTreeSet::new();
            let mut sorted_paths: Vec<String> = paths.iter().cloned().collect();
            sorted_paths.sort();
            for rel in &sorted_paths {
                let mut cur = Path::new(rel).parent();
                while let Some(parent) = cur {
                    if parent.as_os_str().is_empty() {
                        break;
                    }
                    if root.join(parent).is_dir() {
                        existing_dirs.insert(rel_string(parent));
                    }
                    cur = parent.parent();
                }
            }

            for rel in &sorted_paths {
                let src = root.join(rel);
                match fs::symlink_metadata(&src) {
                    Ok(meta) => {
                        if meta.is_dir() && !meta.file_type().is_symlink() {
                            continue;
                        }
                        let dst = files_dir.join(rel);
                        if let Some(parent) = dst.parent() {
                            fs::create_dir_all(parent).map_err(|e| {
                                format!("cannot create {}: {e}", parent.display())
                            })?;
                        }
                        if meta.file_type().is_symlink() {
                            let target = fs::read_link(&src)
                                .map_err(|e| format!("cannot read link {}: {e}", src.display()))?;
                            std::os::unix::fs::symlink(&target, &dst).map_err(|e| {
                                format!("cannot back up {}: {e}", src.display())
                            })?;
                        } else {
                            fs::copy(&src, &dst)
                                .map_err(|e| format!("cannot back up {}: {e}", src.display()))?;
                            fs::set_permissions(&dst, meta.permissions()).map_err(|e| {
                                format!("cannot preserve permissions on {}: {e}", dst.display())
                            })?;
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(e) => return Err(format!("cannot inspect {}: {e}", src.display())),
                }
            }

            let mut sorted_manifests: Vec<String> = manifests.to_vec();
            sorted_manifests.sort();
            sorted_manifests.dedup();
            let installed_dir = state::installed_dir(root);
            for name in &sorted_manifests {
                let file = format!("{name}.json");
                let src = installed_dir.join(&file);
                match fs::symlink_metadata(&src) {
                    Ok(meta) if !meta.is_dir() || meta.file_type().is_symlink() => {
                        let dst = manifests_dir.join(&file);
                        fs::copy(&src, &dst).map_err(|e| {
                            format!("cannot back up manifest {}: {e}", src.display())
                        })?;
                    }
                    Ok(_) => {}
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(e) => {
                        return Err(format!("cannot inspect manifest {}: {e}", src.display()))
                    }
                }
            }

            let history_len = match fs::metadata(state::history_path(root)) {
                Ok(meta) => meta.len(),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => 0,
                Err(e) => return Err(format!("cannot inspect history: {e}")),
            };

            let journal = Journal {
                started_at: SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_secs())
                    .unwrap_or(0),
                action: action.to_string(),
                paths: sorted_paths,
                manifests: sorted_manifests,
                existing_dirs: existing_dirs.into_iter().collect(),
                history_len,
            };
            let data = serde_json::to_vec_pretty(&journal).map_err(|e| e.to_string())?;
            let tmp = dir.join("journal.json.part");
            fs::write(&tmp, &data)
                .map_err(|e| format!("cannot write {}: {e}", tmp.display()))?;
            let journal_path = dir.join("journal.json");
            fs::rename(&tmp, &journal_path)
                .map_err(|e| format!("cannot write {}: {e}", journal_path.display()))?;

            Ok(Transaction {
                root: root.to_path_buf(),
                dir,
                journal,
            })
        })();

        if result.is_err() {
            let _ = fs::remove_dir_all(root.join(TXN_REL));
        }
        result
    }

    /// Delete the journal (the commit point), then its backups.
    pub fn commit(self) -> Result<(), String> {
        let journal_path = self.dir.join("journal.json");
        match fs::remove_file(&journal_path) {
            Ok(()) => {}
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => {
                return Err(format!(
                    "cannot commit transaction {}: {e}",
                    journal_path.display()
                ))
            }
        }
        match fs::remove_dir_all(&self.dir) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(format!("cannot clean {}: {e}", self.dir.display())),
        }
    }

    /// Restore every backed-up path, manifest and the history length.
    pub fn rollback(self) -> Result<(), String> {
        rollback_journal(&self.root, &self.dir, &self.journal)
    }
}

/// Roll back an unfinished transaction left in `root`, if any. Returns
/// `true` when a journal was found and rolled back.
pub fn recover(root: &Path) -> Result<bool, String> {
    let dir = root.join(TXN_REL);
    if !dir.exists() {
        return Ok(false);
    }
    let journal_path = dir.join("journal.json");
    let data = match fs::read(&journal_path) {
        Ok(data) => data,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            // Crashed before the journal was published (or after commit):
            // nothing in the root was touched yet, so just drop the debris.
            let _ = fs::remove_dir_all(&dir);
            return Ok(false);
        }
        Err(e) => return Err(format!("cannot read {}: {e}", journal_path.display())),
    };
    let journal: Journal = serde_json::from_slice(&data)
        .map_err(|e| format!("corrupt transaction journal {}: {e}", journal_path.display()))?;
    rollback_journal(root, &dir, &journal)?;
    Ok(true)
}

fn rollback_journal(root: &Path, dir: &Path, journal: &Journal) -> Result<(), String> {
    let files_dir = dir.join("files");
    let manifests_dir = dir.join("manifests");
    let existing_dirs: BTreeSet<&str> = journal.existing_dirs.iter().map(String::as_str).collect();

    let mut errors: Vec<String> = Vec::new();
    for rel in &journal.paths {
        if let Err(e) = restore_file(root, &files_dir, rel, &existing_dirs) {
            errors.push(e);
        }
    }

    let installed_dir = state::installed_dir(root);
    for name in &journal.manifests {
        let file = format!("{name}.json");
        let dst = installed_dir.join(&file);
        let bak = manifests_dir.join(&file);
        let res = match fs::symlink_metadata(&bak) {
            Ok(meta) if !meta.is_dir() || meta.file_type().is_symlink() => {
                (|| -> Result<(), String> {
                    remove_non_dir(&dst)?;
                    if let Some(parent) = dst.parent() {
                        fs::create_dir_all(parent)
                            .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
                    }
                    if meta.file_type().is_symlink() {
                        let target = fs::read_link(&bak)
                            .map_err(|e| format!("cannot read link {}: {e}", bak.display()))?;
                        std::os::unix::fs::symlink(&target, &dst)
                            .map_err(|e| format!("cannot restore {}: {e}", dst.display()))
                    } else {
                        fs::copy(&bak, &dst)
                            .map_err(|e| format!("cannot restore manifest {}: {e}", dst.display()))?;
                        fs::set_permissions(&dst, meta.permissions())
                            .map_err(|e| format!("cannot restore permissions on {}: {e}", dst.display()))
                    }
                })()
            }
            Ok(_) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => remove_non_dir(&dst),
            Err(e) => Err(format!("cannot inspect backup {}: {e}", bak.display())),
        };
        if let Err(e) = res {
            errors.push(e);
        }
    }

    if let Err(e) = truncate_history(root, journal.history_len) {
        errors.push(e);
    }

    if !errors.is_empty() {
        return Err(errors.join("; "));
    }
    match fs::remove_dir_all(dir) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("cannot clean {}: {e}", dir.display())),
    }
}

fn restore_file(
    root: &Path,
    files_dir: &Path,
    rel: &str,
    existing_dirs: &BTreeSet<&str>,
) -> Result<(), String> {
    let dst = root.join(rel);
    let bak = files_dir.join(rel);
    match fs::symlink_metadata(&bak) {
        Ok(meta) => {
            remove_non_dir(&dst)?;
            if let Some(parent) = dst.parent() {
                fs::create_dir_all(parent)
                    .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
            }
            if meta.file_type().is_symlink() {
                let target = fs::read_link(&bak)
                    .map_err(|e| format!("cannot read link {}: {e}", bak.display()))?;
                std::os::unix::fs::symlink(&target, &dst)
                    .map_err(|e| format!("cannot restore {}: {e}", dst.display()))
            } else {
                fs::copy(&bak, &dst)
                    .map_err(|e| format!("cannot restore {}: {e}", dst.display()))?;
                fs::set_permissions(&dst, meta.permissions()).map_err(|e| {
                    format!("cannot restore permissions on {}: {e}", dst.display())
                })
            }
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            remove_non_dir(&dst)?;
            prune_new_dirs(root, rel, existing_dirs);
            Ok(())
        }
        Err(e) => Err(format!("cannot inspect backup {}: {e}", bak.display())),
    }
}

fn remove_non_dir(path: &Path) -> Result<(), String> {
    match fs::symlink_metadata(path) {
        Ok(meta) if !meta.is_dir() || meta.file_type().is_symlink() => {
            fs::remove_file(path).map_err(|e| format!("cannot remove {}: {e}", path.display()))
        }
        Ok(_) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("cannot inspect {}: {e}", path.display())),
    }
}

fn prune_new_dirs(root: &Path, rel: &str, existing_dirs: &BTreeSet<&str>) {
    let mut cur = Path::new(rel).parent();
    while let Some(dir) = cur {
        if dir.as_os_str().is_empty() {
            break;
        }
        if existing_dirs.contains(rel_string(dir).as_str()) {
            break;
        }
        if fs::remove_dir(root.join(dir)).is_err() {
            break;
        }
        cur = dir.parent();
    }
}

fn truncate_history(root: &Path, len: u64) -> Result<(), String> {
    let path = state::history_path(root);
    match fs::OpenOptions::new().write(true).open(&path) {
        Ok(file) => {
            let current = file
                .metadata()
                .map_err(|e| format!("cannot inspect {}: {e}", path.display()))?
                .len();
            if current > len {
                file.set_len(len)
                    .map_err(|e| format!("cannot truncate {}: {e}", path.display()))?;
            }
            Ok(())
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("cannot open {}: {e}", path.display())),
    }
}

fn rel_string(path: &Path) -> String {
    path.components()
        .filter_map(|c| match c {
            Component::Normal(part) => Some(part.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join("/")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(p: &[&str]) -> BTreeSet<String> {
        p.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn rollback_restores_files_manifests_and_history() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::create_dir_all(root.join("usr/bin")).unwrap();
        fs::create_dir_all(root.join("usr/share")).unwrap();
        fs::create_dir_all(root.join("var/lib/dive/installed")).unwrap();
        fs::write(root.join("usr/bin/tool"), b"old").unwrap();
        fs::write(
            root.join("var/lib/dive/installed/tool.json"),
            b"{\"old\":true}",
        )
        .unwrap();
        fs::write(root.join("var/lib/dive/history.jsonl"), b"old-history\n").unwrap();

        let paths = set(&["usr/bin/tool", "usr/bin/new/tool2", "usr/share/old.txt"]);
        fs::write(root.join("usr/share/old.txt"), b"keep me").unwrap();
        let txn = Transaction::begin(root, "install", &paths, &["tool".into()]).unwrap();

        // Simulate a half-applied transaction.
        fs::write(root.join("usr/bin/tool"), b"new").unwrap();
        fs::create_dir_all(root.join("usr/bin/new")).unwrap();
        fs::write(root.join("usr/bin/new/tool2"), b"brand new").unwrap();
        fs::remove_file(root.join("usr/share/old.txt")).unwrap();
        fs::write(
            root.join("var/lib/dive/installed/tool.json"),
            b"{\"new\":true}",
        )
        .unwrap();
        fs::write(root.join("var/lib/dive/history.jsonl"), b"old-history\nnew-entry\n").unwrap();

        txn.rollback().unwrap();
        assert_eq!(fs::read(root.join("usr/bin/tool")).unwrap(), b"old");
        assert_eq!(fs::read(root.join("usr/share/old.txt")).unwrap(), b"keep me");
        assert!(!root.join("usr/bin/new/tool2").exists());
        assert!(!root.join("usr/bin/new").exists());
        assert_eq!(
            fs::read(root.join("var/lib/dive/installed/tool.json")).unwrap(),
            b"{\"old\":true}"
        );
        assert_eq!(
            fs::read(root.join("var/lib/dive/history.jsonl")).unwrap(),
            b"old-history\n"
        );
        assert!(!root.join(TXN_REL).exists());
    }

    #[test]
    fn rollback_removes_new_manifests_and_keeps_preexisting_empty_dirs() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::create_dir_all(root.join("opt/empty")).unwrap();
        let paths = set(&["opt/empty/pkg/bin/tool"]);
        let txn = Transaction::begin(root, "install", &paths, &["pkg".into()]).unwrap();
        fs::create_dir_all(root.join("opt/empty/pkg/bin")).unwrap();
        fs::write(root.join("opt/empty/pkg/bin/tool"), b"x").unwrap();
        fs::create_dir_all(root.join("var/lib/dive/installed")).unwrap();
        fs::write(root.join("var/lib/dive/installed/pkg.json"), b"{}").unwrap();

        txn.rollback().unwrap();
        assert!(!root.join("opt/empty/pkg").exists());
        assert!(root.join("opt/empty").is_dir());
        assert!(!root.join("var/lib/dive/installed/pkg.json").exists());
    }

    #[test]
    fn commit_discards_backups() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        let txn = Transaction::begin(root, "remove", &set(&[]), &[]).unwrap();
        txn.commit().unwrap();
        assert!(!root.join(TXN_REL).exists());
        assert!(!recover(root).unwrap());
    }

    #[test]
    fn recover_handles_unpublished_journal() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::create_dir_all(root.join(TXN_REL).join("files")).unwrap();
        assert!(!recover(root).unwrap());
        assert!(!root.join(TXN_REL).exists());
    }
}
