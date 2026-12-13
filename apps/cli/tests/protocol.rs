//! Exercises the built `harness` executable the way the macOS app does.
use std::fs;
use std::path::PathBuf;
use std::process::Command;

struct Home(PathBuf);
impl Home {
    fn new(label: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("hub-cli-{label}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        Self(dir)
    }
    fn skill(&self, base: &str, name: &str) {
        let dir = self.0.join(base).join("skills").join(name);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("SKILL.md"), "fixture").unwrap();
    }
}
impl Drop for Home {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn harness(args: &[&std::ffi::OsStr]) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_harness"))
        .args(args)
        .output()
        .unwrap()
}

#[test]
fn null_output_lists_every_adapter_with_its_skills() {
    let home = Home::new("records");
    home.skill(".claude", "review");
    home.skill(".config/opencode", "release");
    let output = harness(&["discover".as_ref(), "--null".as_ref(), home.0.as_os_str()]);
    assert!(output.status.success());
    let fields: Vec<&[u8]> = output
        .stdout
        .strip_suffix(&[0])
        .unwrap()
        .split(|&b| b == 0)
        .collect();
    assert_eq!(&fields[..2], [&b"harness-hub-inventory"[..], b"2"]);

    let mut expected: Vec<Vec<u8>> = Vec::new();
    for adapter in harness_core::ADAPTERS {
        let present = matches!(adapter.id, "claude" | "opencode");
        for value in [
            "harness",
            adapter.id,
            adapter.name,
            adapter.base,
            if present { "present" } else { "absent" },
        ] {
            expected.push(value.into());
        }
        match adapter.id {
            "claude" => expected.extend([b"skill".to_vec(), b"review".to_vec()]),
            "opencode" => expected.extend([b"skill".to_vec(), b"release".to_vec()]),
            _ => {}
        }
    }
    assert_eq!(
        fields[2..],
        expected.iter().map(Vec::as_slice).collect::<Vec<_>>()
    );
}

#[test]
fn human_output_and_errors() {
    let home = Home::new("report");
    home.skill(".cursor", "design");
    let output = harness(&["discover".as_ref(), home.0.as_os_str()]);
    assert!(output.status.success());
    let text = String::from_utf8(output.stdout).unwrap();
    assert!(text.contains("Cursor: 1 skill\n  \"design\"\n"));
    assert!(text.contains("OpenCode: skills directory absent\n"));

    let missing = harness(&["discover".as_ref(), home.0.join("missing").as_os_str()]);
    assert_eq!(missing.status.code(), Some(1));
    assert!(String::from_utf8_lossy(&missing.stderr).starts_with("Could not inventory"));

    assert_eq!(harness(&["bogus".as_ref()]).status.code(), Some(2));
    let version = harness(&["--version".as_ref()]);
    assert_eq!(
        String::from_utf8(version.stdout).unwrap(),
        format!("harness {}\n", env!("CARGO_PKG_VERSION"))
    );
}
