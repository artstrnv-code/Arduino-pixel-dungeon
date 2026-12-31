// src/hal.zig — Hardware Abstraction Layer (ATmega328P + SSD1306 + Fixed Center Joystick)

const gfx = @import("graphics.zig");

pub const DDRB = @as(*volatile u8, @ptrFromInt(0x24));
pub const PORTB = @as(*volatile u8, @ptrFromInt(0x25));
pub const PINB = @as(*volatile u8, @ptrFromInt(0x23));
pub const DDRC = @as(*volatile u8, @ptrFromInt(0x27));
pub const PORTC = @as(*volatile u8, @ptrFromInt(0x28));
pub const DDRD = @as(*volatile u8, @ptrFromInt(0x2A));
pub const PORTD = @as(*volatile u8, @ptrFromInt(0x2B));

const ADMUX = @as(*volatile u8, @ptrFromInt(0x7C));
const ADCSRA = @as(*volatile u8, @ptrFromInt(0x7A));
const ADCL = @as(*volatile u8, @ptrFromInt(0x78));
const ADCH = @as(*volatile u8, @ptrFromInt(0x79));

const TWBR = @as(*volatile u8, @ptrFromInt(0xB8));
const TWSR = @as(*volatile u8, @ptrFromInt(0xB9));
const TWDR = @as(*volatile u8, @ptrFromInt(0xBB));
const TWCR = @as(*volatile u8, @ptrFromInt(0xBC));

extern var __bss_end: u8;

pub const NavState = struct {
    hold_ticks: u8 = 0,
    prev_btn: bool = false,
};

pub const NavEvent = struct {
    dx: i8 = 0,
    dy: i8 = 0,
    click: bool = false,
};

pub fn init() void {
    DDRD.* |= 20;
    DDRB.* |= 33;
    DDRB.* &= ~@as(u8, 8);
    PORTB.* |= 8;
    DDRC.* &= ~@as(u8, 3);
    PORTC.* &= ~@as(u8, 3);

    delay_ms(80);
    oled_init();
}

pub fn delay_ms(ms: u16) void {
    var i: u16 = 0;
    while (i < ms) : (i += 1) {
        var j: u16 = 0;
        while (j < 2000) : (j += 1) asm volatile ("nop");
    }
}

inline fn stack_ptr() u16 {
    var spl: u8 = 0;
    var sph: u8 = 0;
    asm volatile (
        \\ in %[l], 0x3d
        \\ in %[h], 0x3e
        : [l] "=r" (spl),
          [h] "=r" (sph),
    );
    return (@as(u16, sph) << 8) | @as(u16, spl);
}

pub fn used_sram() u16 {
    return @as(u16, 0x0900) -% stack_ptr();
}

pub fn free_sram() u16 {
    const sp = stack_ptr();
    const bss_end = @intFromPtr(&__bss_end);
    return if (sp > bss_end) sp - bss_end else 0;
}

pub fn set_leds(red: bool, yellow: bool, green: bool, builtin: bool) void {
    if (red) PORTD.* |= 4 else PORTD.* &= ~@as(u8, 4);
    if (yellow) PORTD.* |= 16 else PORTD.* &= ~@as(u8, 16);
    if (green) PORTB.* |= 1 else PORTB.* &= ~@as(u8, 1);
    if (builtin) PORTB.* |= 32 else PORTB.* &= ~@as(u8, 32);
}

pub fn adc_read(ch: u8) i16 {
    ADMUX.* = 64 | (ch & 7);
    ADCSRA.* = 199;
    var g: u16 = 5000;
    while ((ADCSRA.* & 64) != 0 and g > 0) : (g -= 1) {}
    const l = ADCL.*;
    const h = ADCH.*;
    return @as(i16, @intCast((@as(u16, h) << 8) | @as(u16, l)));
}

pub inline fn btn_pressed() bool {
    return (PINB.* & 8) == 0;
}

pub fn poll_nav(nav: *NavState) NavEvent {
    const btn = btn_pressed();
    const click = btn and !nav.prev_btn;
    nav.prev_btn = btn;

    const ax = adc_read(0) - 512;
    const ay = adc_read(1) - 512;

    var raw_dx: i8 = 0;
    var raw_dy: i8 = 0;
    if (ax > 280) raw_dx = 1 else if (ax < -280) raw_dx = -1;
    if (ay < -250) raw_dy = -1 else if (ay > 280) raw_dy = 1;

    // A screen can open while the stick is still held. Require three
    // consecutive centered samples before accepting a new direction so one
    // noisy ADC sample cannot immediately start scrolling the new screen.
    if ((nav.hold_ticks & 0x80) != 0) {
        if (raw_dx == 0 and raw_dy == 0) {
            const centered_reads = nav.hold_ticks & 0x7F;
            nav.hold_ticks = if (centered_reads >= 2) 0 else 0x80 | (centered_reads + 1);
        } else {
            nav.hold_ticks = 0x80;
        }
        return .{ .dx = 0, .dy = 0, .click = click };
    }

    if (raw_dx == 0 and raw_dy == 0) {
        nav.hold_ticks = 0;
        return .{ .dx = 0, .dy = 0, .click = click };
    }

    var fire = false;
    if (nav.hold_ticks == 0) {
        fire = true;
        nav.hold_ticks = 1;
    } else {
        nav.hold_ticks += 1;
        if (nav.hold_ticks >= 9) {
            fire = true;
            nav.hold_ticks = 3;
        }
    }

    return .{
        .dx = if (fire) raw_dx else 0,
        .dy = if (fire) raw_dy else 0,
        .click = click,
    };
}

