use harness_core::Inventory;
use std::env;
use std::ffi::OsStr;
use std::io::{self, Write};
use std::path::Path;
use std::process::ExitCode;

const USAGE: &str = "Usage: harness discover [--null] <inventory-root>
       harness --version";

/// Header of the `--null` output read by the macOS app. Bump the version
/// whenever the record layout below changes.
const PROTOCOL: &str = "harness-hub-inventory";
const PROTOCOL_VERSION: &str = "2";

fn main() -> ExitCode {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let is = |index: usize, value: &str| args.get(index).is_some_and(|arg| arg == value);
    match args.len() {
        0 => help(),
        1 if is(0, "--help") || is(0, "-h") => help(),
        1 if is(0, "--version") || is(0, "-V") => {
            println!("harness {}", env!("CARGO_PKG_VERSION"));
            ExitCode::SUCCESS
        }
        2 if is(0, "discover") => run(&args[1], false),
        3 if is(0, "discover") && is(1, "--null") => run(&args[2], true),
        _ => {
            eprintln!("{USAGE}");
            ExitCode::from(2)
        }
    }
}

fn help() -> ExitCode {
    println!("{USAGE}");
    ExitCode::SUCCESS
}

fn run(root: &OsStr, machine: bool) -> ExitCode {
    let results = match harness_core::discover(Path::new(root)) {
        Ok(results) => results,
        Err(error) => {
            eprintln!("Could not inventory the selected directory: {error}");
            return ExitCode::FAILURE;
        }
    };
    let mut out = io::stdout().lock();
    let written = if machine {
        write_records(&mut out, &results)
    } else {
        write_report(&mut out, &results)
    };
    match written.and_then(|()| out.flush()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Could not write the inventory: {error}");
            ExitCode::FAILURE
        }
    }
}

/// Machine output: NUL-terminated fields, which no file name can contain.
///
/// ```text
/// harness-hub-inventory  2
/// harness  <id>  <name>  <base>  present|absent    (one per adapter)
/// skill    <name>                                  (zero or more, for the harness above)
/// ```
fn write_records(out: &mut impl Write, results: &[Inventory]) -> io::Result<()> {
    let mut field = |bytes: &[u8]| out.write_all(bytes).and_then(|()| out.write_all(&[0]));
    field(PROTOCOL.as_bytes())?;
    field(PROTOCOL_VERSION.as_bytes())?;
    for inventory in results {
        let adapter = inventory.adapter;
        let status = if inventory.present {
            "present"
        } else {
            "absent"
        };
        for value in ["harness", adapter.id, adapter.name, adapter.base, status] {
            field(value.as_bytes())?;
        }
        for name in &inventory.skills {
            field(b"skill")?;
            field(name.as_encoded_bytes())?;
        }
    }
    Ok(())
}

fn write_report(out: &mut impl Write, results: &[Inventory]) -> io::Result<()> {
    for inventory in results {
        let name = inventory.adapter.name;
        if inventory.present {
            let count = inventory.skills.len();
            let label = if count == 1 { "skill" } else { "skills" };
            writeln!(out, "{name}: {count} {label}")?;
            for skill in &inventory.skills {
                writeln!(out, "  {skill:?}")?;
            }
        } else {
            writeln!(out, "{name}: skills directory absent")?;
        }
    }
    Ok(())
}
