//! dive — the Kelp Linux package manager.
//!
//! Fast, dependency-resolving binary package installs from `.prg` archives:
//! zstd-compressed tarballs fetched from local or HTTP repositories and
//! unpacked in-process. Kelp skips integrity hashing on install for speed.

mod archive;
mod repo;
mod resolve;
mod state;
mod txn;
mod version;

use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use repo::{Package, Repo, DEFAULT_REPO};
use resolve::{Mode, PlanItem};

const VERSION: &str = env!("CARGO_PKG_VERSION");

const HELP: &str = "\
dive — Kelp Linux package manager

USAGE:
    dive [OPTIONS] <COMMAND> [ARGS...]

COMMANDS:
    add, install <PKG...>   Install packages and their dependencies
    del, remove <PKG...>    Remove installed packages
    upgrade [PKG...]        Upgrade installed (or named) packages
    search [QUERY]          Search available packages
    info <PKG>              Show details about a package
    list, ls                List installed packages
    files <PKG>             List files owned by an installed package
    verify                  Check installed files still exist (no hashing)
    history [N]             Show the last N package transactions (default: all)
    sync, update            Refresh repository indexes
    clean                   Empty the download cache

OPTIONS:
    --root DIR              Operate on an alternate root filesystem
    --repo URL_OR_PATH      Use this repository (repeatable; replaces config)
    --refresh               Ignore cached indexes and refetch them
    --force                 Remove packages even if others depend on them
    -q, --quiet             Less output
    -h, --help              Show this help
    -V, --version           Show the version

Repositories are read from --repo, then $DIVE_REPO, then
<root>/etc/dive/repos.conf, then the built-in mirror.
";

#[derive(Debug, Default)]
struct Options {
    root: Option<PathBuf>,
    repos: Vec<String>,
    refresh: bool,
    force: bool,
    quiet: bool,
}

enum Command {
    Help,
    Version,
    Sync,
    Search(Option<String>),
    Info(String),
    List,
    Files(String),
    Verify,
    History(Option<usize>),
    Clean,
    Add(Vec<String>),
    Del(Vec<String>),
    Upgrade(Vec<String>),
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("dive: error: {err}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), String> {
    let (opts, cmd) = parse_args(env::args().skip(1).collect())?;
    let root = opts
        .root
        .clone()
        .or_else(|| env::var_os("DIVE_ROOT").map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from("/"));

    if !matches!(&cmd, Command::Help | Command::Version) && txn::recover(&root)? {
        eprintln!("dive: rolled back interrupted transaction");
    }

    match cmd {
        Command::Help => {
            print!("{HELP}");
            Ok(())
        }
        Command::Version => {
            println!("dive {VERSION}");
            Ok(())
        }
        Command::Sync => cmd_sync(&opts, &root),
        Command::Search(query) => cmd_search(&opts, &root, query.as_deref()),
        Command::Info(name) => cmd_info(&opts, &root, &name),
        Command::List => cmd_list(&root),
        Command::Files(name) => cmd_files(&root, &name),
        Command::Verify => cmd_verify(&opts, &root),
        Command::History(limit) => cmd_history(&root, limit),
        Command::Clean => cmd_clean(&root),
        Command::Add(names) => {
            require_args(&names, "add")?;
            cmd_install(&opts, &root, &names, Mode::Install)
        }
        Command::Del(names) => {
            require_args(&names, "del")?;
            cmd_remove(&opts, &root, &names)
        }
        Command::Upgrade(names) => cmd_install(&opts, &root, &names, Mode::Upgrade),
    }
}

fn require_args(names: &[String], cmd: &str) -> Result<(), String> {
    if names.is_empty() {
        Err(format!("'{cmd}' needs at least one package name"))
    } else {
        Ok(())
    }
}

fn parse_args(args: Vec<String>) -> Result<(Options, Command), String> {
    let mut opts = Options::default();
    let mut positional: Vec<String> = Vec::new();
    let mut it = args.into_iter();

    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--root" => {
                let v = it.next().ok_or("--root needs a directory")?;
                opts.root = Some(PathBuf::from(v));
            }
            "--repo" => {
                let v = it.next().ok_or("--repo needs a URL or path")?;
                opts.repos.push(v);
            }
            "--refresh" => opts.refresh = true,
            "--force" => opts.force = true,
            "-q" | "--quiet" => opts.quiet = true,
            "-h" | "--help" => return Ok((opts, Command::Help)),
            "-V" | "--version" => return Ok((opts, Command::Version)),
            other if other.starts_with("--root=") => {
                opts.root = Some(PathBuf::from(&other["--root=".len()..]));
            }
            other if other.starts_with("--repo=") => {
                opts.repos.push(other["--repo=".len()..].to_string());
            }
            other if other.starts_with('-') && other != "-" => {
                return Err(format!("unknown option '{other}' (see 'dive --help')"));
            }
            other => positional.push(other.to_string()),
        }
    }

    let mut pos = positional.into_iter();
    let cmd_name = pos.next().unwrap_or_else(|| "help".to_string());
    let rest: Vec<String> = pos.collect();
    let cmd = match cmd_name.as_str() {
        "help" => Command::Help,
        "version" => Command::Version,
        "sync" | "update" => Command::Sync,
        "search" => Command::Search(rest.into_iter().next()),
        "info" | "show" => Command::Info(
            rest.into_iter()
                .next()
                .ok_or("'info' needs a package name")?,
        ),
        "list" | "ls" => Command::List,
        "files" => Command::Files(
            rest.into_iter()
                .next()
                .ok_or("'files' needs a package name")?,
        ),
        "verify" | "check" => Command::Verify,
        "history" | "log" => Command::History(
            rest.into_iter()
                .next()
                .map(|n| n.parse::<usize>().map_err(|_| format!("'history' expects a count, got '{n}'")))
                .transpose()?,
        ),
        "clean" => Command::Clean,
        "add" | "install" => Command::Add(rest),
        "del" | "remove" | "rm" => Command::Del(rest),
        "upgrade" => Command::Upgrade(rest),
        other => return Err(format!("unknown command '{other}' (see 'dive --help')")),
    };
    Ok((opts, cmd))
}

