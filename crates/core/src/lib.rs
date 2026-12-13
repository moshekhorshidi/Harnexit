//! Read-only inventory of native user skill directories.
//!
//! [`ADAPTERS`] is the single registry of supported harnesses. The command-line
//! tool prints it, and the macOS app reads it from `harness discover --null`,
//! so adding a harness for skills only needs a new entry here.
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// A coding agent ("harness") whose user skills Harness Hub can inventory.
#[derive(Debug, PartialEq, Eq)]
pub struct Adapter {
    /// Stable identifier used by the app protocol. Never change an existing one.
    pub id: &'static str,
    /// Name shown to people.
    pub name: &'static str,
    /// Harness directory relative to the inventory root, with `/` separators.
    /// The harness counts as installed when every component is a real directory.
    /// Skills live in its [`SKILLS_DIR`] subdirectory. The app records synced
    /// copies by this path, so changing it for an existing entry orphans them.
    pub base: &'static str,
}

/// Name of the skills directory inside each harness directory.
pub const SKILLS_DIR: &str = "skills";

/// Supported harnesses, in display order. When adding one, cite the vendor page
/// that documents its user skills directory.
pub const ADAPTERS: &[Adapter] = &[
    Adapter {
        id: "claude",
        name: "Claude Code",
        base: ".claude",
    },
    Adapter {
        id: "cursor",
        name: "Cursor",
        base: ".cursor",
    },
    Adapter {
        id: "codex",
        name: "Codex",
        base: ".agents",
    },
    // https://antigravity.google/docs/skills (global skills shared by Antigravity CLI and the Antigravity app)
    Adapter {
        id: "antigravity",
        name: "Antigravity",
        base: ".gemini/config",
    },
    // https://opencode.ai/docs/skills
    Adapter {
        id: "opencode",
        name: "OpenCode",
        base: ".config/opencode",
    },
    // https://geminicli.com/docs/cli/skills/ Gemini CLI was replaced by Antigravity CLI,
    // which still reads this directory. The Antigravity app does not.
    Adapter {
        id: "gemini",
        name: "Gemini CLI (legacy)",
        base: ".gemini",
    },
];

const MAX_ENTRIES: usize = 4096;

#[derive(Debug, PartialEq, Eq)]
pub struct Inventory {
    pub adapter: &'static Adapter,
    pub root: PathBuf,
    pub present: bool,
    pub skills: Vec<OsString>,
}

fn file_type(path: &Path) -> io::Result<Option<fs::FileType>> {
    match fs::symlink_metadata(path) {
        Ok(metadata) => Ok(Some(metadata.file_type())),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn is_real_dir(path: &Path) -> io::Result<bool> {
    Ok(file_type(path)?.is_some_and(|kind| kind.is_dir()))
}

/// Joins `relative` to `home` one component at a time and reports whether each
/// component is a directory rather than a link, file or missing entry.
fn real_directory(home: &Path, relative: &str) -> io::Result<Option<PathBuf>> {
    let mut path = home.to_path_buf();
    for part in relative.split('/') {
        path.push(part);
        if !is_real_dir(&path)? {
            return Ok(None);
        }
    }
    Ok(Some(path))
}

fn inventory(home: &Path, adapter: &'static Adapter) -> io::Result<Inventory> {
    let root = home.join(adapter.base).join(SKILLS_DIR);
    let present = match real_directory(home, adapter.base)? {
        Some(base) => is_real_dir(&base.join(SKILLS_DIR))?,
        None => false,
    };
    let mut skills = Vec::new();
    if present {
        for (index, entry) in fs::read_dir(&root)?.enumerate() {
            if index >= MAX_ENTRIES {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "too many skill entries",
                ));
            }
            let entry = entry?;
            if entry.file_name().as_encoded_bytes().starts_with(b".hub-") {
                continue;
            }
            if entry.file_type()?.is_dir()
                && file_type(&entry.path().join("SKILL.md"))?.is_some_and(|kind| kind.is_file())
            {
                skills.push(entry.file_name());
            }
        }
        skills.sort();
    }
    Ok(Inventory {
        adapter,
        root,
        present,
        skills,
    })
}

