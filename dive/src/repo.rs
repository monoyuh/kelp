//! Repository indexes and package fetching.
//!
//! A repository is either a local directory (a path or `file://` URL) or an
//! HTTP(S) base URL. It contains `index.json` plus one `.prg` file per package.

#[cfg(test)]
use std::collections::BTreeMap;
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

/// Built-in default mirror. Points at the `pkg-repo` branch, which CI fills
/// with binary packages on every successful main build.
pub const DEFAULT_REPO: &str = "https://raw.githubusercontent.com/monoyuh/peregrine/pkg-repo";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Package {
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub license: String,
    #[serde(default)]
    pub depends: Vec<String>,
    /// Uncompressed size of the installed files, in bytes.
    #[serde(default)]
    pub installed_size: u64,
    /// Size of the `.prg` archive, in bytes.
    #[serde(default)]
    pub package_size: u64,
    pub sha256: String,
    /// Archive location relative to the repository root (`x86_64/foo.prg`).
    pub path: String,
}

impl Package {
    pub fn label(&self) -> String {
        format!("{}-{}", self.name, self.version)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Index {
    pub format: u32,
    #[serde(default)]
    pub arch: String,
    #[serde(default)]
    pub generated: String,
    pub packages: Vec<Package>,
}

#[derive(Debug, Clone)]
pub struct Repo {
    pub base: String,
    pub local: Option<PathBuf>,
}

impl Repo {
    pub fn parse(spec: &str) -> Self {
        let spec = spec.trim().trim_end_matches('/');
        if let Some(path) = spec.strip_prefix("file://") {
            Repo {
                base: spec.to_string(),
                local: Some(PathBuf::from(path)),
            }
        } else if spec.starts_with("http://") || spec.starts_with("https://") {
            Repo {
                base: spec.to_string(),
                local: None,
            }
        } else {
            Repo {
                base: spec.to_string(),
                local: Some(PathBuf::from(spec)),
            }
        }
    }

    fn is_remote(&self) -> bool {
        self.local.is_none()
    }

    fn index_cache_path(&self, root: &Path) -> PathBuf {
        let mut hasher = Sha256::new();
        hasher.update(self.base.as_bytes());
        let key = hex::encode(&hasher.finalize()[..8]);
        root.join("var/cache/dive").join(format!("index-{key}.json"))
    }

    /// Load the index. Remote repos use the cached copy unless `refresh` is
    /// set; local repos are always read live.
    pub fn load_index(&self, root: &Path, refresh: bool) -> Result<Index, String> {
        if let Some(dir) = &self.local {
            return read_index(&dir.join("index.json"));
        }
        let cache = self.index_cache_path(root);
        if !refresh {
            if let Ok(index) = read_index(&cache) {
                return Ok(index);
            }
        }
        self.sync(root)
    }

    /// Force-refresh the index from the repository.
    pub fn sync(&self, root: &Path) -> Result<Index, String> {
        let index = if let Some(dir) = &self.local {
            read_index(&dir.join("index.json"))?
        } else {
            let url = format!("{}/index.json", self.base);
            let agent = agent();
            let response = agent
                .get(&url)
                .call()
                .map_err(|e| format!("failed to fetch {url}: {e}"))?;
            let mut body = String::new();
            response
                .into_reader()
                .take(64 * 1024 * 1024)
                .read_to_string(&mut body)
                .map_err(|e| format!("failed to read {url}: {e}"))?;
            serde_json::from_str::<Index>(&body).map_err(|e| format!("invalid index at {url}: {e}"))?
        };
        if index.format != 1 {
            return Err(format!(
                "unsupported repository format {} (expected 1)",
                index.format
            ));
        }
        if self.is_remote() {
            let cache = self.index_cache_path(root);
            if let Some(parent) = cache.parent() {
                fs::create_dir_all(parent)
                    .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
            }
            let data = serde_json::to_vec(&index).map_err(|e| e.to_string())?;
            write_atomic(&cache, &data)?;
        }
        Ok(index)
    }

    /// Download (or copy) a package archive into the content-addressed cache
    /// and verify its SHA-256 before returning the cached path.
    pub fn fetch_package(&self, pkg: &Package, root: &Path) -> Result<PathBuf, String> {
        let cache_dir = root.join("var/cache/dive/pkgs");
        fs::create_dir_all(&cache_dir)
            .map_err(|e| format!("cannot create {}: {e}", cache_dir.display()))?;
        let dest = cache_dir.join(format!("{}.prg", pkg.sha256));
        if dest.is_file() && file_sha256(&dest)? == pkg.sha256 {
            return Ok(dest);
        }

        let tmp = dest.with_extension("prg.part");
        let mut hasher = Sha256::new();
        {
            let mut out = fs::File::create(&tmp)
                .map_err(|e| format!("cannot create {}: {e}", tmp.display()))?;
            match &self.local {
                Some(dir) => {
                    let src = dir.join(&pkg.path);
                    let mut input = fs::File::open(&src)
                        .map_err(|e| format!("cannot open {}: {e}", src.display()))?;
                    copy_hashed(&mut input, &mut out, &mut hasher)?;
                }
                None => {
                    let url = format!("{}/{}", self.base, pkg.path.trim_start_matches('/'));
                    let response = agent()
                        .get(&url)
                        .call()
                        .map_err(|e| format!("failed to fetch {url}: {e}"))?;
                    let mut input = response.into_reader();
                    copy_hashed(&mut input, &mut out, &mut hasher)?;
                }
            }
            out.flush().map_err(|e| e.to_string())?;
        }
        let got = hex::encode(hasher.finalize());
        if !got.eq_ignore_ascii_case(&pkg.sha256) {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "checksum mismatch for {}: expected {}, got {}",
                pkg.label(),
                pkg.sha256,
                got
            ));
        }
        fs::rename(&tmp, &dest).map_err(|e| format!("cannot store {}: {e}", dest.display()))?;
        Ok(dest)
    }
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(600))
        .user_agent(concat!("dive/", env!("CARGO_PKG_VERSION")))
        .build()
}