// ---------------------------------------------------------------- config

fn repo_specs(opts: &Options, root: &std::path::Path) -> Vec<String> {
    if !opts.repos.is_empty() {
        return opts.repos.clone();
    }
    if let Ok(env_repos) = env::var("DIVE_REPO") {
        let list: Vec<String> = env_repos
            .split_whitespace()
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect();
        if !list.is_empty() {
            return list;
        }
    }
    let conf = root.join("etc/dive/repos.conf");
    if let Ok(text) = fs::read_to_string(&conf) {
        let list = repo::parse_repos_conf(&text);
        if !list.is_empty() {
            return list;
        }
    }
    vec![DEFAULT_REPO.to_string()]
}

struct Catalog {
    repos: Vec<Repo>,
    /// name -> (package, index of the repository that provides it)
    packages: BTreeMap<String, (Package, usize)>,
}

impl Catalog {
    fn load(opts: &Options, root: &std::path::Path) -> Result<Catalog, String> {
        let repo_specs = repo_specs(opts, root);
        let repos: Vec<Repo> = repo_specs.iter().map(|s| Repo::parse(s)).collect();
        let mut indexes = Vec::with_capacity(repos.len());
        for repo in &repos {
            indexes.push(repo.load_index(root, opts.refresh)?);
        }
        let mut packages: BTreeMap<String, (Package, usize)> = BTreeMap::new();
        for (i, index) in indexes.iter().enumerate() {
            for pkg in &index.packages {
                packages
                    .entry(pkg.name.clone())
                    .or_insert_with(|| (pkg.clone(), i));
            }
        }
        let _ = &indexes;
        Ok(Catalog { repos, packages })
    }

    fn by_name(&self) -> BTreeMap<String, Package> {
        self.packages
            .iter()
            .map(|(k, (p, _))| (k.clone(), p.clone()))
            .collect()
    }

