//! `.prg` archive extraction and file removal.
//!
//! A `.prg` file is a zstd-compressed tar archive whose members are relative
//! to the installation root (`./usr/bin/tool`). Extraction is done in-process
//! (no `tar` subprocess) and rejects absolute or parent-traversing paths.

use std::collections::BTreeSet;
use std::fs::{self, File};
use std::io::{self, BufReader};
use std::os::unix::fs::PermissionsExt;
use std::path::{Component, Path, PathBuf};

use tar::EntryType;

/// Extract `archive` into `root`, returning the installed file paths
/// (relative to `root`, `/`-separated).
pub fn extract(archive: &Path, root: &Path) -> Result<Vec<String>, String> {
    let file = File::open(archive).map_err(|e| format!("cannot open {}: {e}", archive.display()))?;
    let decoder = zstd::stream::read::Decoder::new(BufReader::new(file))
        .map_err(|e| format!("invalid zstd stream in {}: {e}", archive.display()))?;
    let mut tar = tar::Archive::new(decoder);
    let entries = tar
        .entries()
        .map_err(|e| format!("invalid tar stream in {}: {e}", archive.display()))?;

    fs::create_dir_all(root).map_err(|e| format!("cannot create {}: {e}", root.display()))?;
    let root_canon =
        fs::canonicalize(root).map_err(|e| format!("cannot resolve {}: {e}", root.display()))?;
    let mut files = Vec::new();

    for entry in entries {
        let mut entry = entry.map_err(|e| format!("bad archive entry: {e}"))?;
        let path = entry.path().map_err(|e| format!("bad entry path: {e}"))?;
        let rel = match sanitize(&path)? {
            Some(rel) => rel,
            None => continue,
        };
        let dest = root.join(&rel);
        let kind = entry.header().entry_type();

        match kind {
            EntryType::Directory => {
                prepare_parent(&root_canon, &dest)?;
                fs::create_dir_all(&dest)
                    .map_err(|e| format!("cannot create {}: {e}", dest.display()))?;
                ensure_within_root(&root_canon, &dest)?;
            }
            EntryType::Regular | EntryType::Continuous => {
                prepare_parent(&root_canon, &dest)?;
                if fs::symlink_metadata(&dest).is_ok() {
                    if dest.is_dir() && !dest.is_symlink() {
                        return Err(format!("{} exists as a directory", dest.display()));
                    }
                    fs::remove_file(&dest)
                        .map_err(|e| format!("cannot replace {}: {e}", dest.display()))?;
                }
                let mut out = File::create(&dest)
                    .map_err(|e| format!("cannot create {}: {e}", dest.display()))?;
                io::copy(&mut entry, &mut out)
                    .map_err(|e| format!("cannot write {}: {e}", dest.display()))?;
                let mode = entry.header().mode().unwrap_or(0o644) & 0o7777;
                fs::set_permissions(&dest, fs::Permissions::from_mode(mode))
                    .map_err(|e| format!("cannot chmod {}: {e}", dest.display()))?;
                files.push(rel_string(&rel));
            }
            EntryType::Symlink => {
                let target = entry
                    .link_name()
                    .map_err(|e| format!("bad symlink target: {e}"))?
                    .ok_or_else(|| format!("symlink {} has no target", rel.display()))?
                    .into_owned();
                prepare_parent(&root_canon, &dest)?;
                if fs::symlink_metadata(&dest).is_ok() {
                    if dest.is_dir() && !dest.is_symlink() {
                        return Err(format!("{} exists as a directory", dest.display()));
                    }
                    fs::remove_file(&dest)
                        .map_err(|e| format!("cannot replace {}: {e}", dest.display()))?;
                }
                std::os::unix::fs::symlink(&target, &dest)
                    .map_err(|e| format!("cannot create symlink {}: {e}", dest.display()))?;
                files.push(rel_string(&rel));
            }
            EntryType::Link => {
                let target = entry
                    .link_name()
                    .map_err(|e| format!("bad hardlink target: {e}"))?
                    .ok_or_else(|| format!("hardlink {} has no target", rel.display()))?
                    .into_owned();
                let target_rel = sanitize(&target)?
                    .ok_or_else(|| format!("bad hardlink target {}", target.display()))?;
                prepare_parent(&root_canon, &dest)?;
                let target_path = root.join(&target_rel);
                ensure_within_root(&root_canon, &target_path)?;
                if fs::symlink_metadata(&dest).is_ok() {
                    fs::remove_file(&dest)
                        .map_err(|e| format!("cannot replace {}: {e}", dest.display()))?;
                }
                fs::hard_link(&target_path, &dest)
                    .map_err(|e| format!("cannot hardlink {}: {e}", dest.display()))?;
                files.push(rel_string(&rel));
            }
            _ => {}
        }
    }

    files.sort();
    files.dedup();
    Ok(files)
}

