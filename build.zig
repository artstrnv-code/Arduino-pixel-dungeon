const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .avr,
        .cpu_model = .{ .explicit = &std.Target.avr.cpu.atmega328p },
        .os_tag = .freestanding,
        .abi = .none,
    });

    const optimize = b.standardOptimizeOption(.{
        .preferred_optimize_mode = .ReleaseSmall,
    });

    const exe = b.addExecutable(.{
        .name = "arduino",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/start.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    exe.setLinkerScript(b.path("src/linker.ld"));
    exe.bundle_compiler_rt = false;

    b.installArtifact(exe);

    // Генерируем Intel HEX файл (вырезает виртуальные смещения 0x800000 из ELF)
    const hex = b.addObjCopy(exe.getEmittedBin(), .{
        .format = .hex,
    });
    const install_hex = b.addInstallBinFile(hex.getOutput(), "arduino.hex");
    b.getInstallStep().dependOn(&install_hex.step);

    // ===== Загрузка на Arduino =====
    const tty = b.option([]const u8, "tty", "COM-порт") orelse "COM6";

    const upload = b.step("upload", "Прошить Arduino через avrdude");

    const avrdude = b.addSystemCommand(&.{
        "avrdude",
        "-c", "arduino",
        "-p", "atmega328p",
        "-P", tty,
        "-b", "115200",
        "-D",
        "-U",
    });

    // Передаём именно сгенерированный .hex файл с явным форматом :i
    avrdude.addPrefixedFileArg("flash:w:", hex.getOutput());

    upload.dependOn(&avrdude.step);
}