    fn provider(&self, pkg: &Package) -> Option<&Repo> {
        self.packages
            .get(&pkg.name)
            .and_then(|(_, idx)| self.repos.get(*idx))
    }
}

// --------------------------------------------------------------- commands

fn cmd_sync(opts: &Options, root: &std::path::Path) -> Result<(), String> {
    let specs = repo_specs(opts, root);
    for spec in specs {
        let repo = Repo::parse(&spec);
        let index = repo.sync(root)?;
        if !opts.quiet {
            println!("synced {}: {} packages", repo.base, index.packages.len());
        }
    }
    Ok(())
}

fn cmd_search(opts: &Options, root: &std::path::Path, query: Option<&str>) -> Result<(), String> {
    let catalog = Catalog::load(opts, root)?;
    let installed = state::load_all(root)?;
    let needle = query.map(|q| q.to_lowercase());
    let mut rows: Vec<(&String, &Package, bool)> = Vec::new();
    for (name, (pkg, _)) in &catalog.packages {
        let matches = match &needle {
            None => true,
            Some(q) => {
                name.to_lowercase().contains(q)
                    || pkg.description.to_lowercase().contains(q)
                    || pkg.name.to_lowercase().contains(q)
            }
        };
        if matches {
            let is_installed = installed
                .get(name)
                .map(|i| i.version == pkg.version)
                .unwrap_or(false);
            rows.push((name, pkg, is_installed));
        }
    }
    if rows.is_empty() {
        match query {
            Some(q) => println!("no packages match '{q}'"),
            None => println!("no packages available"),
        }
        return Ok(());
    }
    let width = rows.iter().map(|(n, _, _)| n.len()).max().unwrap_or(4).max(4);
    let vwidth = rows
        .iter()
        .map(|(_, p, _)| p.version.len())
        .max()
        .unwrap_or(7)
        .max(7);
    if !opts.quiet {
        println!("{:<width$}  {:<vwidth$}  {}", "NAME", "VERSION", "DESCRIPTION");
    }
    for (name, pkg, is_installed) in rows {
        let flag = if is_installed { " [installed]" } else { "" };
        println!(
            "{:<width$}  {:<vwidth$}  {}{}",
            name, pkg.version, pkg.description, flag
        );
    }
    Ok(())
}

fn cmd_info(opts: &Options, root: &std::path::Path, name: &str) -> Result<(), String> {
    let installed = state::load(root, name)?;
    let catalog = Catalog::load(opts, root);
    let available = catalog
        .as_ref()
        .ok()
        .and_then(|c| c.packages.get(name).map(|(p, _)| p.clone()));

    if available.is_none() && installed.is_none() {
        return Err(format!("package '{name}' was not found"));
    }
    if let Some(pkg) = &available {
        println!("name:           {}", pkg.name);
        println!("version:        {}", pkg.version);
        if let Some(i) = &installed {
            let state = if i.version == pkg.version {
                "installed".to_string()
            } else {
                format!("installed ({})", i.version)
            };
            println!("status:         {state}");
        } else {
            println!("status:         not installed");
        }
        if !pkg.description.is_empty() {
            println!("description:    {}", pkg.description);
        }
        if !pkg.license.is_empty() {
            println!("license:        {}", pkg.license);
        }
        println!(
            "depends:        {}",
            if pkg.depends.is_empty() {
                "none".to_string()
            } else {
                pkg.depends.join(", ")
            }
        );
        println!("installed size: {}", human_size(pkg.installed_size));
        println!("package size:   {}", human_size(pkg.package_size));
        println!("sha256:         {}", pkg.sha256);
        if let Some(repo) = catalog.as_ref().ok().and_then(|c| c.provider(pkg)) {
            println!("repository:     {}", repo.base);
        }
    } else if let Some(i) = &installed {
        println!("name:           {}", i.name);
        println!("version:        {}", i.version);
        println!("status:         installed");
        if !i.description.is_empty() {
            println!("description:    {}", i.description);
        }
        println!(
            "depends:        {}",
            if i.depends.is_empty() {
                "none".to_string()
            } else {
                i.depends.join(", ")
            }
        );
        println!("installed size: {}", human_size(i.installed_size));
    }
    Ok(())
}

