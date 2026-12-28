//! Installed-package state.
//!
//! Every installed package has one JSON manifest under
//! `<root>/var/lib/dive/installed/<name>.json`. A plain directory listing is
//! the database, which keeps `dive` lock-free for readers and trivially
//! recoverable.

use std::collections::BTreeMap;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::repo::Package;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Installed {
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub license: String,
    #[serde(default)]
    pub depends: Vec<String>,
    #[serde(default)]
    pub installed_size: u64,
    #[serde(default)]
    pub package_size: u64,
    pub sha256: String,
    #[serde(default)]
    pub path: String,
    /// Paths relative to the installation root, as written by the archive.
    #[serde(default)]
    pub files: Vec<String>,
    /// SHA-256 of each regular file at installation time, keyed by relative
    /// path. Absent in manifests written before `dive verify` existed.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub file_hashes: BTreeMap<String, String>,
    /// Unix timestamp (seconds) of installation.
    pub installed_at: u64,
}

impl Installed {
    pub fn from_package(pkg: &Package, files: Vec<String>, installed_at: u64) -> Self {
        Installed {
            name: pkg.name.clone(),
            version: pkg.version.clone(),
            description: pkg.description.clone(),
            license: pkg.license.clone(),
            depends: pkg.depends.clone(),
            installed_size: pkg.installed_size,
            package_size: pkg.package_size,
            sha256: pkg.sha256.clone(),
            path: pkg.path.clone(),
            files,
            file_hashes: BTreeMap::new(),
            installed_at,
        }
    }
}

/// SHA-256 of a single file on disk, as lowercase hex.
pub fn hash_file(path: &Path) -> Result<String, String> {
    let mut file = fs::File::open(path).map_err(|e| format!("cannot read {}: {e}", path.display()))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    loop {
        let n = file
            .read(&mut buf)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hex::encode(hasher.finalize()))
}

/// Record SHA-256 hashes for the regular files of a freshly installed package.
pub fn hash_installed_files(root: &Path, files: &[String]) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    for rel in files {
        let path = root.join(rel);
        match fs::symlink_metadata(&path) {
            Ok(meta) if meta.file_type().is_file() => {
                if let Ok(hash) = hash_file(&path) {
                    out.insert(rel.clone(), hash);
                }
            }
            _ => {}
        }
    }
    out
}

/// One recorded package transaction (`var/lib/dive/history.jsonl`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct HistoryEntry {
    /// Unix timestamp (seconds) of the change.
    pub at: u64,
    /// `install`, `upgrade` or `remove`.
    pub action: String,
    pub name: String,
    /// Version installed (or removed).
    pub version: String,
    /// Version replaced on upgrade.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub previous: Option<String>,
}

pub fn history_path(root: &Path) -> PathBuf {
    root.join("var/lib/dive/history.jsonl")
}

pub fn append_history(root: &Path, entry: &HistoryEntry) -> Result<(), String> {
    use std::io::Write;
    let path = history_path(root);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
    }
    let mut line = serde_json::to_string(entry).map_err(|e| e.to_string())?;
    line.push('\n');
    let mut file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)
        .map_err(|e| format!("cannot open {}: {e}", path.display()))?;
    file.write_all(line.as_bytes())
        .map_err(|e| format!("cannot write {}: {e}", path.display()))
}

pub fn load_history(root: &Path) -> Result<Vec<HistoryEntry>, String> {
    let path = history_path(root);
    let text = match fs::read_to_string(&path) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(format!("cannot read {}: {e}", path.display())),
    };
    let mut out = Vec::new();
    for (i, line) in text.lines().enumerate() {
        if line.trim().is_empty() {
            continue;
        }
        let entry: HistoryEntry = serde_json::from_str(line)
            .map_err(|e| format!("corrupt history {}:{}: {e}", path.display(), i + 1))?;
        out.push(entry);
    }
    Ok(out)
}