/// Create the parent directory of an archive entry and refuse to continue if
/// it resolves outside the installation root. A package may legitimately ship
/// a symlink such as `lib -> usr/lib`, but an archive that then writes
/// `lib/foo` through it must not be able to escape `root`.
fn prepare_parent(root_canon: &Path, dest: &Path) -> Result<(), String> {
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
        ensure_within_root(root_canon, parent)?;
    }
    Ok(())
}

fn ensure_within_root(root_canon: &Path, path: &Path) -> Result<(), String> {
    let resolved =
        fs::canonicalize(path).map_err(|e| format!("cannot resolve {}: {e}", path.display()))?;
    if !resolved.starts_with(root_canon) {
        return Err(format!(
            "refusing archive entry that resolves outside root: {} -> {}",
            path.display(),
            resolved.display()
        ));
    }
    Ok(())
}

/// List the file paths (regular files, symlinks and hardlinks) an archive
/// would install, without writing anything. Used for conflict detection
/// before a transaction touches the root.
pub fn list_files(archive: &Path) -> Result<Vec<String>, String> {
    let file = File::open(archive).map_err(|e| format!("cannot open {}: {e}", archive.display()))?;
    let decoder = zstd::stream::read::Decoder::new(BufReader::new(file))
        .map_err(|e| format!("invalid zstd stream in {}: {e}", archive.display()))?;
    let mut tar = tar::Archive::new(decoder);
    let entries = tar
        .entries()
        .map_err(|e| format!("invalid tar stream in {}: {e}", archive.display()))?;
    let mut files = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|e| format!("bad archive entry: {e}"))?;
        let path = entry.path().map_err(|e| format!("bad entry path: {e}"))?;
        let rel = match sanitize(&path)? {
            Some(rel) => rel,
            None => continue,
        };
        match entry.header().entry_type() {
            EntryType::Regular
            | EntryType::Continuous
            | EntryType::Symlink
            | EntryType::Link => files.push(rel_string(&rel)),
            _ => {}
        }
    }
    files.sort();
    files.dedup();
    Ok(files)
}

/// Remove the files of a package from `root`, skipping anything owned by a
/// still-installed package (`keep`). Empty parent directories are pruned.
/// Returns the number of files actually removed.
pub fn remove_files(root: &Path, files: &[String], keep: &BTreeSet<String>) -> u64 {
    let mut removed = 0;
    let mut candidates: Vec<PathBuf> = Vec::new();
    for rel in files {
        if keep.contains(rel) {
            continue;
        }
        let path = root.join(rel);
        match fs::symlink_metadata(&path) {
            Ok(meta) if meta.is_dir() && !meta.is_symlink() => continue,
            Ok(_) => {
                if fs::remove_file(&path).is_ok() {
                    removed += 1;
                    candidates.push(path);
                }
            }
            Err(_) => {}
        }
    }
    candidates.sort_by_key(|p| std::cmp::Reverse(p.components().count()));
    for path in candidates {
        prune_empty_parents(root, &path);
    }
    removed
}

fn prune_empty_parents(root: &Path, path: &Path) {
    let mut cur = path.parent();
    while let Some(dir) = cur {
        if dir == root || !dir.starts_with(root) {
            break;
        }
        if fs::remove_dir(dir).is_err() {
            break;
        }
        cur = dir.parent();
    }
}