fn cmd_list(root: &std::path::Path) -> Result<(), String> {
    let installed = state::load_all(root)?;
    if installed.is_empty() {
        println!("no packages installed");
        return Ok(());
    }
    let width = installed.keys().map(|n| n.len()).max().unwrap_or(4).max(4);
    let vwidth = installed
        .values()
        .map(|p| p.version.len())
        .max()
        .unwrap_or(7)
        .max(7);
    println!("{:<width$}  {:<vwidth$}  {}", "NAME", "VERSION", "DESCRIPTION");
    for pkg in installed.values() {
        println!(
            "{:<width$}  {:<vwidth$}  {}",
            pkg.name, pkg.version, pkg.description
        );
    }
    Ok(())
}

fn cmd_files(root: &std::path::Path, name: &str) -> Result<(), String> {
    let pkg = state::load(root, name)?
        .ok_or_else(|| format!("package '{name}' is not installed"))?;
    for file in &pkg.files {
        println!("{file}");
    }
    Ok(())
}

fn cmd_verify(opts: &Options, root: &std::path::Path) -> Result<(), String> {
    let installed = state::load_all(root)?;
    if installed.is_empty() {
        println!("no packages installed");
        return Ok(());
    }
    let mut checked = 0usize;
    let mut problems = 0usize;
    for (name, pkg) in &installed {
        let mut pkg_problems: Vec<String> = Vec::new();
        for rel in &pkg.files {
            checked += 1;
            let path = root.join(rel);
            if fs::symlink_metadata(&path).is_err() {
                pkg_problems.push(format!("missing: {rel}"));
            }
        }
        if pkg_problems.is_empty() {
            if !opts.quiet {
                println!("ok   {name} {}", pkg.version);
            }
        } else {
            problems += pkg_problems.len();
            eprintln!("FAIL {name} {}:", pkg.version);
            for p in pkg_problems {
                eprintln!("  {p}");
            }
        }
    }
    if problems > 0 {
        return Err(format!(
            "{problems} problem(s) found while verifying {checked} files in {} packages",
            installed.len()
        ));
    }
    println!("verified {checked} files in {} packages", installed.len());
    Ok(())
}

fn format_utc(ts: u64) -> String {
    let days = (ts / 86_400) as i64;
    let secs = ts % 86_400;
    let (year, month, day) = civil_from_days(days);
    format!(
        "{year:04}-{month:02}-{day:02} {:02}:{:02}:{:02} UTC",
        secs / 3600,
        (secs % 3600) / 60,
        secs % 60
    )
}

/// Convert days since 1970-01-01 to a proleptic Gregorian (year, month, day).
fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let year = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if month <= 2 { year + 1 } else { year }, month, day)
}

fn cmd_history(root: &std::path::Path, limit: Option<usize>) -> Result<(), String> {
    let entries = state::load_history(root)?;
    if entries.is_empty() {
        println!("no package history");
        return Ok(());
    }
    let start = match limit {
        Some(n) => entries.len().saturating_sub(n),
        None => 0,
    };
    for entry in &entries[start..] {
        let detail = match (entry.action.as_str(), &entry.previous) {
            ("upgrade", Some(from)) => format!("{} {} -> {}", entry.name, from, entry.version),
            _ => format!("{} {}", entry.name, entry.version),
        };
        println!("{}  {:<8} {}", format_utc(entry.at), entry.action, detail);
    }
    Ok(())
}

fn cmd_clean(root: &std::path::Path) -> Result<(), String> {
    let cache = root.join("var/cache/dive");
    match fs::remove_dir_all(&cache) {
        Ok(()) => {
            println!("cleaned {}", cache.display());
            Ok(())
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            println!("cache is already empty");
            Ok(())
        }
        Err(e) => Err(format!("cannot clean {}: {e}", cache.display())),
    }
}

