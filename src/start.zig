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

export fn __mulsi3(a_in: u32, b_in: u32) callconv(.c) u32 {
    var a = a_in;
    var b = b_in;
    var res: u32 = 0;
    while (b != 0) {
        if ((b & 1) != 0) res +%= a;
        a <<= 1;
        b >>= 1;
    }
    return res;
}

export fn __udivmodqi4(num: u8, den: u8) callconv(.c) u16 {
    var q: u8 = 0;
    var r: u8 = num;
    if (den != 0) while (r >= den) {
        r -= den;
        q += 1;
    };
    return (@as(u16, r) << 8) | q;
}

export fn __udivmodsi4(num: u32, den: u32, rem_p: ?*u32) callconv(.c) u32 {
    var q: u32 = 0;
    var r: u32 = 0;
    var i: u6 = 32;
    while (i > 0) {
        i -= 1;
        r = (r << 1) | ((num >> @intCast(i)) & 1);
        if (r >= den) {
            r -= den;
            q |= (@as(u32, 1) << @intCast(i));
        }
    }
    if (rem_p) |ptr| ptr.* = r;
    return q;
}

export fn __divmodsi4(num: i32, den: i32, rem_p: ?*i32) callconv(.c) i32 {
    const neg_num = num < 0;
    const neg_den = den < 0;
    const unum: u32 = if (neg_num) @bitCast(-%num) else @bitCast(num);
    const uden: u32 = if (neg_den) @bitCast(-%den) else @bitCast(den);

    var urem: u32 = 0;
    const uq = __udivmodsi4(unum, uden, &urem);

    if (rem_p) |ptr| {
        const srem: i32 = @bitCast(urem);
        ptr.* = if (neg_num) -%srem else srem;
    }
    const sq: i32 = @bitCast(uq);
    return if (neg_num != neg_den) -%sq else sq;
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

export fn __divmodhi4(num: i16, den: i16, rem_p: ?*i16) callconv(.c) i16 {
    const neg_num = num < 0;
    const neg_den = den < 0;
    const unum: u16 = if (neg_num) @bitCast(-%num) else @bitCast(num);
    const uden: u16 = if (neg_den) @bitCast(-%den) else @bitCast(den);

    var urem: u16 = 0;
    const uq = __udivmodhi4(unum, uden, &urem);

    if (rem_p) |ptr| {
        const srem: i16 = @bitCast(urem);
        ptr.* = if (neg_num) -%srem else srem;
    }
    const sq: i16 = @bitCast(uq);
    return if (neg_num != neg_den) -%sq else sq;
}
