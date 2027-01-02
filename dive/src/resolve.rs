//! Dependency resolution.
//!
//! The resolver is deliberately small and deterministic: a depth-first walk
//! over the dependency graph, emitting dependencies before dependents. It
//! refuses missing packages, unsatisfied version constraints and dependency
//! cycles with an explicit path.
//!
//! A dependency entry is either a bare package name (`glibc`) or a name with
//! a version constraint (`glibc>=2.44`, `libfoo=1.2`, `bar<3`). Versions are
//! ordered with the dpkg-style comparison in [`crate::version`].

use std::cmp::Ordering;
use std::collections::BTreeMap;
use std::fmt;

use crate::repo::Package;
use crate::state::Installed;
use crate::version;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PlanItem {
    /// Package must be installed (or upgraded to this version).
    Install(Package),
    /// Requested package is already installed at the newest version.
    Skip { name: String, version: String },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    /// Install only missing packages; an installed package satisfies a bare
    /// dependency. A versioned dependency may still upgrade it.
    Install,
    /// Also replace installed packages when the repository has a newer
    /// version. Never downgrades.
    Upgrade,
}

/// A version comparison operator in a dependency constraint.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Op {
    Eq,
    Ge,
    Le,
    Gt,
    Lt,
}

impl fmt::Display for Op {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Op::Eq => "=",
            Op::Ge => ">=",
            Op::Le => "<=",
            Op::Gt => ">",
            Op::Lt => "<",
        })
    }
}

/// A parsed dependency: package name plus an optional version constraint.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Dep {
    pub name: String,
    pub op: Option<(Op, String)>,
}

impl Dep {
    pub fn parse(spec: &str) -> Result<Dep, String> {
        let spec = spec.trim();
        if spec.is_empty() {
            return Err("empty dependency".to_string());
        }
        let bytes = spec.as_bytes();
        let mut found = None;
        let mut i = 0;
        while i < bytes.len() {
            let (op, len) = match bytes[i] {
                b'>' if bytes.get(i + 1) == Some(&b'=') => (Op::Ge, 2),
                b'<' if bytes.get(i + 1) == Some(&b'=') => (Op::Le, 2),
                b'>' => (Op::Gt, 1),
                b'<' => (Op::Lt, 1),
                b'=' => (Op::Eq, 1),
                _ => {
                    i += 1;
                    continue;
                }
            };
            found = Some((i, op, len));
            break;
        }
        match found {
            None => {
                if spec.bytes().any(|b| b.is_ascii_whitespace()) {
                    return Err(format!("invalid dependency '{spec}': unexpected whitespace"));
                }
                Ok(Dep {
                    name: spec.to_string(),
                    op: None,
                })
            }
            Some((idx, op, len)) => {
                let name = spec[..idx].trim();
                let version = spec[idx + len..].trim();
                if name.is_empty() {
                    return Err(format!("invalid dependency '{spec}': missing package name"));
                }
                if version.is_empty() {
                    return Err(format!("invalid dependency '{spec}': missing version"));
                }
                if name.bytes().any(|b| b.is_ascii_whitespace())
                    || version.bytes().any(|b| b.is_ascii_whitespace())
                {
                    return Err(format!("invalid dependency '{spec}': unexpected whitespace"));
                }
                Ok(Dep {
                    name: name.to_string(),
                    op: Some((op, version.to_string())),
                })
            }
        }
    }

    /// Does `candidate` satisfy this dependency's constraint?
    pub fn satisfies(&self, candidate: &str) -> bool {
        let Some((op, want)) = &self.op else {
            return true;
        };
        let ord = version::compare(candidate, want);
        match op {
            Op::Eq => ord == Ordering::Equal,
            Op::Ge => ord != Ordering::Less,
            Op::Le => ord != Ordering::Greater,
            Op::Gt => ord == Ordering::Greater,
            Op::Lt => ord == Ordering::Less,
        }
    }

    pub fn bare(name: &str) -> Dep {
        Dep {
            name: name.to_string(),
            op: None,
        }
    }
}