pub fn discover(home: &Path) -> io::Result<Vec<Inventory>> {
    if !fs::metadata(home)?.is_dir() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "expected a directory",
        ));
    }
    ADAPTERS
        .iter()
        .map(|adapter| inventory(home, adapter))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;
    use std::os::unix::fs::symlink;
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT: AtomicUsize = AtomicUsize::new(0);

    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            loop {
                let dir = std::env::temp_dir().join(format!(
                    "hub-test-{}-{}",
                    std::process::id(),
                    NEXT.fetch_add(1, Ordering::Relaxed)
                ));
                match fs::create_dir(&dir) {
                    Ok(()) => return Self(dir),
                    Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                    Err(e) => panic!("{e}"),
                }
            }
        }
        fn skill(&self, base: &str, name: &str) {
            let path = self.0.join(base).join(SKILLS_DIR).join(name);
            fs::create_dir_all(&path).unwrap();
            fs::write(path.join("SKILL.md"), "fixture").unwrap();
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            fs::remove_dir_all(&self.0).unwrap();
        }
    }

    fn find<'a>(results: &'a [Inventory], id: &str) -> &'a Inventory {
        results.iter().find(|item| item.adapter.id == id).unwrap()
    }

    #[test]
    fn registry_entries_are_unique_and_safe() {
        let mut ids = HashSet::new();
        let mut names = HashSet::new();
        let mut bases = HashSet::new();
        for adapter in ADAPTERS {
            assert!(ids.insert(adapter.id), "duplicate id {}", adapter.id);
            assert!(
                names.insert(adapter.name),
                "duplicate name {}",
                adapter.name
            );
            assert!(
                bases.insert(adapter.base),
                "duplicate base {}",
                adapter.base
            );
            assert!(
                !adapter.id.is_empty()
                    && adapter
                        .id
                        .bytes()
                        .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-'),
                "id {:?} must be lowercase letters, digits or hyphens",
                adapter.id
            );
            assert!(!adapter.name.is_empty() && !adapter.name.contains('\0'));
            for part in adapter.base.split('/') {
                assert!(
                    !part.is_empty() && part != "." && part != ".." && !part.contains('\0'),
                    "base {:?} must be a relative path of plain components",
                    adapter.base
                );
            }
        }
    }

    #[test]
    fn discovers_every_harness_in_name_order_and_preserves_files() {
        let home = Fixture::new();
        for adapter in ADAPTERS {
            home.skill(adapter.base, "beta");
            home.skill(adapter.base, "alpha");
        }
        let results = discover(&home.0).unwrap();
        assert_eq!(results.len(), ADAPTERS.len());
        for inventory in results {
            assert!(inventory.present, "{} not found", inventory.adapter.id);
            assert_eq!(
                inventory.skills,
                [OsString::from("alpha"), OsString::from("beta")]
            );
            assert_eq!(
                fs::read(inventory.root.join("alpha/SKILL.md")).unwrap(),
                b"fixture"
            );
        }
    }

    #[test]
    fn distinguishes_missing_from_empty_and_skips_incomplete_bundles() {
        let home = Fixture::new();
        fs::create_dir_all(home.0.join(".cursor/skills/incomplete")).unwrap();
        fs::create_dir_all(home.0.join(".config/opencode")).unwrap();
        let result = discover(&home.0).unwrap();
        assert!(!find(&result, "claude").present);
        let cursor = find(&result, "cursor");
        assert!(cursor.present && cursor.skills.is_empty());
        assert!(!find(&result, "codex").present);
        assert!(!find(&result, "opencode").present);
    }

    #[test]
    fn skips_links_at_adapter_bundle_and_manifest_levels() {
        let home = Fixture::new();
        home.skill(".cursor", "original");
        let skills = home.0.join(".cursor/skills");
        symlink(home.0.join(".cursor"), home.0.join(".claude")).unwrap();
        symlink(skills.join("original"), skills.join("alias")).unwrap();
        fs::create_dir(skills.join("linked")).unwrap();
        symlink(
            skills.join("original/SKILL.md"),
            skills.join("linked/SKILL.md"),
        )
        .unwrap();
        let result = discover(&home.0).unwrap();
        assert!(!find(&result, "claude").present);
        assert_eq!(find(&result, "cursor").skills, [OsString::from("original")]);
    }

    #[test]
    fn nested_harness_directories_must_not_pass_through_links() {
        let home = Fixture::new();
        let elsewhere = Fixture::new();
        elsewhere.skill("opencode", "linked");
        symlink(&elsewhere.0, home.0.join(".config")).unwrap();
        assert!(!find(&discover(&home.0).unwrap(), "opencode").present);

        fs::remove_file(home.0.join(".config")).unwrap();
        home.skill(".config/opencode", "release");
        let opencode = discover(&home.0).unwrap();
        let opencode = find(&opencode, "opencode");
        assert!(opencode.present);
        assert_eq!(opencode.skills, [OsString::from("release")]);
    }

    #[test]
    fn reports_missing_home() {
        let home = Fixture::new();
        assert_eq!(
            discover(&home.0.join("missing")).unwrap_err().kind(),
            io::ErrorKind::NotFound
        );
    }
}
