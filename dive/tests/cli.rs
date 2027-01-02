//! End-to-end tests: build a real local repository of `.prg` archives, then
//! drive the compiled `dive` binary against a temporary root.

use std::fs;
use std::path::Path;
use std::process::{Command, Output};

use sha2::{Digest, Sha256};

struct PkgDef<'a> {
    name: &'a str,
    version: &'a str,
    description: &'a str,
    depends: &'a [&'a str],
    files: &'a [(&'a str, &'a [u8])],
}

fn build_prg(files: &[(&str, &[u8])]) -> Vec<u8> {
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

fn write_repo(repo: &Path, pkgs: &[PkgDef]) {
    let arch_dir = repo.join("x86_64");
    fs::create_dir_all(&arch_dir).unwrap();
    let mut entries = Vec::new();
    for pkg in pkgs {
        let bytes = build_prg(pkg.files);
        let sha = hex::encode(Sha256::digest(&bytes));
        let file_name = format!("{}-{}.prg", pkg.name, pkg.version);
        fs::write(arch_dir.join(&file_name), &bytes).unwrap();
        let installed_size: u64 = pkg.files.iter().map(|(_, d)| d.len() as u64).sum();
        entries.push(serde_json::json!({
            "name": pkg.name,
            "version": pkg.version,
            "description": pkg.description,
            "license": "MIT",
            "depends": pkg.depends,
            "installed_size": installed_size,
            "package_size": bytes.len(),
            "sha256": sha,
            "path": format!("x86_64/{file_name}"),
        }));
    }
    let index = serde_json::json!({
        "format": 1,
        "arch": "x86_64",
        "generated": "2026-01-01T00:00:00Z",
        "packages": entries,
    });
    fs::write(
        repo.join("index.json"),
        serde_json::to_vec_pretty(&index).unwrap(),
    )
    .unwrap();
}

fn dive(root: &Path, repo: &Path, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_dive"))
        .args(["--root", root.to_str().unwrap(), "--repo", repo.to_str().unwrap()])
        .args(args)
        .output()
        .unwrap()
}

fn stdout(out: &Output) -> String {
    String::from_utf8_lossy(&out.stdout).into_owned()
}

fn stderr(out: &Output) -> String {
    String::from_utf8_lossy(&out.stderr).into_owned()
}

fn demo_repo(repo: &Path) {
    write_repo(
        repo,
        &[
            PkgDef {
                name: "base-files",
                version: "1.0-1",
                description: "Base filesystem layout",
                depends: &[],
                files: &[
                    ("etc/motd", b"welcome to kelp\n"),
                    ("usr/share/base/shared.txt", b"shared\n"),
                ],
            },
            PkgDef {
                name: "hello",
                version: "1.0-1",
                description: "Hello world program",
                depends: &["base-files"],
                files: &[
                    ("usr/bin/hello", b"#!/bin/sh\necho hello\n"),
                    ("usr/share/base/hello.txt", b"hello data\n"),
                ],
            },
            PkgDef {
                name: "solo",
                version: "1.0-1",
                description: "Standalone package",
                depends: &[],
                files: &[("usr/bin/solo", b"solo\n")],
            },
        ],
    );
}

#[test]
fn install_resolves_dependencies_and_writes_files() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);

    let out = dive(&root, &repo, &["add", "hello"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("installed base-files 1.0-1"), "{text}");
    assert!(text.contains("installed hello 1.0-1"), "{text}");
    // dependency must come before dependent
    assert!(text.find("base-files").unwrap() < text.find("installed hello").unwrap());

    assert_eq!(
        fs::read(root.join("etc/motd")).unwrap(),
        b"welcome to kelp\n"
    );
    assert_eq!(fs::read(root.join("usr/bin/hello")).unwrap(), b"#!/bin/sh\necho hello\n");
    assert!(root.join("var/lib/dive/installed/base-files.json").is_file());
    assert!(root.join("var/lib/dive/installed/hello.json").is_file());

    // Installing again is a no-op.
    let out = dive(&root, &repo, &["add", "hello"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(stdout(&out).contains("nothing to do"), "{}", stdout(&out));

    // State is queryable.
    let out = dive(&root, &repo, &["list"]);
    let text = stdout(&out);
    assert!(text.contains("base-files") && text.contains("hello"), "{text}");
    assert!(!text.contains("solo"), "{text}");

    let out = dive(&root, &repo, &["files", "hello"]);
    let text = stdout(&out);
    assert!(text.contains("usr/bin/hello"), "{text}");
    assert!(!text.contains("etc/motd"), "{text}");
}

#[test]
fn remove_refuses_to_break_dependencies_and_cleans_up() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "hello"]).status.success());

    let out = dive(&root, &repo, &["del", "base-files"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(err.contains("hello depends on base-files"), "{err}");
    assert!(root.join("etc/motd").is_file());

    // Removing both together works.
    let out = dive(&root, &repo, &["del", "hello", "base-files"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(!root.join("usr/bin/hello").exists());
    assert!(!root.join("etc/motd").exists());
    // shared file lived in base-files only, and empty parents are pruned
    assert!(!root.join("usr/share/base").exists());
    assert!(!root.join("var/lib/dive/installed/hello.json").exists());

    let out = dive(&root, &repo, &["list"]);
    assert!(stdout(&out).contains("no packages installed"));

    let out = dive(&root, &repo, &["del", "hello"]);
    assert!(!out.status.success());
    assert!(stderr(&out).contains("not installed: hello"));
}

#[test]
fn duplicate_remove_arguments_are_deduplicated() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "solo"]).status.success());

    let out = dive(&root, &repo, &["del", "solo", "solo"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("removed 1 packages"), "{text}");
    assert!(!root.join("usr/bin/solo").exists());

    let out = dive(&root, &repo, &["history"]);
    let text = stdout(&out);
    assert_eq!(text.lines().count(), 2, "{text}");
    assert_eq!(text.matches("remove").count(), 1, "{text}");

    let out = dive(&root, &repo, &["del", "ghost", "ghost"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(err.contains("not installed: ghost\n"), "{err}");
}

#[test]
fn force_overrides_dependency_check() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "hello"]).status.success());

    let out = dive(&root, &repo, &["del", "--force", "base-files"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(!root.join("etc/motd").exists());
    assert!(root.join("usr/bin/hello").is_file());
}

#[test]
fn corrupt_archive_fails_before_installing_anything() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    // Corrupt the hello archive without touching the index. Kelp does not
    // checksum downloads, so this is caught only when the archive is opened.
    fs::write(repo.join("x86_64/hello-1.0-1.prg"), b"not a real archive").unwrap();

    let out = dive(&root, &repo, &["add", "hello"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(!err.contains("checksum mismatch"), "{err}");
    // base-files was fetched first but must not be installed either.
    assert!(!root.join("etc/motd").exists());
    assert!(!root.join("var/lib/dive/installed/base-files.json").exists());
}

#[test]
fn search_info_sync_and_clean_work() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);

    let out = dive(&root, &repo, &["search", "hello"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("hello") && text.contains("Hello world program"), "{text}");
    assert!(!text.contains("solo"), "{text}");

    let out = dive(&root, &repo, &["sync"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(stdout(&out).contains("3 packages"), "{}", stdout(&out));

    let out = dive(&root, &repo, &["info", "hello"]);
    let text = stdout(&out);
    assert!(text.contains("depends:        base-files"), "{text}");
    assert!(text.contains("status:         not installed"), "{text}");

    assert!(dive(&root, &repo, &["add", "hello"]).status.success());
    let out = dive(&root, &repo, &["info", "hello"]);
    assert!(stdout(&out).contains("status:         installed"), "{}", stdout(&out));
    assert!(stdout(&dive(&root, &repo, &["search", "hello"])).contains("[installed]"));

    // Cache holds the downloaded archives; clean removes them.
    assert!(root.join("var/cache/dive/pkgs").is_dir());
    let out = dive(&root, &repo, &["clean"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(!root.join("var/cache/dive").exists());
}

#[test]
fn upgrade_replaces_older_packages() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "hello"]).status.success());

    // Publish a new version of hello (still depending on base-files).
    write_repo(
        &repo,
        &[
            PkgDef {
                name: "base-files",
                version: "1.0-1",
                description: "Base filesystem layout",
                depends: &[],
                files: &[
                    ("etc/motd", b"welcome to kelp\n"),
                    ("usr/share/base/shared.txt", b"shared\n"),
                ],
            },
            PkgDef {
                name: "hello",
                version: "2.0-1",
                description: "Hello world program",
                depends: &["base-files"],
                files: &[
                    ("usr/bin/hello", b"#!/bin/sh\necho hello v2\n"),
                    ("usr/share/base/hello.txt", b"hello data\n"),
                ],
            },
        ],
    );

    let out = dive(&root, &repo, &["upgrade"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("upgraded hello 2.0-1"), "{text}");
    assert!(text.contains("base-files 1.0-1 is already installed"), "{text}");
    assert_eq!(
        fs::read(root.join("usr/bin/hello")).unwrap(),
        b"#!/bin/sh\necho hello v2\n"
    );

    let out = dive(&root, &repo, &["upgrade"]);
    assert!(stdout(&out).contains("all packages are up to date"), "{}", stdout(&out));
}

#[test]
fn upgrade_removes_files_dropped_by_the_new_version() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "1.0-1",
            description: "Tool",
            depends: &[],
            files: &[
                ("usr/bin/tool", b"#!/bin/sh\necho v1\n"),
                ("usr/share/tool/old.txt", b"old\n"),
            ],
        }],
    );
    assert!(dive(&root, &repo, &["add", "tool"]).status.success());
    assert!(root.join("usr/share/tool/old.txt").is_file());

    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "2.0-1",
            description: "Tool",
            depends: &[],
            files: &[("usr/bin/tool", b"#!/bin/sh\necho v2\n")],
        }],
    );
    let out = dive(&root, &repo, &["upgrade"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert_eq!(fs::read(root.join("usr/bin/tool")).unwrap(), b"#!/bin/sh\necho v2\n");
    assert!(!root.join("usr/share/tool/old.txt").exists());
    assert!(!root.join("usr/share/tool").exists()); // empty parent pruned
    let out = dive(&root, &repo, &["verify"]);
    assert!(out.status.success(), "{}", stderr(&out));
}

#[test]
fn versioned_dependency_upgrades_installed_package() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    write_repo(
        &repo,
        &[PkgDef {
            name: "lib",
            version: "1.0-1",
            description: "Library",
            depends: &[],
            files: &[("usr/lib/libx.txt", b"old\n")],
        }],
    );
    assert!(dive(&root, &repo, &["add", "lib"]).status.success());
    assert_eq!(fs::read(root.join("usr/lib/libx.txt")).unwrap(), b"old\n");

    write_repo(
        &repo,
        &[
            PkgDef {
                name: "lib",
                version: "2.0-1",
                description: "Library",
                depends: &[],
                files: &[("usr/lib/libx.txt", b"new\n")],
            },
            PkgDef {
                name: "app",
                version: "1.0-1",
                description: "Application",
                depends: &["lib>=2.0"],
                files: &[("usr/bin/app", b"app\n")],
            },
        ],
    );

    let out = dive(&root, &repo, &["add", "app"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("upgraded lib 2.0-1"), "{text}");
    assert!(text.contains("installed app 1.0-1"), "{text}");
    assert_eq!(fs::read(root.join("usr/lib/libx.txt")).unwrap(), b"new\n");

    // The versioned constraint is recorded and blocks removing lib.
    let out = dive(&root, &repo, &["del", "lib"]);
    assert!(!out.status.success());
    assert!(stderr(&out).contains("app depends on lib"), "{}", stderr(&out));
}

#[test]
fn verify_reports_missing_files_without_hashing() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "hello"]).status.success());

    let manifest = fs::read_to_string(root.join("var/lib/dive/installed/hello.json")).unwrap();
    assert!(!manifest.contains("file_hashes"), "{manifest}");
    assert!(manifest.contains("usr/bin/hello"), "{manifest}");

    let out = dive(&root, &repo, &["verify"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("ok   hello 1.0-1"), "{text}");
    assert!(text.contains("verified 4 files in 2 packages"), "{text}");

    // Contents are not hashed: changing a file is invisible to verify.
    fs::write(root.join("usr/bin/hello"), b"tampered\n").unwrap();
    let out = dive(&root, &repo, &["verify"]);
    assert!(out.status.success(), "{}", stderr(&out));

    // Missing files are still reported.
    fs::remove_file(root.join("etc/motd")).unwrap();
    let out = dive(&root, &repo, &["verify"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(err.contains("missing: etc/motd"), "{err}");
    assert!(!err.contains("modified:"), "{err}");
    assert!(err.contains("1 problem(s)"), "{err}");
}

#[test]
fn missing_package_and_unknown_command_fail_cleanly() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);

    let out = dive(&root, &repo, &["add", "ghost"]);
    assert!(!out.status.success());
    assert!(stderr(&out).contains("package 'ghost' is not in any configured repository"));

    let out = dive(&root, &repo, &["frobnicate"]);
    assert!(!out.status.success());
    assert!(stderr(&out).contains("unknown command 'frobnicate'"));
}