/// Turn an archive path into a safe relative path. `None` means "skip this
/// entry" (e.g. `.`). Absolute paths and `..` are rejected.
fn sanitize(path: &Path) -> Result<Option<PathBuf>, String> {
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::Normal(part) => out.push(part),
            Component::CurDir => {}
            Component::ParentDir | Component::RootDir | Component::Prefix(_) => {
                return Err(format!("refusing unsafe archive path '{}'", path.display()));
            }
        }
    }
    if out.as_os_str().is_empty() {
        Ok(None)
    } else {
        Ok(Some(out))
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

    fn archive_with(files: &[(&str, &[u8])]) -> Vec<u8> {
        let mut encoder = zstd::stream::write::Encoder::new(Vec::new(), 0).unwrap();
        {
            let mut builder = tar::Builder::new(&mut encoder);
            for (path, data) in files {
                let mut header = tar::Header::new_gnu();
                header.set_size(data.len() as u64);
                header.set_mode(0o755);
                header.set_cksum();
                builder.append_data(&mut header, path, *data).unwrap();
            }
            builder.finish().unwrap();
        }
        encoder.finish().unwrap()
    }

    #[test]
    fn extracts_files_and_reports_them() {
        let tmp = tempfile::tempdir().unwrap();
        let prg = tmp.path().join("a.prg");
        fs::write(
            &prg,
            archive_with(&[("./usr/bin/hello", b"hi"), ("etc/motd", b"welcome")]),
        )
        .unwrap();
        let root = tmp.path().join("root");
        let files = extract(&prg, &root).unwrap();
        assert_eq!(files, vec!["etc/motd", "usr/bin/hello"]);
        assert_eq!(fs::read(root.join("usr/bin/hello")).unwrap(), b"hi");
        assert_eq!(fs::read(root.join("etc/motd")).unwrap(), b"welcome");
    }

    #[test]
    fn replaces_existing_files() {
        let tmp = tempfile::tempdir().unwrap();
        let prg = tmp.path().join("a.prg");
        fs::write(&prg, archive_with(&[("usr/bin/x", b"new")])).unwrap();
        let root = tmp.path().join("root");
        fs::create_dir_all(root.join("usr/bin")).unwrap();
        fs::write(root.join("usr/bin/x"), b"old").unwrap();
        extract(&prg, &root).unwrap();
        assert_eq!(fs::read(root.join("usr/bin/x")).unwrap(), b"new");
    }

    #[test]
    fn rejects_parent_traversal_and_absolute_paths() {
        for bad in ["./../evil", "/etc/evil", "usr/../../evil"] {
            let tmp = tempfile::tempdir().unwrap();
            let prg = tmp.path().join("bad.prg");
            let bytes = {
                let mut encoder = zstd::stream::write::Encoder::new(Vec::new(), 0).unwrap();
                {
                    let mut builder = tar::Builder::new(&mut encoder);
                    let mut header = tar::Header::new_gnu();
                    header.set_size(3);
                    header.set_mode(0o644);
                    {
                        // Bypass tar's own path validation to forge a hostile archive.
                        let gnu = header.as_gnu_mut().unwrap();
                        gnu.name[..bad.len()].copy_from_slice(bad.as_bytes());
                    }
                    header.set_cksum();
                    builder.append(&header, &b"bad"[..]).unwrap();
                    builder.finish().unwrap();
                }
                encoder.finish().unwrap()
            };
            fs::write(&prg, bytes).unwrap();
            let err = extract(&prg, &tmp.path().join("root")).unwrap_err();
            assert!(err.contains("unsafe archive path"), "{bad}: {err}");
        }
    }

    #[test]
    fn removal_spares_shared_files_and_prunes_empty_dirs() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path();
        fs::create_dir_all(root.join("usr/share/doc")).unwrap();
        fs::write(root.join("usr/share/doc/a"), b"a").unwrap();
        fs::write(root.join("usr/share/doc/shared"), b"s").unwrap();
        let keep: BTreeSet<String> = ["usr/share/doc/shared".to_string()].into_iter().collect();
        let files = vec![
            "usr/share/doc/a".to_string(),
            "usr/share/doc/shared".to_string(),
        ];
        assert_eq!(remove_files(root, &files, &keep), 1);
        assert!(!root.join("usr/share/doc/a").exists());
        assert!(root.join("usr/share/doc/shared").exists());
        // doc dir is not empty, so it must survive
        assert!(root.join("usr/share/doc").exists());
    }

    #[test]
    fn symlinks_are_extracted_as_symlinks() {
        let tmp = tempfile::tempdir().unwrap();
        let prg = tmp.path().join("s.prg");
        let bytes = {
            let mut encoder = zstd::stream::write::Encoder::new(Vec::new(), 0).unwrap();
            {
                let mut builder = tar::Builder::new(&mut encoder);
                let mut header = tar::Header::new_gnu();
                header.set_entry_type(EntryType::Symlink);
                header.set_size(0);
                header.set_mode(0o777);
                builder
                    .append_link(&mut header, "bin/sh", "busybox")
                    .unwrap();
                builder.finish().unwrap();
            }
            encoder.finish().unwrap()
        };
        fs::write(&prg, bytes).unwrap();
        let root = tmp.path().join("root");
        let files = extract(&prg, &root).unwrap();
        assert_eq!(files, vec!["bin/sh"]);
        let target = fs::read_link(root.join("bin/sh")).unwrap();
        assert_eq!(target, PathBuf::from("busybox"));
    }

    fn build_archive(
        build: impl FnOnce(&mut tar::Builder<&mut zstd::stream::write::Encoder<'static, Vec<u8>>>),
    ) -> Vec<u8> {
        let mut encoder = zstd::stream::write::Encoder::new(Vec::new(), 0).unwrap();
        {
            let mut builder = tar::Builder::new(&mut encoder);
            build(&mut builder);
            builder.finish().unwrap();
        }
        encoder.finish().unwrap()
    }

    fn append_symlink(
        builder: &mut tar::Builder<&mut zstd::stream::write::Encoder<'static, Vec<u8>>>,
        path: &str,
        target: &str,
    ) {
        let mut header = tar::Header::new_gnu();
        header.set_entry_type(EntryType::Symlink);
        header.set_size(0);
        header.set_mode(0o777);
        builder.append_link(&mut header, path, target).unwrap();
    }

    fn append_file(
        builder: &mut tar::Builder<&mut zstd::stream::write::Encoder<'static, Vec<u8>>>,
        path: &str,
        data: &[u8],
    ) {
        let mut header = tar::Header::new_gnu();
        header.set_size(data.len() as u64);
        header.set_mode(0o644);
        header.set_cksum();
        builder.append_data(&mut header, path, data).unwrap();
    }

    #[test]
    fn rejects_entries_through_symlinks_that_escape_root() {
        for (name, target) in [("relative", "../outside"), ("absolute", "/tmp")] {
            let tmp = tempfile::tempdir().unwrap();
            let root = tmp.path().join("root");
            fs::create_dir_all(&root).unwrap();
            let outside = tmp.path().join("outside");
            fs::create_dir_all(&outside).unwrap();
            let target = if name == "absolute" {
                outside.to_str().unwrap()
            } else {
                target
            };
            let bytes = build_archive(|builder| {
                append_symlink(builder, "escape", target);
                append_file(builder, "escape/evil", b"escaped");
            });
            let prg = tmp.path().join("escape.prg");
            fs::write(&prg, bytes).unwrap();

            let err = extract(&prg, &root).unwrap_err();
            assert!(err.contains("outside root"), "{name}: {err}");
            assert!(!outside.join("evil").exists(), "{name}: wrote outside root");
        }
    }

    #[test]
    fn rejects_directory_entries_through_escaping_symlinks() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("root");
        fs::create_dir_all(&root).unwrap();
        let outside = tmp.path().join("outside");
        fs::create_dir_all(&outside).unwrap();
        let target = outside.to_str().unwrap().to_string();
        let bytes = build_archive(|builder| {
            append_symlink(builder, "escape", &target);
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(EntryType::Directory);
            header.set_size(0);
            header.set_mode(0o755);
            header.set_cksum();
            builder
                .append_data(&mut header, "escape/newdir/", &[][..])
                .unwrap();
        });
        let prg = tmp.path().join("dir-escape.prg");
        fs::write(&prg, bytes).unwrap();

        let err = extract(&prg, &root).unwrap_err();
        assert!(err.contains("outside root"), "{err}");
        assert!(!outside.join("newdir").exists());
    }

    #[test]
    fn allows_symlinked_parents_that_stay_inside_root() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("root");
        let bytes = build_archive(|builder| {
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(EntryType::Directory);
            header.set_size(0);
            header.set_mode(0o755);
            header.set_cksum();
            builder
                .append_data(&mut header, "usr/lib/", &[][..])
                .unwrap();
            append_symlink(builder, "lib", "usr/lib");
            append_file(builder, "lib/foo", b"inside");
        });
        let prg = tmp.path().join("inside.prg");
        fs::write(&prg, bytes).unwrap();

        let files = extract(&prg, &root).unwrap();
        assert_eq!(files, vec!["lib", "lib/foo"]);
        assert_eq!(fs::read(root.join("usr/lib/foo")).unwrap(), b"inside");
    }

    #[test]
    fn rejects_hardlink_targets_outside_root() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("root");
        fs::create_dir_all(&root).unwrap();
        let outside = tmp.path().join("outside");
        fs::create_dir_all(&outside).unwrap();
        fs::write(outside.join("secret"), b"secret").unwrap();
        let target = outside.to_str().unwrap().to_string();
        let bytes = build_archive(|builder| {
            append_symlink(builder, "escape", &target);
            let mut header = tar::Header::new_gnu();
            header.set_entry_type(EntryType::Link);
            header.set_size(0);
            header.set_mode(0o644);
            builder
                .append_link(&mut header, "stolen", "escape/secret")
                .unwrap();
        });
        let prg = tmp.path().join("hardlink-escape.prg");
        fs::write(&prg, bytes).unwrap();

        let err = extract(&prg, &root).unwrap_err();
        assert!(err.contains("outside root"), "{err}");
        assert!(!root.join("stolen").exists());
    }
}
