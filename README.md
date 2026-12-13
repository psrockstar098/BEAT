<div align="center">

# Beat

### Erlang-class actors, distribution, and self-healing — in Zig, at a fraction of the memory.

Beat is a distributed actor/state library in Zig, built to beat Erlang
on availability, distribution, self-healing restarts, and hundreds of
thousands of concurrent connections. Measured, not claimed:
**114,215 ops/s at 350,000 connections and 110,830 ops/s at 500,000
connections held, 0 errors** (CI, 2026-12-12).

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Zig](https://img.shields.io/badge/zig-0.17.1-orange.svg)](https://ziglang.org)
[![Stars](https://img.shields.io/github/stars/psrockstar098/BEAT?style=social)](https://github.com/psrockstar098/BEAT/stargazers)

</div>

This is the **release repository**: only the Zig library and the C/Go/JS
SDKs. Development, the Erlang reference implementation, and the
benchmark harness live in
[beat-erlang](https://github.com/psrockstar098/beat-erlang), the
dev/test lab. Work is built and verified there first, then pushed
here as a release.

## Features

- [x] **Actors + supervision** — self-healing restarts; VM variant adds WASM isolation, fuel budgets, hot-swap. [docs/vm.md](docs/vm.md)
- [x] **500k connections** — SO_REUSEPORT reactors, key-sharded store, work-stealing. [docs/concurrency.md](docs/concurrency.md)
- [x] **Durable state** — WAL group commit + snapshots + RocksDB LSM; SIGKILL-safe, ~2 ms power-loss window. [docs/system-design.md](docs/system-design.md)
- [x] **Distributed** — SWIM-lite gossip replication, CRDTs (PN-Counter, OR-Set).
- [x] **mTLS** — OpenSSL 3.0, tested live; C, Go and JS SDKs with pooling, reconnect, batching. [docs/sdk.md](docs/sdk.md)
- [x] **SIMD + lock-free** — `@Vector` hash, OpenSSL SHA-256 (asm), hand-built MPMC/SPSC queues.
- [x] **Protocol** — [docs/protocol.md](docs/protocol.md): `INCRBY`/`DECR`, `ADDSET`/`DELSET`/`CARD`/`MEMBERS`, `EXPIRE`/`TTL`, pub/sub, 4096-byte values; `--lsm` opt-in, `--no-wal` ephemeral.
- [x] **io_uring** — multi-reactor opt-in `--uring`; epoll multi stays default: same speed, ~11× less memory.

## Quick Start

```sh
# Zig 0.17.1
cd zig && zig build -j2
./zig-out/bin/beat-zig --port 5555 --data-dir /tmp/beat-zig             # multi-core
./zig-out/bin/beat-zig --workers 1 --port 5555 --data-dir /tmp/beat-zig # single-core
./zig-out/bin/beat-zig --vm --port 5555 --data-dir /tmp/beat-zig        # VM actors
```

Protocol: `PING`, `SET`/`GET`/`DEL`, `INCR`, `ADDSET`/`HASSET`,
`CRASH`, `QUIT` over TCP. SDKs: [sdk/c](sdk/c/README.md),
[sdk/go](sdk/go/README.md).

## Benchmarks — CI ramp, 2026-12-12

GitHub Actions 4 vCPU runner, client and server sharing the machine,
C++ harness, mixed workload, pipeline 1, 5 s per level, connections
cumulative. Runner variance is large — compare within one run only.
Full harness and raw artifacts:
[beat-erlang bench](https://github.com/psrockstar098/beat-erlang/tree/main/bench).

| Connections | Zig single | Zig multi | Zig io_uring | Zig VM | Erlang |
|---:|---:|---:|---:|---:|---:|
| 1k | 75,182 | 167,157 | 163,650 | 121,105 | 66,196 |
| 100k | 73,845 | 121,457 | 119,896 | 83,393 | 79,106 |
| 350k | 62,736 | **114,215** | 117,329 | 62,493 | 47,460 |
| 500k | 59,576 | **110,830** | 106,380 | 67,480 | timed out |

ops/s. All five held 350k with 0 errors; all four Zig variants held
500k. Memory at 350k: Zig multi 180.2 MB vs Erlang 3,638.4 MB.
io_uring matches epoll speed at ~11× the memory, so epoll multi is
the default.

## Architecture

| Piece | What it does |
|---|---|
| `zig/src/event_loop.zig`, `uring.zig` | epoll / io_uring reactors, SO_REUSEPORT |
| `zig/src/kv.zig`, `crdt.zig` | sharded store, G-Counter / OR-Set |
| `zig/src/wal.zig`, `snapshot.zig`, `lsm.zig` | durability: WAL, snapshots, RocksDB |
| `zig/src/gossip.zig` | SWIM-lite membership + replication |
| `zig/src/actor.zig`, `supervisor.zig`, `vm.zig` | actors, supervision, WASM VM actors |
| `sdk/c`, `sdk/go` | client SDKs: pooling, reconnect, batching, mTLS |

## Honest limits

- GPU path not built; eBPF planned; DPDK wired, no packet I/O.
- QUIC handshake blocked (no libngtcp2-crypto-ossl); TCP fallback.
- VM is an interpreter (zwasm), not a JIT; actor pool bounded.
- No client auth by design: trusted network / mTLS only.
- Numbers are from a shared CI runner, not a dedicated server;
  1M+ connections need bigger hosts and separate load generators.

## Documentation

- [Concurrency](docs/concurrency.md) · [System design](docs/system-design.md) · [VM](docs/vm.md)
- [SDKs](docs/sdk.md) · [Security](docs/security.md) · [Zig status](zig/STATUS.md)

## Community & Support

- Issues: bugs and questions. Best for: reproducible problems.
- [beat-erlang](https://github.com/psrockstar098/beat-erlang): benchmarks, Erlang reference, development. Best for: verifying numbers.

## Contributing

Develop in beat-erlang, verify there (tests + CI ramp), then release
here. Keep changes measured: numbers in this README only from CI
artifacts.

## Security

Do not open a public issue for a vulnerability. Contact the owner
privately first.

## License

[MIT](LICENSE)
