//! Installed-package state.
//!
//! Every installed package has one JSON manifest under
//! `<root>/var/lib/dive/installed/<name>.json`. A plain directory listing is
//! the database, which keeps `dive` lock-free for readers and trivially
//! recoverable.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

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
            installed_at,
        }
    }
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
}
