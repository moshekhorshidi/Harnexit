//! Read-only inventory of native user skill directories.
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

pub const ADAPTERS: [(&str, &str); 3] = [
    ("Claude Code", ".claude"),
    ("Cursor", ".cursor"),
    ("Codex", ".agents"),
];
const MAX_ENTRIES: usize = 4096;

#[derive(Debug, PartialEq, Eq)]
pub struct Inventory {
    pub harness: &'static str,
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

pub fn discover(home: &Path) -> io::Result<Vec<Inventory>> {
    if !fs::metadata(home)?.is_dir() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "expected a directory",
        ));
    }
    let mut results = Vec::new();
    for (harness, folder) in ADAPTERS {
        let base = home.join(folder);
        let root = base.join("skills");
        let present = file_type(&base)?.is_some_and(|kind| kind.is_dir())
            && file_type(&root)?.is_some_and(|kind| kind.is_dir());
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
        results.push(Inventory {
            harness,
            root,
            present,
            skills,
        });
    }
    Ok(results)
}

#[cfg(test)]
mod tests {
    use super::*;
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
        fn skill(&self, folder: &str, name: &str) {
            let path = self.0.join(folder).join("skills").join(name);
            fs::create_dir_all(&path).unwrap();
            fs::write(path.join("SKILL.md"), "fixture").unwrap();
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            fs::remove_dir_all(&self.0).unwrap();
        }
    }

    #[test]
    fn discovers_all_three_in_name_order_and_preserves_files() {
        let home = Fixture::new();
        for (_, folder) in ADAPTERS {
            home.skill(folder, "beta");
            home.skill(folder, "alpha");
        }
        for inventory in discover(&home.0).unwrap() {
            assert!(inventory.present);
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
        let result = discover(&home.0).unwrap();
        assert!(!result[0].present);
        assert!(result[1].present && result[1].skills.is_empty());
        assert!(!result[2].present);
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
        assert!(!result[0].present);
        assert_eq!(result[1].skills, [OsString::from("original")]);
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
