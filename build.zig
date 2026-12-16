//! BEAT package root: exposes the full Zig server library as the
//! `beat` module so other Zig projects (e.g. Dragon) embed the real
//! library itself — actor/sys/supervisor/scheduler/lockfree/net/
//! uring/event_loop/wal/snapshot/kv/pubsub/lsm/crdt/gossip/simd/
//! numa/tls/quic/dpdk/ebpf/gpu/vm/protocol_v2 — not a client SDK.
//! `zig build` also builds the `beat-zig` server executable;
//! `zig build test` runs the library tests. The `zig/` directory
//! keeps its own build for the lab workflow; this root build wires
//! the same sources with the same configure-time C-library probes
//! (absent library = honest unavailable stub, never faked).
const std = @import("std");

fn headerExists(path: []const u8) bool {
    const fd = std.posix.openat(std.posix.AT.FDCWD, path, .{ .ACCMODE = .RDONLY }, 0) catch return false;
    _ = std.os.linux.close(fd);
    return true;
}

const Probes = struct {
    have_openssl: bool,
    lsm_backend: []const u8,
    have_ngtcp2: bool,
    have_dpdk: bool,
};

fn probe() Probes {
    const have_rocksdb = headerExists("/usr/include/rocksdb/c.h");
    const have_leveldb = headerExists("/usr/include/leveldb/c.h");
    return .{
        .have_openssl = headerExists("/usr/include/openssl/ssl.h"),
        .lsm_backend = if (have_rocksdb) "rocksdb" else if (have_leveldb) "leveldb" else "none",
        .have_ngtcp2 = headerExists("/usr/include/ngtcp2/ngtcp2.h"),
        .have_dpdk = headerExists("/usr/include/dpdk/rte_eal.h"),
    };
}

/// Create the `beat` library module (full server library) for a
/// consumer build. Consumers normally use the package dependency:
/// `dep.module("beat")`; this helper is for in-tree use.
pub fn beatModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    return beatModuleNamed(b, target, optimize, null);
}

/// Same as `beatModule`, but when `name` is set the module is
/// registered with `b.addModule(name, ...)` — the canonical way a
/// package exposes a module to dependents (`dep.module(name)`),
/// replacing the earlier `createModule` + `b.modules.put` hack.
fn beatModuleNamed(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    name: ?[]const u8,
) *std.Build.Module {
    const p = probe();
    const options = b.addOptions();
    options.addOption([]const u8, "lsm_backend", p.lsm_backend);
    options.addOption(bool, "have_tls", p.have_openssl);
    options.addOption(bool, "have_quic", p.have_ngtcp2);
    options.addOption(bool, "have_dpdk", p.have_dpdk);

    var imports: std.ArrayList(std.Build.Module.Import) = .empty;
    imports.append(b.allocator, .{ .name = "build_options", .module = options.createModule() }) catch @panic("OOM");
    if (p.have_openssl) {
        const tc = b.addTranslateC(.{
            .root_source_file = b.path("zig/src/c/c_openssl.h"),
            .target = target,
            .optimize = optimize,
        });
        imports.append(b.allocator, .{ .name = "c_openssl", .module = tc.createModule() }) catch @panic("OOM");
    }
    if (!std.mem.eql(u8, p.lsm_backend, "none")) {
        const tc = b.addTranslateC(.{
            .root_source_file = b.path(if (std.mem.eql(u8, p.lsm_backend, "rocksdb"))
                "zig/src/c/c_rocksdb.h"
            else
                "zig/src/c/c_leveldb.h"),
            .target = target,
            .optimize = optimize,
        });
        imports.append(b.allocator, .{ .name = "c_lsm", .module = tc.createModule() }) catch @panic("OOM");
    }
    if (p.have_ngtcp2) {
        const tc = b.addTranslateC(.{
            .root_source_file = b.path("zig/src/c/c_ngtcp2.h"),
            .target = target,
            .optimize = optimize,
        });
        imports.append(b.allocator, .{ .name = "c_ngtcp2", .module = tc.createModule() }) catch @panic("OOM");
    }
    if (p.have_dpdk) {
        const tc = b.addTranslateC(.{
            .root_source_file = b.path("zig/src/c/c_dpdk.h"),
            .target = target,
            .optimize = optimize,
        });
        tc.addIncludePath(.{ .cwd_relative = "/usr/include/dpdk" });
        tc.addIncludePath(.{ .cwd_relative = "/usr/include/x86_64-linux-gnu/dpdk" });
        imports.append(b.allocator, .{ .name = "c_dpdk", .module = tc.createModule() }) catch @panic("OOM");
    }

    const module_options: std.Build.Module.CreateOptions = .{
        .root_source_file = b.path("zig/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = imports.toOwnedSlice(b.allocator) catch @panic("OOM"),
    };
    const mod = if (name) |n| b.addModule(n, module_options) else b.createModule(module_options);

    // VM actors: zwasm package + embedded guest binaries.
    const zwasm_dep = b.dependency("zwasm", .{ .target = target, .optimize = optimize });
    mod.addImport("zwasm", zwasm_dep.module("zwasm"));
    const guest_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    for ([_]u32{ 1, 2 }) |version| {
        const guest_options = b.addOptions();
        guest_options.addOption(u32, "guest_version", version);
        const guest_mod = b.createModule(.{
            .root_source_file = b.path("zig/src/vm_guest.zig"),
            .target = guest_target,
            .optimize = .fast,
        });
        guest_mod.addImport("guest_options", guest_options.createModule());
        const guest = b.addExecutable(.{
            .name = if (version == 1) "vm-guest-v1" else "vm-guest-v2",
            .root_module = guest_mod,
        });
        guest.entry = .disabled;
        guest.rdynamic = true;
        guest.stack_size = 16 * 1024;
        mod.addAnonymousImport(if (version == 1) "vm_guest_v1" else "vm_guest_v2", .{
            .root_source_file = guest.getEmittedBin(),
        });
    }
    mod.addAnonymousImport("protocol_v2_golden", .{
        .root_source_file = b.path("zig/tests/protocol_v2_golden.txt"),
    });
    linkDeps(mod, p);
    return mod;
}

fn linkDeps(mod: *std.Build.Module, p: Probes) void {
    if (p.have_openssl) {
        mod.linkSystemLibrary("ssl", .{});
        mod.linkSystemLibrary("crypto", .{});
    }
    if (std.mem.eql(u8, p.lsm_backend, "rocksdb")) {
        mod.linkSystemLibrary("rocksdb", .{});
    } else if (std.mem.eql(u8, p.lsm_backend, "leveldb")) {
        mod.linkSystemLibrary("leveldb", .{});
    }
    if (p.have_ngtcp2) mod.linkSystemLibrary("ngtcp2", .{});
    if (p.have_dpdk) mod.linkSystemLibrary("rte_eal", .{});
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(
        std.builtin.Optimize,
        "optimize",
        "Optimization mode (default ReleaseFast)",
    ) orelse .fast;

    const wired = beatModuleNamed(b, target, optimize, "beat");

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("zig/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "beat", .module = wired }},
    });
    // main.zig imports sibling files directly; give it the same
    // named imports the library module carries.
    var it = wired.import_table.iterator();
    while (it.next()) |entry| {
        exe_mod.addImport(entry.key_ptr.*, entry.value_ptr.*);
    }
    const exe = b.addExecutable(.{ .name = "beat-zig", .root_module = exe_mod });
    b.installArtifact(exe);

    const tests = b.addTest(.{ .root_module = wired });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run library tests").dependOn(&run_tests.step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    b.step("run", "Run the beat-zig server").dependOn(&run_cmd.step);
}
