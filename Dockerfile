FROM swift:6.4-noble@sha256:bebbd782deedca01bba833c13bc9c59fdedfe021d6ef297d257e2ea316998a64 AS build
WORKDIR /src
COPY macos/Package.swift ./
COPY macos/Sources/SkillInventory Sources/SkillInventory
COPY macos/Sources/InventoryCLI Sources/InventoryCLI
RUN swift build -c release --product harnexit && cp "$(swift build -c release --show-bin-path)/harnexit" /tmp/harnexit

FROM swift:6.4-noble-slim@sha256:4ac83d10b2403cabf73a006681de0b173b9cb6f9102239649bf7c8203615518f
COPY --from=build /tmp/harnexit /usr/local/bin/harnexit
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/harnexit"]
CMD ["--help"]
