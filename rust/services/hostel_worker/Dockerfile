# Build from the `rust/` workspace root:
#   docker build -f services/hostel_worker/Dockerfile -t hostel_worker .
FROM rust:1.100-slim-bookworm AS builder

WORKDIR /workspace

# Copy workspace manifests and lockfile without rust-toolchain.toml so the
# Linux builder does not attempt to fetch mobile/macOS/Windows cross-targets.
# Stub hostel_core so Cargo validates the workspace without compiling SQLite/FRB.
COPY Cargo.toml Cargo.lock ./
COPY hostel_core/Cargo.toml ./hostel_core/Cargo.toml
RUN mkdir -p hostel_core/src && touch hostel_core/src/lib.rs

COPY hostel_shared/Cargo.toml ./hostel_shared/Cargo.toml
COPY hostel_shared/src ./hostel_shared/src
COPY hostel_shared/assets ./hostel_shared/assets

COPY services/hostel_worker/Cargo.toml ./services/hostel_worker/Cargo.toml
COPY services/hostel_worker/src ./services/hostel_worker/src

ENV CARGO_PROFILE_RELEASE_STRIP=symbols
RUN cargo build --release --locked --bin hostel_worker

FROM gcr.io/distroless/cc-debian12:nonroot

COPY --from=builder /workspace/target/release/hostel_worker /usr/local/bin/hostel_worker

ENV PORT=8080
EXPOSE 8080

USER nonroot:nonroot
ENTRYPOINT ["/usr/local/bin/hostel_worker"]
CMD ["serve"]