fn read_index(path: &Path) -> Result<Index, String> {
    let data = fs::read(path).map_err(|e| format!("cannot read index {}: {e}", path.display()))?;
    let index: Index = serde_json::from_slice(&data)
        .map_err(|e| format!("invalid index {}: {e}", path.display()))?;
    if index.format != 1 {
        return Err(format!(
            "unsupported repository format {} in {} (expected 1)",
            index.format,
            path.display()
        ));
    }
    Ok(index)
}

fn copy_hashed(input: &mut dyn Read, out: &mut fs::File, hasher: &mut Sha256) -> Result<u64, String> {
    let mut buf = [0u8; 128 * 1024];
    let mut total = 0u64;
    loop {
        let n = input.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(|e| e.to_string())?;
        total += n as u64;
    }
    Ok(total)
}

fn file_sha256(path: &Path) -> Result<String, String> {
    let mut f = fs::File::open(path).map_err(|e| e.to_string())?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 128 * 1024];
    loop {
        let n = f.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hex::encode(hasher.finalize()))
}

fn write_atomic(path: &Path, data: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("json.part");
    fs::write(&tmp, data).map_err(|e| format!("cannot write {}: {e}", tmp.display()))?;
    fs::rename(&tmp, path).map_err(|e| format!("cannot write {}: {e}", path.display()))
}

/// Merge indexes from several repositories. Earlier repositories win when
/// they offer the same package name.
#[cfg(test)]
pub fn collect(indexes: &[Index]) -> std::collections::BTreeMap<String, Package> {
    let mut out = BTreeMap::new();
    for index in indexes {
        for pkg in &index.packages {
            out.entry(pkg.name.clone()).or_insert_with(|| pkg.clone());
        }
    }
    out
}

/// Parse a `repos.conf` file: one repository per line, `#` starts a comment.
pub fn parse_repos_conf(text: &str) -> Vec<String> {
    text.lines()
        .map(|line| line.split('#').next().unwrap_or("").trim())
        .filter(|line| !line.is_empty())
        .map(str::to_string)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    
    #[test]
    fn parses_local_and_remote_repos() {
        let local = Repo::parse("/srv/repo/");
        assert!(local.local.is_some());
        let file = Repo::parse("file:///srv/repo");
        assert_eq!(file.local.unwrap(), PathBuf::from("/srv/repo"));
        let remote = Repo::parse("https://example.org/pkgs/");
        assert!(remote.local.is_none());
        assert_eq!(remote.base, "https://example.org/pkgs");
    }

    #[test]
    fn parses_repos_conf_with_comments_and_blanks() {
        let repos = parse_repos_conf("# mirror\n/srv/repo\n\nhttps://example.org/x # backup\n");
        assert_eq!(repos, vec!["/srv/repo", "https://example.org/x"]);
    }

    #[test]
    fn earlier_repo_wins_on_duplicate_names() {
        let pkg = |name: &str, version: &str| Package {
            name: name.into(),
            version: version.into(),
            description: String::new(),
            license: String::new(),
            depends: vec![],
            installed_size: 0,
            package_size: 0,
            sha256: String::new(),
            path: String::new(),
        };
        let a = Index {
            format: 1,
            arch: "x86_64".into(),
            generated: String::new(),
            packages: vec![pkg("foo", "1"), pkg("bar", "1")],
        };
        let b = Index {
            format: 1,
            arch: "x86_64".into(),
            generated: String::new(),
            packages: vec![pkg("foo", "2"), pkg("baz", "1")],
        };
        let merged = collect(&[a, b]);
        assert_eq!(merged["foo"].version, "1");
        assert_eq!(merged.len(), 3);
    }
}