impl fmt::Display for Dep {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match &self.op {
            None => write!(f, "{}", self.name),
            Some((op, version)) => write!(f, "{}{}{}", self.name, op, version),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mark {
    Visiting,
    Done,
}

struct Resolver<'a> {
    installed: &'a BTreeMap<String, Installed>,
    available: &'a BTreeMap<String, Package>,
    mode: Mode,
    marks: BTreeMap<String, Mark>,
    /// Version chosen for each visited package (installed version when kept,
    /// repository version when installed).
    chosen: BTreeMap<String, String>,
    plan: Vec<PlanItem>,
    stack: Vec<String>,
}

impl<'a> Resolver<'a> {
    fn context_parent(&self) -> Option<&str> {
        self.stack.last().map(String::as_str)
    }

    fn visit(&mut self, dep: &Dep) -> Result<(), String> {
        let name = dep.name.as_str();
        match self.marks.get(name) {
            Some(Mark::Done) => {
                let chosen = self.chosen.get(name).cloned().unwrap_or_default();
                if dep.satisfies(&chosen) {
                    return Ok(());
                }
                // A later dependent may demand a newer version than an
                // earlier bare dependency selected from the installed set.
                // If the repository has a suitable candidate, upgrade the
                // planned Skip in place; dependency order stays valid.
                // Never swap in an older or equal repository version: that
                // would silently downgrade what is already installed.
                if let Some(candidate) = self.available.get(name) {
                    let is_newer =
                        version::compare(&candidate.version, &chosen) == Ordering::Greater;
                    if is_newer && dep.satisfies(&candidate.version) {
                        if let Some(slot) = self.plan.iter_mut().find(|item| {
                            matches!(item, PlanItem::Skip { name: n, .. } if n == name)
                        }) {
                            *slot = PlanItem::Install(candidate.clone());
                            self.chosen
                                .insert(name.to_string(), candidate.version.clone());
                            return Ok(());
                        }
                    }
                }
                return Err(format!(
                    "package '{name}' {chosen} does not satisfy '{dep}'{}",
                    self.parent_suffix()
                ));
            }
            Some(Mark::Visiting) => {
                let start = self.stack.iter().position(|n| n == name).unwrap_or(0);
                let mut cycle = self.stack[start..].to_vec();
                cycle.push(name.to_string());
                return Err(format!("dependency cycle: {}", cycle.join(" -> ")));
            }
            None => {}
        }

        let candidate = self.available.get(name).ok_or_else(|| {
            if let Some(parent) = self.stack.last() {
                format!(
                    "package '{name}' (required by '{parent}') is not in any configured repository"
                )
            } else {
                format!("package '{name}' is not in any configured repository")
            }
        })?;

        if !dep.satisfies(&candidate.version) {
            return Err(format!(
                "package '{}' does not satisfy '{}'{}",
                candidate.label(),
                dep,
                self.parent_suffix()
            ));
        }

        self.marks.insert(name.to_string(), Mark::Visiting);
        self.stack.push(name.to_string());

        // Dependencies are needed whether or not this package itself is new.
        for raw in &candidate.depends {
            let child = Dep::parse(raw).map_err(|e| {
                format!("package '{}' has an invalid dependency: {e}", candidate.label())
            })?;
            self.visit(&child)?;
        }

        self.stack.pop();
        self.marks.insert(name.to_string(), Mark::Done);

        let keep_installed = match self.installed.get(name) {
            None => None,
            Some(cur) => {
                let constraint_ok = dep.satisfies(&cur.version);
                let version_ok = match self.mode {
                    Mode::Install => true,
                    Mode::Upgrade => {
                        version::compare(&cur.version, &candidate.version) != Ordering::Less
                    }
                };
                (constraint_ok && version_ok).then(|| cur.version.clone())
            }
        };
        if let Some(version) = keep_installed {
            self.chosen.insert(name.to_string(), version.clone());
            self.plan.push(PlanItem::Skip {
                name: name.to_string(),
                version,
            });
        } else {
            self.chosen
                .insert(name.to_string(), candidate.version.clone());
            self.plan.push(PlanItem::Install(candidate.clone()));
        }
        Ok(())
    }

