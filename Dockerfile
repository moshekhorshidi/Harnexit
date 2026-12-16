FROM swift:6.2-noble@sha256:27e5cc21c07d96c69772d5ac5051c96fbb5c0ea4732ffcc598f173d8a29e4670 AS build
WORKDIR /src
COPY macos/Package.swift ./
COPY macos/Sources/SkillInventory Sources/SkillInventory
COPY macos/Sources/InventoryCLI Sources/InventoryCLI
RUN swift build -c release --product harnexit && cp "$(swift build -c release --show-bin-path)/harnexit" /tmp/harnexit

FROM swift:6.2-noble-slim@sha256:b145a72d768ec89626afaa5ff63c614f7820d04b664e4e85a44ade42b9f74624
COPY --from=build /tmp/harnexit /usr/local/bin/harnexit
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/harnexit"]
CMD ["--help"]