pub fn installed_dir(root: &Path) -> PathBuf {
    root.join("var/lib/dive/installed")
}

pub fn load_all(root: &Path) -> Result<BTreeMap<String, Installed>, String> {
    let dir = installed_dir(root);
    let mut out = BTreeMap::new();
    let entries = match fs::read_dir(&dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(out),
        Err(e) => return Err(format!("cannot read {}: {e}", dir.display())),
    };
    for entry in entries {
        let entry = entry.map_err(|e| format!("cannot read {}: {e}", dir.display()))?;
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") {
            continue;
        }
        let data = fs::read(&path).map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        let pkg: Installed = serde_json::from_slice(&data)
            .map_err(|e| format!("corrupt manifest {}: {e}", path.display()))?;
        out.insert(pkg.name.clone(), pkg);
    }
    Ok(out)
}

pub fn load(root: &Path, name: &str) -> Result<Option<Installed>, String> {
    let path = installed_dir(root).join(format!("{name}.json"));
    match fs::read(&path) {
        Ok(data) => {
            let pkg = serde_json::from_slice(&data)
                .map_err(|e| format!("corrupt manifest {}: {e}", path.display()))?;
            Ok(Some(pkg))
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("cannot read {}: {e}", path.display())),
    }
}

pub fn save(root: &Path, pkg: &Installed) -> Result<(), String> {
    let dir = installed_dir(root);
    fs::create_dir_all(&dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
    let path = dir.join(format!("{}.json", pkg.name));
    let tmp = path.with_extension("json.part");
    let data = serde_json::to_vec_pretty(pkg).map_err(|e| e.to_string())?;
    fs::write(&tmp, data).map_err(|e| format!("cannot write {}: {e}", tmp.display()))?;
    fs::rename(&tmp, &path).map_err(|e| format!("cannot write {}: {e}", path.display()))
}

pub fn remove(root: &Path, name: &str) -> Result<(), String> {
    let path = installed_dir(root).join(format!("{name}.json"));
    match fs::remove_file(&path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(format!("cannot remove {}: {e}", path.display())),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pkg(name: &str) -> Package {
        Package {
            name: name.into(),
            version: "1.0-1".into(),
            description: "test".into(),
            license: "MIT".into(),
            depends: vec![],
            installed_size: 3,
            package_size: 2,
            sha256: "abc".into(),
            path: format!("x86_64/{name}.prg"),
        }
    }

    #[test]
    fn round_trips_manifests_in_a_custom_root() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        assert!(load_all(root).unwrap().is_empty());

        let installed = Installed::from_package(&pkg("hello"), vec!["usr/bin/hello".into()], 42);
        save(root, &installed).unwrap();
        save(root, &Installed::from_package(&pkg("world"), vec![], 43)).unwrap();

        let all = load_all(root).unwrap();
        assert_eq!(all.len(), 2);
        assert_eq!(all["hello"].files, vec!["usr/bin/hello"]);
        assert_eq!(load(root, "hello").unwrap().unwrap().installed_at, 42);
        assert!(load(root, "missing").unwrap().is_none());

        remove(root, "hello").unwrap();
        assert!(load(root, "hello").unwrap().is_none());
        assert_eq!(load_all(root).unwrap().len(), 1);
        remove(root, "hello").unwrap(); // idempotent
    }

    #[test]
    fn appends_and_reads_history() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        assert!(load_history(root).unwrap().is_empty());
        let first = HistoryEntry {
            at: 100,
            action: "install".into(),
            name: "hello".into(),
            version: "1.0-1".into(),
            previous: None,
        };
        let second = HistoryEntry {
            at: 200,
            action: "upgrade".into(),
            name: "hello".into(),
            version: "2.0-1".into(),
            previous: Some("1.0-1".into()),
        };
        append_history(root, &first).unwrap();
        append_history(root, &second).unwrap();
        let entries = load_history(root).unwrap();
        assert_eq!(entries, vec![first, second]);
    }
}
