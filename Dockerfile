FROM rust:1.94.1-slim-bookworm@sha256:cf9dd0ec73e75f827fe59123fff9dc65af1a1c8363c3c31ee8d7f8ad0b6a5fb2 AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY apps/cli apps/cli
COPY crates/core crates/core
RUN cargo test --workspace --locked --offline && cargo build --release --locked --offline -p harness

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS cli
COPY --from=build /src/target/release/harness /usr/local/bin/harness
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/harness"]
CMD ["--help"]