fn cmd_install(
    opts: &Options,
    root: &std::path::Path,
    requested: &[String],
    mode: Mode,
) -> Result<(), String> {
    let started = Instant::now();
    let installed = state::load_all(root)?;
    let catalog = Catalog::load(opts, root)?;

    let names: Vec<String> = match mode {
        Mode::Upgrade if requested.is_empty() => installed.keys().cloned().collect(),
        _ => requested.to_vec(),
    };
    if names.is_empty() {
        println!("no packages installed; nothing to upgrade");
        return Ok(());
    }

    let available = catalog.by_name();
    let plan = resolve::resolve(&names, &installed, &available, mode)?;

    let mut to_install: Vec<(&Package, &Repo)> = Vec::new();
    for item in &plan {
        match item {
            PlanItem::Install(pkg) => {
                let repo = catalog
                    .provider(pkg)
                    .ok_or_else(|| format!("no repository provides {}", pkg.label()))?;
                to_install.push((pkg, repo));
            }
            PlanItem::Skip { name, version } => {
                if !opts.quiet {
                    println!("  {name} {version} is already installed");
                }
            }
        }
    }
    if to_install.is_empty() {
        match mode {
            Mode::Upgrade => println!("all packages are up to date"),
            Mode::Install => println!("nothing to do"),
        }
        return Ok(());
    }

    // Fetch every archive before touching the root so a download failure
    // leaves the system untouched. No checksum verification is done.
    let mut fetched: Vec<(PathBuf, &Package, &Repo)> = Vec::with_capacity(to_install.len());
    for (pkg, repo) in &to_install {
        if !opts.quiet {
            println!(
                "fetch {} {} ({})",
                pkg.name,
                pkg.version,
                human_size(pkg.package_size)
            );
        }
        let path = repo.fetch_package(pkg, root)?;
        fetched.push((path, pkg, repo));
    }

    // Reject path collisions before touching the root: a package must not
    // silently overwrite a file owned by another installed package (or by
    // another package in the same transaction).
    let installing: BTreeSet<&str> = to_install.iter().map(|(p, _)| p.name.as_str()).collect();
    let mut owners: BTreeMap<String, String> = BTreeMap::new();
    for (name, pkg) in &installed {
        if installing.contains(name.as_str()) {
            continue;
        }
        for file in &pkg.files {
            owners.insert(file.clone(), name.clone());
        }
    }
    let mut conflicts: Vec<(String, String, String)> = Vec::new();
    let mut listed_files: Vec<Vec<String>> = Vec::with_capacity(fetched.len());
    for (archive_path, pkg, _repo) in &fetched {
        let files = archive::list_files(archive_path)?;
        for file in &files {
            if let Some(owner) = owners.get(file) {
                conflicts.push((file.clone(), owner.clone(), pkg.name.clone()));
            } else {
                owners.insert(file.clone(), pkg.name.clone());
            }
        }
        listed_files.push(files);
    }
    if !conflicts.is_empty() && !opts.force {
        let mut msg = String::from("refusing to overwrite files owned by other packages:");
        for (file, owner, new_pkg) in conflicts.iter().take(20) {
            msg.push_str(&format!(
                "\n  {file} is owned by {owner}, also shipped by {new_pkg}"
            ));
        }
        if conflicts.len() > 20 {
            msg.push_str(&format!("\n  ... and {} more", conflicts.len() - 20));
        }
        msg.push_str("\npass --force to install anyway");
        return Err(msg);
    }
    if !conflicts.is_empty() && !opts.quiet {
        eprintln!(
            "dive: warning: overwriting {} conflicting file(s) due to --force",
            conflicts.len()
        );
    }

    let mut touched: BTreeSet<String> = BTreeSet::new();
    for (i, (_archive_path, pkg, _repo)) in fetched.iter().enumerate() {
        touched.extend(listed_files[i].iter().cloned());
        if let Some(previous) = installed.get(&pkg.name) {
            touched.extend(previous.files.iter().cloned());
        }
    }
    let manifests: Vec<String> = fetched.iter().map(|(_, pkg, _)| pkg.name.clone()).collect();
    let transaction = txn::Transaction::begin(root, "install", &touched, &manifests)?;

    let mut installed_count = 0usize;
    let mut bytes = 0u64;
    let now = unix_now();
    let body = (|| -> Result<(), String> {
        for (archive_path, pkg, _repo) in &fetched {
            let previous_version = installed.get(&pkg.name).map(|p| p.version.clone());
            let files = archive::extract(archive_path, root)
                .map_err(|e| format!("failed to install {}: {e}", pkg.label()))?;
            // Upgrading over an installed package: drop files that the old
            // version owned but the new one no longer ships (unless another
            // installed package also owns them).
            if let Some(previous) = installed.get(&pkg.name) {
                let new_files: BTreeSet<String> = files.iter().cloned().collect();
                let stale: Vec<String> = previous
                    .files
                    .iter()
                    .filter(|f| !new_files.contains(*f))
                    .cloned()
                    .collect();
                if !stale.is_empty() {
                    let mut keep: BTreeSet<String> = BTreeSet::new();
                    for (other_name, other) in &installed {
                        if other_name != &pkg.name {
                            keep.extend(other.files.iter().cloned());
                        }
                    }
                    archive::remove_files(root, &stale, &keep);
                }
            }
            let manifest = state::Installed::from_package(pkg, files, now);
            state::save(root, &manifest)?;
            state::append_history(
                root,
                &state::HistoryEntry {
                    at: now,
                    action: if previous_version.is_some() { "upgrade" } else { "install" }.into(),
                    name: pkg.name.clone(),
                    version: pkg.version.clone(),
                    previous: previous_version.clone(),
                },
            )?;
            installed_count += 1;
            bytes += pkg.package_size;
            if !opts.quiet {
                // `add` can upgrade an installed package to satisfy a versioned
                // dependency, so report by prior state rather than by mode.
                let verb = if previous_version.is_some() {
                    "upgraded"
                } else {
                    "installed"
                };
                println!("{verb} {} {}", pkg.name, pkg.version);
            }
            crash_point(installed_count);
        }
        Ok(())
    })();
    if let Err(err) = body {
        return match transaction.rollback() {
            Ok(()) => Err(format!("{err} (transaction rolled back)")),
            Err(rb) => Err(format!("{err}; rollback failed: {rb}")),
        };
    }
    transaction.commit()?;

    if !opts.quiet {
        let verb = match mode {
            Mode::Install => "installed",
            Mode::Upgrade => "upgraded",
        };
        println!(
            "{verb} {installed_count} package{} ({}) in {:.2}s",
            if installed_count == 1 { "" } else { "s" },
            human_size(bytes),
            started.elapsed().as_secs_f64()
        );
    }
    Ok(())
}

