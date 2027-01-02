//! Repository indexes and package fetching.
//!
//! A repository is either a local directory (a path or `file://` URL) or an
//! HTTP(S) base URL. It contains `index.json` plus one `.prg` file per package.

#[cfg(test)]
use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

/// Built-in default mirror. Points at the `pkg-repo` branch, which CI fills
/// with binary packages on every successful main build.
pub const DEFAULT_REPO: &str = "https://raw.githubusercontent.com/monoyuh/kelp/pkg-repo";

/// Remote fetches (index + packages) retry transient network/HTTP failures.
const FETCH_ATTEMPTS: u32 = 5;
const FETCH_BACKOFF_MS: u64 = 500;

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

    /// Reject index metadata that would escape the cache or manifest
    /// directories when used to build paths.
    fn validate(&self) -> Result<(), String> {
        let mut chars = self.name.chars();
        let valid_name = match chars.next() {
            Some(first) if first.is_ascii_alphanumeric() => chars.all(|c| {
                c.is_ascii_alphanumeric() || matches!(c, '+' | '.' | '_' | '-')
            }),
            _ => false,
        };
        if !valid_name {
            return Err(format!("invalid package name '{}'", self.name));
        }
        if self.sha256.len() != 64 || !self.sha256.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(format!(
                "package '{}' has an invalid sha256 '{}' (expected 64 hex digits)",
                self.name, self.sha256
            ));
        }
        let mut components = Path::new(&self.path).components();
        let path_ok = !self.path.is_empty()
            && matches!(components.next(), Some(Component::Normal(_)))
            && components.all(|c| matches!(c, Component::Normal(_)));
        if !path_ok {
            return Err(format!(
                "package '{}' has an unsafe archive path '{}'",
                self.name, self.path
            ));
        }
        Ok(())
    }
}

fn validate_index(index: &Index, source: &str) -> Result<(), String> {
    for pkg in &index.packages {
        pkg.validate()
            .map_err(|e| format!("invalid repository index {source}: {e}"))?;
    }
    Ok(())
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
            let body = with_retries(&format!("fetch {url}"), || {
                let response = agent()
                    .get(&url)
                    .call()
                    .map_err(|e| format!("failed to fetch {url}: {e}"))?;
                let mut body = String::new();
                response
                    .into_reader()
                    .take(64 * 1024 * 1024)
                    .read_to_string(&mut body)
                    .map_err(|e| format!("failed to read {url}: {e}"))?;
                Ok(body)
            })?;
            serde_json::from_str::<Index>(&body).map_err(|e| format!("invalid index at {url}: {e}"))?
        };
        if index.format != 1 {
            return Err(format!(
                "unsupported repository format {} (expected 1)",
                index.format
            ));
        }
        validate_index(&index, &self.base)?;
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

    /// Download (or copy) a package archive into the cache and return its
    /// path. Kelp skips SHA-256 verification on fetch: install speed beats
    /// integrity checks, and the index hash is only used as a cache key.
    pub fn fetch_package(&self, pkg: &Package, root: &Path) -> Result<PathBuf, String> {
        let cache_dir = root.join("var/cache/dive/pkgs");
        fs::create_dir_all(&cache_dir)
            .map_err(|e| format!("cannot create {}: {e}", cache_dir.display()))?;
        let dest = cache_dir.join(format!("{}.prg", pkg.sha256));
        if dest.is_file() && cached_size_ok(&dest, pkg) {
            return Ok(dest);
        }

        let tmp = dest.with_extension("prg.part");
        match &self.local {
            Some(dir) => {
                let src = dir.join(&pkg.path);
                let copy_result = (|| -> Result<(), String> {
                    let mut input = fs::File::open(&src)
                        .map_err(|e| format!("cannot open {}: {e}", src.display()))?;
                    let mut out = fs::File::create(&tmp)
                        .map_err(|e| format!("cannot create {}: {e}", tmp.display()))?;
                    io::copy(&mut input, &mut out)
                        .map_err(|e| format!("failed to read {}: {e}", src.display()))?;
                    out.flush().map_err(|e| e.to_string())?;
                    Ok(())
                })();
                if let Err(err) = copy_result {
                    let _ = fs::remove_file(&tmp);
                    return Err(err);
                }
            }
            None => {
                let url = format!("{}/{}", self.base, pkg.path.trim_start_matches('/'));
                let fetched = with_retries(&format!("fetch {} ({})", pkg.label(), url), || {
                    let mut out = fs::File::create(&tmp)
                        .map_err(|e| format!("cannot create {}: {e}", tmp.display()))?;
                    let response = agent()
                        .get(&url)
                        .call()
                        .map_err(|e| format!("failed to fetch {url}: {e}"))?;
                    let mut input = response.into_reader();
                    io::copy(&mut input, &mut out)
                        .map_err(|e| format!("failed to read {url}: {e}"))?;
                    out.flush().map_err(|e| e.to_string())?;
                    drop(out);
                    if !cached_size_ok(&tmp, pkg) {
                        return Err(format!(
                            "incomplete download for {}: expected {} bytes",
                            pkg.label(),
                            pkg.package_size
                        ));
                    }
                    Ok(())
                });
                if let Err(err) = fetched {
                    let _ = fs::remove_file(&tmp);
                    return Err(err);
                }
            }
        }
        if !cached_size_ok(&tmp, pkg) {
            let _ = fs::remove_file(&tmp);
            return Err(format!(
                "incomplete download for {}: expected {} bytes",
                pkg.label(),
                pkg.package_size
            ));
        }
        fs::rename(&tmp, &dest).map_err(|e| format!("cannot store {}: {e}", dest.display()))?;
        Ok(dest)
    }
}

