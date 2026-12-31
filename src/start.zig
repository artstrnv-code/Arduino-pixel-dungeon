const main = @import("main.zig");

// Вектор сброса и прерываний ATmega328P (26 векторов по 4 байта)
comptime {
    asm (
        \\ .section .vectors, "ax", @progbits
        \\ jmp _start
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
        \\ jmp _unhandled
    );
}

export fn _unhandled() void {
    while (true) {}
}

export fn _start() callconv(.c) noreturn {
    // Отключаем прерывания, обнуляем SREG и ставим стек в конец SRAM (0x08FF для ATmega328P)
    asm volatile (
        \\ cli
        \\ eor r1, r1
        \\ out 0x3f, r1
        \\ ldi r28, 0xFF
        \\ ldi r29, 0x08
        \\ out 0x3d, r28
        \\ out 0x3e, r29
        ::: .{ .r1 = true, .r28 = true, .r29 = true }
    );

    // Копируем .data из flash в RAM
    asm volatile (
        \\ ldi r30, lo8(__data_load_start)
        \\ ldi r31, hi8(__data_load_start)
        \\ ldi r26, lo8(__data_start)
        \\ ldi r27, hi8(__data_start)
        \\ ldi r24, lo8(__data_end)
        \\ ldi r25, hi8(__data_end)
        \\ rjmp 1f
        \\ 0:
        \\ lpm r18, Z+
        \\ st X+, r18
        \\ 1:
        \\ cp r26, r24
        \\ cpc r27, r25
        \\ brne 0b
        ::: .{ .r18 = true, .r24 = true, .r25 = true, .r26 = true, .r27 = true, .r30 = true, .r31 = true, .memory = true }
    );

    // Обнуляем .bss
    asm volatile (
        \\ ldi r26, lo8(__bss_start)
        \\ ldi r27, hi8(__bss_start)
        \\ ldi r24, lo8(__bss_end)
        \\ ldi r25, hi8(__bss_end)
        \\ ldi r18, 0
        \\ rjmp 1f
        \\ 0:
        \\ st X+, r18
        \\ 1:
        \\ cp r26, r24
        \\ cpc r27, r25
        \\ brne 0b
        ::: .{ .r18 = true, .r24 = true, .r25 = true, .r26 = true, .r27 = true, .memory = true }
    );

    main.main();
}

// ===================== Runtime-функции для AVR (-fno-compiler-rt) =====================

export fn memset(dest: [*]u8, val: u8, n: usize) callconv(.c) [*]u8 {
    var i: usize = 0;
    while (i < n) : (i += 1) {
        dest[i] = val;
    }
    return dest;
}

export fn memcpy(dest: [*]u8, src: [*]const u8, len: usize) callconv(.c) [*]u8 {
    var i: usize = 0;
    while (i < len) : (i += 1) {
        dest[i] = src[i];
    }
    return dest;
}

export fn __udivmodhi4(num: u16, den: u16, rem_p: ?*u16) callconv(.c) u16 {
    var q: u16 = 0;
    var r: u16 = 0;
    var i: u5 = 16;
    while (i > 0) {
        i -= 1;
        r = (r << 1) | ((num >> @intCast(i)) & 1);
        if (r >= den) {
            r -= den;
            q |= (@as(u16, 1) << @intCast(i));
        }
    }
    if (rem_p) |ptr| ptr.* = r;
    return q;
}