#[test]
fn reads_repos_from_repos_conf_when_no_repo_flag_is_given() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    fs::create_dir_all(root.join("etc/dive")).unwrap();
    fs::write(
        root.join("etc/dive/repos.conf"),
        format!("# local mirror\n{}\n", repo.display()),
    )
    .unwrap();

    let out = Command::new(env!("CARGO_BIN_EXE_dive"))
        .args(["--root", root.to_str().unwrap(), "add", "solo"])
        .output()
        .unwrap();
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(root.join("usr/bin/solo").is_file());
}

#[test]
fn history_records_install_upgrade_and_remove() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "1.0-1",
            description: "Tool",
            depends: &[],
            files: &[("usr/bin/tool", b"v1\n")],
        }],
    );
    assert!(dive(&root, &repo, &["add", "tool"]).status.success());
    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "2.0-1",
            description: "Tool",
            depends: &[],
            files: &[("usr/bin/tool", b"v2\n")],
        }],
    );
    assert!(dive(&root, &repo, &["upgrade"]).status.success());
    assert!(dive(&root, &repo, &["del", "tool"]).status.success());

    let out = dive(&root, &repo, &["history"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(text.contains("install  tool 1.0-1"), "{text}");
    assert!(text.contains("upgrade  tool 1.0-1 -> 2.0-1"), "{text}");
    assert!(text.contains("remove   tool 2.0-1"), "{text}");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 3, "{text}");
    assert!(lines[0].ends_with("UTC  install  tool 1.0-1"), "{text}");

    let out = dive(&root, &repo, &["history", "2"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let text = stdout(&out);
    assert!(!text.contains("tool 1.0-1\n"), "{text}");
    assert_eq!(text.lines().count(), 2, "{text}");

    let out = dive(&root, &repo, &["history", "nope"]);
    assert!(!out.status.success());
    assert!(stderr(&out).contains("expects a count"), "{}", stderr(&out));
}

#[test]
fn file_conflicts_between_packages_are_refused_unless_forced() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    write_repo(
        &repo,
        &[PkgDef {
            name: "a",
            version: "1.0-1",
            description: "A",
            depends: &[],
            files: &[("usr/share/common.txt", b"from a\n")],
        }],
    );
    assert!(dive(&root, &repo, &["add", "a"]).status.success());

    write_repo(
        &repo,
        &[
            PkgDef {
                name: "a",
                version: "1.0-1",
                description: "A",
                depends: &[],
                files: &[("usr/share/common.txt", b"from a\n")],
            },
            PkgDef {
                name: "b",
                version: "1.0-1",
                description: "B",
                depends: &[],
                files: &[("usr/share/common.txt", b"from b\n")],
            },
            PkgDef {
                name: "c",
                version: "1.0-1",
                description: "C",
                depends: &[],
                files: &[("usr/share/other.txt", b"c\n")],
            },
            PkgDef {
                name: "d",
                version: "1.0-1",
                description: "D",
                depends: &[],
                files: &[("usr/share/other.txt", b"d\n")],
            },
        ],
    );

    let out = dive(&root, &repo, &["add", "b"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(err.contains("owned by a, also shipped by b"), "{err}");
    assert!(err.contains("--force"), "{err}");
    assert_eq!(
        fs::read(root.join("usr/share/common.txt")).unwrap(),
        b"from a\n"
    );
    assert!(!root.join("var/lib/dive/installed/b.json").exists());

    // Collisions inside a single transaction are caught too.
    let out = dive(&root, &repo, &["add", "c", "d"]);
    assert!(!out.status.success());
    let err = stderr(&out);
    assert!(err.contains("usr/share/other.txt"), "{err}");
    assert!(!root.join("var/lib/dive/installed/c.json").exists());

    let out = dive(&root, &repo, &["add", "--force", "b"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert_eq!(
        fs::read(root.join("usr/share/common.txt")).unwrap(),
        b"from b\n"
    );
}

fn dive_crashing_after(root: &Path, repo: &Path, steps: usize, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_dive"))
        .args(["--root", root.to_str().unwrap(), "--repo", repo.to_str().unwrap()])
        .args(args)
        .env("DIVE_TEST_CRASH_AFTER", steps.to_string())
        .output()
        .unwrap()
}

#[test]
fn interrupted_install_is_rolled_back_on_next_run() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);

    let out = dive_crashing_after(&root, &repo, 1, &["add", "hello"]);
    assert!(!out.status.success());
    assert_eq!(out.status.code(), Some(86));
    // base-files was fully installed before the simulated power loss.
    assert!(root.join("etc/motd").is_file());
    assert!(root.join("var/lib/dive/installed/base-files.json").is_file());
    assert!(root.join("var/lib/dive/txn/journal.json").is_file());

    let out = dive(&root, &repo, &["list"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(stderr(&out).contains("rolled back interrupted transaction"), "{}", stderr(&out));
    assert!(stdout(&out).contains("no packages installed"), "{}", stdout(&out));
    assert!(!root.join("etc/motd").exists());
    assert!(!root.join("usr/share/base/shared.txt").exists());
    assert!(!root.join("usr/share/base").exists());
    assert!(!root.join("var/lib/dive/installed/base-files.json").exists());
    assert!(!root.join("var/lib/dive/txn").exists());
    let out = dive(&root, &repo, &["history"]);
    assert!(stdout(&out).contains("no package history"), "{}", stdout(&out));
}

#[test]
fn interrupted_upgrade_restores_previous_version_and_history() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "1.0-1",
            description: "Tool",
            depends: &[],
            files: &[
                ("usr/bin/tool", b"v1\n"),
                ("usr/share/tool/old.txt", b"old\n"),
            ],
        }],
    );
    assert!(dive(&root, &repo, &["add", "tool"]).status.success());
    write_repo(
        &repo,
        &[PkgDef {
            name: "tool",
            version: "2.0-1",
            description: "Tool",
            depends: &[],
            files: &[("usr/bin/tool", b"v2\n")],
        }],
    );

    let out = dive_crashing_after(&root, &repo, 1, &["upgrade"]);
    assert_eq!(out.status.code(), Some(86));
    // The new version was applied, but the transaction never committed.
    assert_eq!(fs::read(root.join("usr/bin/tool")).unwrap(), b"v2\n");
    assert!(!root.join("usr/share/tool/old.txt").exists());

    let out = dive(&root, &repo, &["verify"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(stderr(&out).contains("rolled back interrupted transaction"), "{}", stderr(&out));
    assert_eq!(fs::read(root.join("usr/bin/tool")).unwrap(), b"v1\n");
    assert_eq!(fs::read(root.join("usr/share/tool/old.txt")).unwrap(), b"old\n");
    let manifest =
        fs::read_to_string(root.join("var/lib/dive/installed/tool.json")).unwrap();
    assert!(manifest.contains("\"version\": \"1.0-1\""), "{manifest}");
    let out = dive(&root, &repo, &["history"]);
    let text = stdout(&out);
    assert!(text.contains("install  tool 1.0-1"), "{text}");
    assert!(!text.contains("upgrade"), "{text}");
}

#[test]
fn interrupted_remove_is_rolled_back() {
    let tmp = tempfile::tempdir().unwrap();
    let repo = tmp.path().join("repo");
    let root = tmp.path().join("root");
    demo_repo(&repo);
    assert!(dive(&root, &repo, &["add", "hello"]).status.success());

    let out = dive_crashing_after(&root, &repo, 1, &["del", "hello", "base-files"]);
    assert_eq!(out.status.code(), Some(86));
    assert!(!root.join("usr/bin/hello").exists());
    assert!(root.join("etc/motd").is_file());

    let out = dive(&root, &repo, &["list"]);
    assert!(out.status.success(), "{}", stderr(&out));
    assert!(stderr(&out).contains("rolled back interrupted transaction"), "{}", stderr(&out));
    assert!(stdout(&out).contains("base-files") && stdout(&out).contains("hello"), "{}", stdout(&out));
    assert_eq!(fs::read(root.join("usr/bin/hello")).unwrap(), b"#!/bin/sh\necho hello\n");
    assert_eq!(fs::read(root.join("etc/motd")).unwrap(), b"welcome to kelp\n");
    assert!(root.join("var/lib/dive/installed/hello.json").is_file());
    assert!(root.join("var/lib/dive/installed/base-files.json").is_file());
    let out = dive(&root, &repo, &["verify"]);
    assert!(out.status.success(), "{}", stderr(&out));
    let out = dive(&root, &repo, &["history"]);
    let text = stdout(&out);
    assert_eq!(text.lines().count(), 2, "{text}");
    assert!(!text.contains("remove"), "{text}");
}