/// Check a cached/partial archive against the index size when one is known.
/// This catches truncated downloads without hashing the whole archive.
fn cached_size_ok(path: &Path, pkg: &Package) -> bool {
    if pkg.package_size == 0 {
        return true;
    }
    fs::metadata(path)
        .map(|m| m.len() == pkg.package_size)
        .unwrap_or(false)
}

fn with_retries<T, F>(what: &str, f: F) -> Result<T, String>
where
    F: FnMut() -> Result<T, String>,
{
    with_retries_delay(what, FETCH_BACKOFF_MS, f)
}

fn with_retries_delay<T, F>(what: &str, backoff_ms: u64, mut f: F) -> Result<T, String>
where
    F: FnMut() -> Result<T, String>,
{
    let mut attempt = 1u32;
    loop {
        match f() {
            Ok(value) => return Ok(value),
            Err(err) if attempt >= FETCH_ATTEMPTS => {
                return Err(format!("{err} (after {FETCH_ATTEMPTS} attempts)"));
            }
            Err(err) => {
                let delay_ms = backoff_ms << (attempt - 1);
                eprintln!(
                    "dive: warning: {what}: {err}; retrying in {:.1}s (attempt {attempt}/{FETCH_ATTEMPTS})",
                    delay_ms as f64 / 1000.0
                );
                std::thread::sleep(Duration::from_millis(delay_ms));
                attempt += 1;
            }
        }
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
    validate_index(&index, &path.display().to_string())?;
    Ok(index)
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

    #[test]
    fn index_metadata_cannot_traverse_paths() {
        let good = Package {
            name: "libstdc++".into(),
            version: "1.0-1".into(),
            description: String::new(),
            license: String::new(),
            depends: vec![],
            installed_size: 0,
            package_size: 0,
            sha256: "a".repeat(64),
            path: "x86_64/libstdc++-1.0-1.prg".into(),
        };
        let index = |pkg: &Package| Index {
            format: 1,
            arch: "x86_64".into(),
            generated: String::new(),
            packages: vec![pkg.clone()],
        };
        assert!(validate_index(&index(&good), "test").is_ok());

        for bad_name in ["../escape", "a/b", ".hidden", "-flag", ""] {
            let mut pkg = good.clone();
            pkg.name = bad_name.into();
            let err = validate_index(&index(&pkg), "test").unwrap_err();
            assert!(err.contains("invalid package name"), "{bad_name}: {err}");
        }

        let mut pkg = good.clone();
        pkg.sha256 = "../../../escape".into();
        let err = validate_index(&index(&pkg), "test").unwrap_err();
        assert!(err.contains("invalid sha256"), "{err}");

        for bad_path in ["../escape.prg", "/etc/passwd", "x86_64/../escape.prg", ""] {
            let mut pkg = good.clone();
            pkg.path = bad_path.into();
            let err = validate_index(&index(&pkg), "test").unwrap_err();
            assert!(err.contains("unsafe archive path"), "{bad_path}: {err}");
        }

        // The check is wired into index loading from disk.
        let tmp = tempfile::tempdir().unwrap();
        let mut pkg = good.clone();
        pkg.name = "../../escape".into();
        let path = tmp.path().join("index.json");
        fs::write(&path, serde_json::to_vec(&index(&pkg)).unwrap()).unwrap();
        let err = read_index(&path).unwrap_err();
        assert!(err.contains("invalid package name"), "{err}");
    }

    #[test]
    fn retry_helper_retries_until_success() {
        let mut calls = 0;
        let result = with_retries_delay("test", 0, || {
            calls += 1;
            if calls < 3 {
                Err(format!("boom {calls}"))
            } else {
                Ok(calls)
            }
        });
        assert_eq!(result.unwrap(), 3);
        assert_eq!(calls, 3);
    }

    #[test]
    fn retry_helper_gives_up_after_limit() {
        let mut calls = 0;
        let result: Result<(), String> = with_retries_delay("test", 0, || {
            calls += 1;
            Err("always broken".to_string())
        });
        let err = result.unwrap_err();
        assert_eq!(calls, FETCH_ATTEMPTS);
        assert!(err.contains("after 5 attempts"), "{err}");
    }
}