fn twi_wait() bool {
    var t: u16 = 4000;
    while ((TWCR.* & 128) == 0) {
        t -%= 1;
        if (t == 0) {
            TWCR.* = 0;
            TWCR.* = 4;
            return false;
        }
    }
    return true;
}

fn twi_start() bool {
    TWCR.* = 164;
    return twi_wait() and ((TWSR.* & 248) == 8 or (TWSR.* & 248) == 16);
}

fn twi_stop() void {
    TWCR.* = 148;
    var t: u16 = 4000;
    while ((TWCR.* & 16) != 0) {
        t -%= 1;
        if (t == 0) break;
    }
}

fn twi_write(d: u8) bool {
    TWDR.* = d;
    TWCR.* = 132;
    return twi_wait() and ((TWSR.* & 248) == 24 or (TWSR.* & 248) == 40);
}

pub fn cmd(c: u8) void {
    if (!twi_start()) return;
    if (twi_write(120) and twi_write(0)) _ = twi_write(c);
    twi_stop();
}

const oled_init_seq linksection(".text") = [_]u8{
    174, 213, 240, 168, 63, 211, 0,   64,  141, 20,  32,  2,  161,
    200, 218, 18,  129, 207, 217, 241, 219, 64,  46,  164, 166, 175,
};

fn oled_init() void {
    TWSR.* = 0;
    TWBR.* = 16;
    TWCR.* = 4;
    PORTC.* |= 48;
    if (twi_start()) {
        _ = twi_write(120);
        twi_stop();
    }
    const base = @intFromPtr(&oled_init_seq);
    var i: u16 = 0;
    while (i < oled_init_seq.len) : (i += 1) {
        const c = asm volatile (
            \\ lpm %[res], Z
            : [res] "=r" (-> u8),
            : [addr] "z" (base +% i),
        );
        cmd(c);
    }
}

fn set_cursor(page: u8, col: u8) void {
    cmd(176 + page);
    cmd(col & 15);
    cmd(16 | (col >> 4));
}

fn begin_data_stream(page: u8, col: u8) bool {
    set_cursor(page, col);
    if (!twi_start()) return false;
    if (!twi_write(120) or !twi_write(64)) {
        twi_stop();
        return false;
    }
    return true;
}

inline fn telegraph_col(col_idx: u8, edge_mask: u8) u8 {
    var b: u8 = 0;
    if ((edge_mask & 1) != 0 and col_idx == 0) b |= 0xFF;
    if ((edge_mask & 2) != 0 and col_idx == 7) b |= 0xFF;
    if ((edge_mask & 4) != 0) b |= 0x01;
    if ((edge_mask & 8) != 0) b |= 0x80;
    return b;
}

pub fn stream_sprite_ex(page: u8, grid_x: u8, sp: gfx.Sprite, focused: bool, edge_mask: u8) void {
    if (!begin_data_stream(page, grid_x << 3)) return;

    var i: u8 = 0;
    while (i < 8) : (i += 1) {
        var pix = gfx.sprite_byte(sp, i);
        if (edge_mask != 0) pix ^= telegraph_col(i, edge_mask);
        if (focused) pix ^= gfx.focus_col(i);
        _ = twi_write(pix);
    }
    twi_stop();
}

pub fn stream_sprite(page: u8, grid_x: u8, sp: gfx.Sprite, focused: bool) void {
    stream_sprite_ex(page, grid_x, sp, focused, 0);
}

pub fn stream_char_inv(page: u8, col: u8, ch: u8, inv: bool) void {
    if (!begin_data_stream(page, col)) return;

    var i: u8 = 0;
    while (i < 6) : (i += 1) {
        const base: u8 = if (i < 5) gfx.glyph_byte(ch, i) else 0;
        _ = twi_write(if (inv) ~base else base);
    }
    twi_stop();
}

pub fn stream_char(page: u8, col: u8, ch: u8) void {
    stream_char_inv(page, col, ch, false);
}

pub fn stream_text_inv(page: u8, col_in: u8, id: gfx.TextId, inv: bool) u8 {
    var reader = gfx.TextReader.init(id);
    var c = col_in;
    while (reader.next()) |ch| {
        stream_char_inv(page, c, ch, inv);
        c += 6;
    }
    return c;
}

pub fn stream_text(page: u8, col_in: u8, id: gfx.TextId) u8 {
    return stream_text_inv(page, col_in, id, false);
}

pub fn stream_num(page: u8, col: u8, val: u16, digits: u8) void {
    var v = val;
    var c = col;
    if (digits >= 3) {
        var d2: u8 = 0;
        while (v >= 100 and d2 < 9) {
            v -= 100;
            d2 += 1;
        }
        stream_char(page, c, '0' + d2);
        c += 6;
    }
    if (digits >= 2) {
        var d1: u8 = 0;
        while (v >= 10 and d1 < 9) {
            v -= 10;
            d1 += 1;
        }
        stream_char(page, c, '0' + d1);
        c += 6;
    }
    const d0: u8 = if (v > 9) 9 else @intCast(v);
    stream_char(page, c, '0' + d0);
}

pub fn stream_hex(page: u8, col: u8, val: u16) void {
    var i: u8 = 0;
    while (i < 4) : (i += 1) {
        const nib: u8 = @intCast((val >> @intCast((3 - i) * 4)) & 15);
        stream_char(page, col + i * 6, if (nib < 10) ('0' + nib) else ('A' + nib - 10));
    }
}

pub fn clear_screen() void {
    var p: u8 = 0;
    while (p < 8) : (p += 1) {
        var gx: u8 = 0;
        while (gx < 16) : (gx += 1) stream_sprite(p, gx, .empty, false);
    }
}