fn cmd_remove(opts: &Options, root: &std::path::Path, names: &[String]) -> Result<(), String> {
    let installed = state::load_all(root)?;
    // `dive del foo foo` must treat repeated names as one package: otherwise
    // the package is counted twice and its removal recorded twice in history.
    let mut unique: Vec<String> = Vec::new();
    for name in names {
        if !unique.contains(name) {
            unique.push(name.clone());
        }
    }
    let names = &unique;
    let missing: Vec<&String> = names
        .iter()
        .filter(|n| !installed.contains_key(*n))
        .collect();
    if !missing.is_empty() {
        return Err(format!(
            "not installed: {}",
            missing
                .iter()
                .map(|s| s.as_str())
                .collect::<Vec<_>>()
                .join(", ")
        ));
    }

    let blockers = resolve::reverse_dependants(names, &installed);
    if !blockers.is_empty() && !opts.force {
        let mut msg = String::from("refusing to remove packages that others depend on:\n");
        for (dependant, dep) in &blockers {
            msg.push_str(&format!("  {dependant} depends on {dep}\n"));
        }
        msg.push_str("remove them together or pass --force");
        return Err(msg);
    }

    // Files still owned by other installed packages must survive.
    let mut keep: BTreeSet<String> = BTreeSet::new();
    for (name, pkg) in &installed {
        if !names.iter().any(|n| n == name) {
            keep.extend(pkg.files.iter().cloned());
        }
    }

    let mut touched: BTreeSet<String> = BTreeSet::new();
    for name in names {
        touched.extend(installed[name].files.iter().cloned());
    }
    let transaction = txn::Transaction::begin(root, "remove", &touched, names)?;

    let mut removed_pkgs = 0usize;
    let mut removed_files = 0u64;
    let body = (|| -> Result<(), String> {
        for name in names {
            let pkg = &installed[name];
            let count = archive::remove_files(root, &pkg.files, &keep);
            state::remove(root, name)?;
            state::append_history(
                root,
                &state::HistoryEntry {
                    at: unix_now(),
                    action: "remove".into(),
                    name: pkg.name.clone(),
                    version: pkg.version.clone(),
                    previous: None,
                },
            )?;
            removed_pkgs += 1;
            removed_files += count;
            if !opts.quiet {
                println!("removed {} {} ({} files)", pkg.name, pkg.version, count);
            }
            crash_point(removed_pkgs);
        }
        Ok(())
    })();
    if let Err(err) = body {
        return match transaction.rollback() {
            Ok(()) => Err(format!("{err} (transaction rolled back)")),
            Err(rb) => Err(format!("{err}; rollback failed: {rb}")),
        };
    }
    transaction.commit()?;
    if !opts.quiet {
        println!("removed {removed_pkgs} packages, {removed_files} files");
    }
    Ok(())
}

