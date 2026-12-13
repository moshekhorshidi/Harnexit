use std::env;
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<_> = env::args_os().skip(1).collect();
    if args.is_empty() || (args.len() == 1 && (args[0] == "--help" || args[0] == "-h")) {
        println!("Usage: harness discover [--null] <inventory-root>");
        return ExitCode::SUCCESS;
    }
    let machine = args.len() == 3 && args[0] == "discover" && args[1] == "--null";
    if !machine && (args.len() != 2 || args[0] != "discover") {
        eprintln!("Usage: harness discover [--null] <inventory-root>");
        return ExitCode::from(2);
    }
    match harness_core::discover(Path::new(args.last().unwrap())) {
        Ok(results) => {
            for inventory in results {
                if machine {
                    // Two NUL-terminated fields per row. The second field is a status or a prefixed skill name.
                    let mut out = io::stdout().lock();
                    let status = if inventory.present {
                        "present"
                    } else {
                        "absent"
                    };
                    if write!(out, "{}\0{}\0", inventory.harness, status).is_err() {
                        return ExitCode::FAILURE;
                    }
                    for name in &inventory.skills {
                        if write!(out, "{}\0skill:", inventory.harness)
                            .and_then(|_| out.write_all(name.as_bytes()))
                            .and_then(|_| out.write_all(&[0]))
                            .is_err()
                        {
                            return ExitCode::FAILURE;
                        }
                    }
                    continue;
                }
                if inventory.present {
                    let count = inventory.skills.len();
                    let label = if count == 1 { "skill" } else { "skills" };
                    println!("{}: {count} {label}", inventory.harness);
                    for name in inventory.skills {
                        println!("  {name:?}");
                    }
                } else {
                    println!("{}: skills directory absent", inventory.harness);
                }
            }
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("Could not inventory the selected directory: {error}");
            ExitCode::FAILURE
        }
    }
}
