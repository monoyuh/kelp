//! Dependency resolution.
//!
//! The resolver is deliberately small and deterministic: a depth-first walk
//! over the dependency graph, emitting dependencies before dependents. It
//! refuses missing packages and dependency cycles with an explicit path.

use std::collections::BTreeMap;

use crate::repo::Package;
use crate::state::Installed;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PlanItem {
    /// Package must be installed (or upgraded to this version).
    Install(Package),
    /// Requested package is already installed at the newest version.
    Skip { name: String, version: String },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    /// Install only missing packages; an installed package satisfies any dep.
    Install,
    /// Also replace installed packages when the repo has a different version.
    Upgrade,
}

/// Compute an ordered install plan for `requested`.
pub fn resolve(
    root_requested: &[String],
    installed: &BTreeMap<String, Installed>,
    available: &BTreeMap<String, Package>,
    mode: Mode,
) -> Result<Vec<PlanItem>, String> {
    #[derive(Clone, Copy, PartialEq, Eq)]
    enum Mark {
        Visiting,
        Done,
    }

    let mut marks: BTreeMap<String, Mark> = BTreeMap::new();
    let mut plan: Vec<PlanItem> = Vec::new();

    fn visit(
        name: &str,
        stack: &mut Vec<String>,
        marks: &mut BTreeMap<String, Mark>,
        plan: &mut Vec<PlanItem>,
        installed: &BTreeMap<String, Installed>,
        available: &BTreeMap<String, Package>,
        mode: Mode,
    ) -> Result<(), String> {
        if let Some(Mark::Done) = marks.get(name) {
            return Ok(());
        }
        if let Some(Mark::Visiting) = marks.get(name) {
            let start = stack.iter().position(|n| n == name).unwrap_or(0);
            let mut cycle = stack[start..].to_vec();
            cycle.push(name.to_string());
            return Err(format!("dependency cycle: {}", cycle.join(" -> ")));
        }
        marks.insert(name.to_string(), Mark::Visiting);
        stack.push(name.to_string());

        let candidate = available.get(name).ok_or_else(|| {
            if let Some(parent) = stack.iter().rev().nth(1) {
                format!("package '{name}' (required by '{parent}') is not in any configured repository")
            } else {
                format!("package '{name}' is not in any configured repository")
            }
        })?;

        // Dependencies are needed whether or not this package itself is new.
        for dep in &candidate.depends {
            visit(dep, stack, marks, plan, installed, available, mode)?;
        }

        stack.pop();
        marks.insert(name.to_string(), Mark::Done);

        let already = installed.get(name);
        let satisfied = match already {
            None => false,
            Some(cur) => match mode {
                Mode::Install => true,
                Mode::Upgrade => cur.version == candidate.version,
            },
        };
        if satisfied {
            let cur = already.expect("checked above");
            plan.push(PlanItem::Skip {
                name: name.to_string(),
                version: cur.version.clone(),
            });
        } else {
            plan.push(PlanItem::Install(candidate.clone()));
        }
        Ok(())
    }

    let mut stack = Vec::new();
    for name in root_requested {
        visit(
            name,
            &mut stack,
            &mut marks,
            &mut plan,
            installed,
            available,
            mode,
        )?;
    }
    Ok(plan)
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
        for dep in &pkg.depends {
            if targets.iter().any(|t| t == dep) {
                out.push((name.clone(), dep.clone()));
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
}