    fn parent_suffix(&self) -> String {
        match self.context_parent() {
            Some(parent) => format!(" (required by '{parent}')"),
            None => String::new(),
        }
    }
}

/// Compute an ordered install plan for `requested`.
pub fn resolve(
    root_requested: &[String],
    installed: &BTreeMap<String, Installed>,
    available: &BTreeMap<String, Package>,
    mode: Mode,
) -> Result<Vec<PlanItem>, String> {
    let mut resolver = Resolver {
        installed,
        available,
        mode,
        marks: BTreeMap::new(),
        chosen: BTreeMap::new(),
        plan: Vec::new(),
        stack: Vec::new(),
    };
    for name in root_requested {
        resolver.visit(&Dep::bare(name))?;
    }
    Ok(resolver.plan)
}

fn dep_name(raw: &str) -> String {
    Dep::parse(raw).map(|d| d.name).unwrap_or_else(|_| raw.trim().to_string())
}

/// Installed packages that would be broken by removing `targets` without also
/// removing them. Returns `(dependant, missing_dependency)` pairs.
pub fn reverse_dependants(
    targets: &[String],
    installed: &BTreeMap<String, Installed>,
) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for (name, pkg) in installed {
        if targets.iter().any(|t| t == name) {
            continue;
        }
        for raw in &pkg.depends {
            let dep = dep_name(raw);
            if targets.iter().any(|t| *t == dep) {
                out.push((name.clone(), dep));
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pkg(name: &str, version: &str, depends: &[&str]) -> Package {
        Package {
            name: name.into(),
            version: version.into(),
            description: String::new(),
            license: String::new(),
            depends: depends.iter().map(|s| s.to_string()).collect(),
            installed_size: 0,
            package_size: 0,
            sha256: String::new(),
            path: String::new(),
        }
    }

    fn installed(name: &str, version: &str, depends: &[&str]) -> Installed {
        Installed::from_package(&pkg(name, version, depends), vec![], 0)
    }

    fn available(pkgs: &[Package]) -> BTreeMap<String, Package> {
        pkgs.iter()
            .map(|p| (p.name.clone(), p.clone()))
            .collect::<BTreeMap<_, _>>()
    }

    fn install_names(plan: &[PlanItem]) -> Vec<String> {
        plan.iter()
            .filter_map(|item| match item {
                PlanItem::Install(p) => Some(p.name.clone()),
                PlanItem::Skip { .. } => None,
            })
            .collect()
    }

    fn install_versions(plan: &[PlanItem]) -> Vec<(String, String)> {
        plan.iter()
            .filter_map(|item| match item {
                PlanItem::Install(p) => Some((p.name.clone(), p.version.clone())),
                PlanItem::Skip { .. } => None,
            })
            .collect()
    }

    #[test]
    fn orders_dependencies_before_dependents() {
        let avail = available(&[
            pkg("app", "1", &["lib", "ui"]),
            pkg("ui", "1", &["lib"]),
            pkg("lib", "1", &[]),
        ]);
        let plan = resolve(
            &["app".into()],
            &BTreeMap::new(),
            &avail,
            Mode::Install,
        )
        .unwrap();
        assert_eq!(install_names(&plan), vec!["lib", "ui", "app"]);
    }

    #[test]
    fn skips_already_installed_packages_and_keeps_deps() {
        let avail = available(&[pkg("app", "1", &["lib"]), pkg("lib", "1", &[])]);
        let mut inst = BTreeMap::new();
        inst.insert("lib".into(), installed("lib", "1", &[]));
        let plan = resolve(&["app".into()], &inst, &avail, Mode::Install).unwrap();
        assert_eq!(install_names(&plan), vec!["app"]);
        assert!(plan.iter().any(|p| matches!(p, PlanItem::Skip { name, .. } if name == "lib")));

        let plan = resolve(&["lib".into()], &inst, &avail, Mode::Install).unwrap();
        assert!(install_names(&plan).is_empty());
    }

    #[test]
    fn upgrade_mode_replaces_outdated_packages() {
        let avail = available(&[pkg("app", "2", &["lib"]), pkg("lib", "1", &[])]);
        let mut inst = BTreeMap::new();
        inst.insert("app".into(), installed("app", "1", &["lib"]));
        inst.insert("lib".into(), installed("lib", "1", &[]));
        let plan = resolve(&["app".into()], &inst, &avail, Mode::Upgrade).unwrap();
        assert_eq!(install_names(&plan), vec!["app"]);
    }

    #[test]
    fn upgrade_compares_versions_numerically_and_never_downgrades() {
        let avail = available(&[pkg("app", "1.10", &[]), pkg("old", "1.9", &[])]);
        let mut inst = BTreeMap::new();
        inst.insert("app".into(), installed("app", "1.9", &[]));
        inst.insert("old".into(), installed("old", "2.0", &[]));
        let plan = resolve(&["app".into(), "old".into()], &inst, &avail, Mode::Upgrade).unwrap();
        assert_eq!(
            install_versions(&plan),
            vec![("app".to_string(), "1.10".to_string())]
        );
        assert!(plan
            .iter()
            .any(|p| matches!(p, PlanItem::Skip { name, version } if name == "old" && version == "2.0")));
    }

    #[test]
    fn versioned_dependency_upgrades_installed_package() {
        let avail = available(&[
            pkg("app", "1", &["lib>=2.0"]),
            pkg("lib", "2.0", &[]),
        ]);
        let mut inst = BTreeMap::new();
        inst.insert("lib".into(), installed("lib", "1.0", &[]));
        let plan = resolve(&["app".into()], &inst, &avail, Mode::Install).unwrap();
        assert_eq!(install_names(&plan), vec!["lib", "app"]);
        assert!(plan
            .iter()
            .any(|p| matches!(p, PlanItem::Install(lib) if lib.name == "lib" && lib.version == "2.0")));
    }

    #[test]
    fn versioned_dependency_accepts_satisfying_installed_package() {
        let avail = available(&[pkg("app", "1", &["lib>=2.0"]), pkg("lib", "2.0", &[])]);
        let mut inst = BTreeMap::new();
        inst.insert("lib".into(), installed("lib", "2.1", &[]));
        let plan = resolve(&["app".into()], &inst, &avail, Mode::Install).unwrap();
        assert_eq!(install_names(&plan), vec!["app"]);
    }

    #[test]
    fn earlier_bare_dependency_can_be_upgraded_for_a_later_constraint() {
        let avail = available(&[
            pkg("first", "1", &["base"]),
            pkg("second", "1", &["base>=2"]),
            pkg("base", "2", &[]),
        ]);
        let mut inst = BTreeMap::new();
        inst.insert("base".into(), installed("base", "1", &[]));
        let plan = resolve(
            &["first".into(), "second".into()],
            &inst,
            &avail,
            Mode::Install,
        )
        .unwrap();
        assert_eq!(install_names(&plan), vec!["base", "first", "second"]);
        assert!(plan
            .iter()
            .any(|p| matches!(p, PlanItem::Install(b) if b.name == "base" && b.version == "2")));
    }

    #[test]
    fn later_constraint_never_downgrades_an_installed_package() {
        let avail = available(&[
            pkg("first", "1", &["base"]),
            pkg("second", "1", &["base<2"]),
            pkg("base", "1", &[]),
        ]);
        let mut inst = BTreeMap::new();
        inst.insert("base".into(), installed("base", "2", &[]));
        for mode in [Mode::Install, Mode::Upgrade] {
            let err = resolve(&["first".into(), "second".into()], &inst, &avail, mode).unwrap_err();
            assert!(err.contains("base"), "{err}");
            assert!(err.contains("base<2"), "{err}");
            assert!(err.contains("required by 'second'"), "{err}");
        }
    }

    #[test]
    fn conflicting_constraints_are_reported() {
        let avail = available(&[
            pkg("a", "1", &["lib>=2"]),
            pkg("b", "1", &["lib<2"]),
            pkg("lib", "2", &[]),
        ]);
        let err = resolve(
            &["a".into(), "b".into()],
            &BTreeMap::new(),
            &avail,
            Mode::Install,
        )
        .unwrap_err();
        assert!(err.contains("lib<2"), "{err}");
        assert!(err.contains("required by 'b'"), "{err}");
    }

    #[test]
    fn unsatisfied_constraint_names_package_and_requirer() {
        let avail = available(&[pkg("app", "1", &["lib>=3"]), pkg("lib", "2.0", &[])]);
        let err = resolve(&["app".into()], &BTreeMap::new(), &avail, Mode::Install).unwrap_err();
        assert!(err.contains("lib-2.0"), "{err}");
        assert!(err.contains("lib>=3"), "{err}");
        assert!(err.contains("app"), "{err}");
    }

    #[test]
    fn missing_dependency_names_the_requirer() {
        let avail = available(&[pkg("app", "1", &["ghost"])]);
        let err = resolve(&["app".into()], &BTreeMap::new(), &avail, Mode::Install).unwrap_err();
        assert!(err.contains("ghost"), "{err}");
        assert!(err.contains("app"), "{err}");
    }

    #[test]
    fn reports_dependency_cycles() {
        let avail = available(&[pkg("a", "1", &["b"]), pkg("b", "1", &["a"])]);
        let err = resolve(&["a".into()], &BTreeMap::new(), &avail, Mode::Install).unwrap_err();
        assert!(err.contains("cycle"), "{err}");
        assert!(err.contains("a -> b -> a"), "{err}");
    }

    #[test]
    fn diamond_dependencies_are_installed_once() {
        let avail = available(&[
            pkg("top", "1", &["left", "right"]),
            pkg("left", "1", &["base"]),
            pkg("right", "1", &["base"]),
            pkg("base", "1", &[]),
        ]);
        let plan = resolve(&["top".into()], &BTreeMap::new(), &avail, Mode::Install).unwrap();
        assert_eq!(install_names(&plan), vec!["base", "left", "right", "top"]);
    }

    #[test]
    fn parses_dependency_specs() {
        let bare = Dep::parse("glibc").unwrap();
        assert_eq!(bare.to_string(), "glibc");
        assert!(bare.satisfies("anything"));

        for (spec, op, ver) in [
            ("glibc>=2.44", Op::Ge, "2.44"),
            ("lib<= 1.2", Op::Le, "1.2"),
            ("pkg=1.0", Op::Eq, "1.0"),
            ("a > 3", Op::Gt, "3"),
            ("b<4", Op::Lt, "4"),
        ] {
            let dep = Dep::parse(spec).unwrap();
            assert_eq!(dep.op, Some((op, ver.to_string())), "{spec}");
            assert_eq!(Dep::parse(&dep.to_string()).unwrap(), dep);
        }
        assert!(Dep::parse("").is_err());
        assert!(Dep::parse("foo>=").is_err());
        assert!(Dep::parse(">1.0").is_err());
        assert!(Dep::parse("foo bar").is_err());
    }

    #[test]
    fn constraint_operators_evaluate_versions() {
        let ge = Dep::parse("x>=1.10").unwrap();
        assert!(!ge.satisfies("1.9"));
        assert!(ge.satisfies("1.10"));
        assert!(ge.satisfies("1.11"));
        let eq = Dep::parse("x=1.0").unwrap();
        assert!(eq.satisfies("1.0"));
        assert!(!eq.satisfies("1.0-1"));
        let lt = Dep::parse("x<2.0~rc1").unwrap();
        assert!(lt.satisfies("2.0~beta1"));
        assert!(!lt.satisfies("2.0"));
    }

    #[test]
    fn invalid_dependency_in_metadata_is_an_error() {
        let avail = available(&[pkg("app", "1", &["lib>="])]);
        let err = resolve(&["app".into()], &BTreeMap::new(), &avail, Mode::Install).unwrap_err();
        assert!(err.contains("invalid dependency"), "{err}");
        assert!(err.contains("app-1"), "{err}");
    }

    #[test]
    fn reverse_dependants_lists_blockers() {
        let mut inst = BTreeMap::new();
        inst.insert("lib".into(), installed("lib", "1", &[]));
        inst.insert("app".into(), installed("app", "1", &["lib"]));
        inst.insert("other".into(), installed("other", "1", &[]));
        let blockers = reverse_dependants(&["lib".into()], &inst);
        assert_eq!(blockers, vec![("app".into(), "lib".into())]);
        // Removing both together clears the blocker.
        assert!(reverse_dependants(&["lib".into(), "app".into()], &inst).is_empty());
    }

    #[test]
    fn reverse_dependants_understands_version_constraints() {
        let mut inst = BTreeMap::new();
        inst.insert("lib".into(), installed("lib", "2", &[]));
        inst.insert("app".into(), installed("app", "1", &["lib>=2"]));
        let blockers = reverse_dependants(&["lib".into()], &inst);
        assert_eq!(blockers, vec![("app".into(), "lib".into())]);
    }
}
