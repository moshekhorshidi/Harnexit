# Contributing

Build and test from a fresh checkout. Run `./scripts/test-container` for the Linux CLI, and `./scripts/test-macos` plus `./scripts/build-macos` for the desktop app. Run `python3 scripts/check-cli "build/MK Skill Ledger.app/Contents/Helpers/mk-skill-ledger"` to exercise the packaged command.

For an adapter change, cite the vendor's user-scope discovery documentation, add an isolated fixture, and test both existing and newly shared destinations. For storage changes, include a test for older vaults or pending journals. Use synthetic data in screenshots and tests.

Submit a focused pull request with the commands you ran, their results, and any platform you could not verify. Report sensitive issues through the private route in SECURITY.md.