// --------------------------------------------------------------- helpers

/// Debug-only fault injection for the crash-recovery tests: exit hard after
/// `DIVE_TEST_CRASH_AFTER` committed package steps, leaving the journal on
/// disk as a power loss would.
#[cfg(debug_assertions)]
fn crash_point(step: usize) {
    if let Ok(value) = env::var("DIVE_TEST_CRASH_AFTER") {
        if let Ok(after) = value.parse::<usize>() {
            if step >= after {
                use std::io::Write;
                let _ = std::io::stdout().flush();
                std::process::exit(86);
            }
        }
    }
}

#[cfg(not(debug_assertions))]
fn crash_point(_step: usize) {}

fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn human_size(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KiB", "MiB", "GiB", "TiB"];
    if bytes < 1024 {
        return format!("{bytes} B");
    }
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1024.0 && unit < UNITS.len() - 1 {
        value /= 1024.0;
        unit += 1;
    }
    format!("{value:.1} {}", UNITS[unit])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_sizes() {
        assert_eq!(human_size(0), "0 B");
        assert_eq!(human_size(1023), "1023 B");
        assert_eq!(human_size(1024), "1.0 KiB");
        assert_eq!(human_size(1024 * 1024), "1.0 MiB");
        assert_eq!(human_size(3 * 1024 * 1024 * 1024 / 2), "1.5 GiB");
    }

    #[test]
    fn formats_utc_timestamps() {
        assert_eq!(format_utc(0), "1970-01-01 00:00:00 UTC");
        assert_eq!(format_utc(1_700_000_000), "2023-11-14 22:13:20 UTC");
        assert_eq!(format_utc(1_767_225_600), "2026-01-01 00:00:00 UTC");
        // leap day
        assert_eq!(format_utc(1_709_164_800), "2024-02-29 00:00:00 UTC");
    }

    #[test]
    fn parses_options_and_commands() {
        let (opts, cmd) = parse_args(vec![
            "--root".into(),
            "/tmp/r".into(),
            "--repo=/srv/repo".into(),
            "add".into(),
            "hello".into(),
            "world".into(),
        ])
        .unwrap();
        assert_eq!(opts.root, Some(PathBuf::from("/tmp/r")));
        assert_eq!(opts.repos, vec!["/srv/repo"]);
        assert!(matches!(cmd, Command::Add(names) if names == vec!["hello", "world"]));

        let (_, cmd) = parse_args(vec!["del".into(), "--force".into(), "a".into()]).unwrap();
        assert!(matches!(cmd, Command::Del(names) if names == vec!["a"]));

        assert!(parse_args(vec!["frobnicate".into()]).is_err());
        assert!(parse_args(vec!["add".into(), "--bogus".into()]).is_err());
    }
}
