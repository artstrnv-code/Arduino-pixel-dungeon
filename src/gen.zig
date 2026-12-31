// src/gen.zig — Оптимизированный генератор этажей PD (inline-геометрия, 8-битная арифметика, 90 байт FloorState)

const gfx = @import("graphics.zig");

// Map and viewport coordinates fit in a signed byte; hash inputs stay i16 so
// the seed mixing keeps its original range and behavior.
pub const MAP_W: i8 = 24;
pub const MAP_H: i8 = 15;
pub const MAX_ROOMS: usize = 6;
pub const MAX_FLOORS: u8 = 10;

pub const Room = struct {
    x0: i8 = 0,
    y0: i8 = 0,
    w: i8 = 0,
    h: i8 = 0,

    pub inline fn cx(self: Room) i8 {
        return @as(i8, self.x0) + (@as(i8, self.w) >> 1);
    }

    pub inline fn cy(self: Room) i8 {
        return @as(i8, self.y0) + (@as(i8, self.h) >> 1);
    }

    pub fn contains(self: Room, wx: i8, wy: i8) bool {
        return wx >= self.x0 and wx < @as(i8, self.x0) + self.w and
            wy >= self.y0 and wy < @as(i8, self.y0) + self.h;
    }

    pub fn onWallRing(self: Room, wx: i8, wy: i8) bool {
        const x1 = @as(i8, self.x0) + self.w;
        const y1 = @as(i8, self.y0) + self.h;
        const in_x = (wx >= @as(i8, self.x0) - 1 and wx <= x1);
        const in_y = (wy >= @as(i8, self.y0) - 1 and wy <= y1);
        return in_x and in_y and !self.contains(wx, wy);
    }
};

pub noinline fn getRoom(fl: u8, seed: u16, idx: usize) Room {
    if (fl == 5) {
        return switch (idx) {
            0 => .{ .x0 = 2, .y0 = 2, .w = 4, .h = 4 },
            1 => .{ .x0 = 8, .y0 = 2, .w = 14, .h = 11 },
            2 => .{ .x0 = 2, .y0 = 9, .w = 4, .h = 4 },
            else => .{ .x0 = 2, .y0 = 2, .w = 3, .h = 3 },
        };
    }

    // The merchant needs a wider fixed room so every listed item has a cell.
    if (fl == 6 and idx == 5) {
        return .{ .x0 = 1, .y0 = 7, .w = 7, .h = 6 };
    }

    const idx8: u8 = @intCast(idx);
    const sec_x: i8 = switch (idx8) {
        0, 5 => 1,
        1, 4 => 9,
        else => 17,
    };
    const sec_y: i8 = if (idx8 < 3) 1 else 8;

    const h = hash2d(@as(i16, idx8) * 17 + 3, @as(i16, fl) * 29 + 7, seed);
    const rw: u8 = 3 + @as(u8, @intCast(h & 3));
    const rh: u8 = 3 + @as(u8, @intCast((h >> 2) & 1));
    const max_ox: u8 = 6 - rw;
    const max_oy: u8 = 5 - rh;
    const roll_x: u8 = @intCast((h >> 4) & 3);
    const roll_y: u8 = @intCast((h >> 6) & 3);
    // Both rolls are in 0..3. Spell out the tiny modulo domains so AVR does
    // not need a general runtime division for a room offset.
    const ox: i8 = switch (max_ox) {
        0 => 0,
        1 => @intCast(roll_x & 1),
        2 => @intCast(if (roll_x == 3) 0 else roll_x),
        else => @intCast(roll_x),
    };
    const oy: i8 = if (max_oy == 1)
        @intCast(roll_y & 1)
    else
        @intCast(if (roll_y == 3) 0 else roll_y);

    return .{
        .x0 = sec_x + ox,
        .y0 = sec_y + oy,
        .w = @intCast(rw),
        .h = @intCast(rh),
    };
}

pub fn startXY(fl: u8, seed: u16) struct { x: i8, y: i8 } {
    if (fl == 10) return .{ .x = 3, .y = 7 };
    const r0 = getRoom(fl, seed, 0);
    return .{ .x = r0.cx(), .y = r0.cy() };
}

pub fn stairsDownXY(fl: u8, seed: u16) struct { x: i8, y: i8 } {
    if (fl == 5) return .{ .x = 15, .y = 7 };
    if (fl == 10) return .{ .x = 3, .y = 7 };
    const r4 = getRoom(fl, seed, 4);
    return .{ .x = r4.cx(), .y = r4.cy() };
}

// 90 байт битовых карт SRAM и режим расширенной арены:
// altered: открытые двери, вытоптанная трава, подобранный лут, сработавшие ловушки
// revealed: выращенная трава + раскрытые поиском секретные двери и ловушки
pub const FloorState = struct {
    altered: [45]u8 = @splat(0),
    revealed: [45]u8 = @splat(0),
    tengu_arena_expanded: bool = false,

    pub fn reset(self: *FloorState) void {
        @memset(&self.altered, 0);
        @memset(&self.revealed, 0);
        self.tengu_arena_expanded = false;
    }

    fn bitIndex(wx: i8, wy: i8) ?struct { byte: u8, mask: u8 } {
        if (wx < 0 or wy < 0 or wx >= MAP_W or wy >= MAP_H) return null;
        const y8: u16 = @intCast(wy);
        const x8: u16 = @intCast(wx);
        const idx: u16 = (y8 << 4) + (y8 << 3) + x8;
        return .{
            .byte = @intCast(idx >> 3),
            .mask = @as(u8, 1) << @intCast(idx & 7),
        };
    }

    pub fn isAltered(self: *const FloorState, wx: i8, wy: i8) bool {
        const bi = bitIndex(wx, wy) orelse return false;
        return (self.altered[bi.byte] & bi.mask) != 0;
    }

    pub fn setAltered(self: *FloorState, wx: i8, wy: i8) void {
        const bi = bitIndex(wx, wy) orelse return;
        self.altered[bi.byte] |= bi.mask;
    }

    pub fn isRevealed(self: *const FloorState, wx: i8, wy: i8) bool {
        const bi = bitIndex(wx, wy) orelse return false;
        return (self.revealed[bi.byte] & bi.mask) != 0;
    }

    pub fn setRevealed(self: *FloorState, wx: i8, wy: i8) void {
        const bi = bitIndex(wx, wy) orelse return;
        self.revealed[bi.byte] |= bi.mask;
    }

    pub fn addGrownGrass(self: *FloorState, wx: i8, wy: i8) void {
        const bi = bitIndex(wx, wy) orelse return;
        self.revealed[bi.byte] |= bi.mask;
        self.altered[bi.byte] &= ~bi.mask;
    }
};

pub const ItemKind = enum(u8) {
    none = 0,
    ration,
    meat_raw,
    meat_cooked,
    meat_stewed,
    wand_missile,
    wand_regrowth,
    dew_vial,
    sword,
    spear,
    dagger,
    bow,
    cloak,
    armor_cloth,
    armor_leather,
    stone,
    seal,
    key,
    rose,
    // 4 вида семян (19..22)
    seed_fire,
    seed_sun,
    seed_ice,
    seed_sorrow,
    // 6 видов зелий (23..28)
    pot_heal,
    pot_flame,
    pot_gas,
    pot_invis,
    pot_frost,
    pot_pure,
    // 6 видов свитков (29..34)
    scr_upgrade,
    scr_ident,
    scr_lullaby,
    scr_tele,
    scr_rage,
    scr_rechg,
    ring_agility,
    ring_accuracy,
    ring_protection,
    ring_elements,
    ring_wealth,
    seed_pouch,
    missile_quiver,
    wand_holster,
    scroll_holder,
    corpse_dust,
    tengu_mask,
};

pub inline fn isSeed(k: ItemKind) bool {
    const v = @intFromEnum(k);
    return v >= @intFromEnum(ItemKind.seed_fire) and v <= @intFromEnum(ItemKind.seed_sorrow);
}

pub inline fn isPotion(k: ItemKind) bool {
    const v = @intFromEnum(k);
    return v >= @intFromEnum(ItemKind.pot_heal) and v <= @intFromEnum(ItemKind.pot_pure);
}

pub inline fn isScroll(k: ItemKind) bool {
    const v = @intFromEnum(k);
    return v >= @intFromEnum(ItemKind.scr_upgrade) and v <= @intFromEnum(ItemKind.scr_rechg);
}

pub inline fn isRing(k: ItemKind) bool {
    return @intFromEnum(k) >= @intFromEnum(ItemKind.ring_agility) and
        @intFromEnum(k) <= @intFromEnum(ItemKind.ring_wealth);
}

pub noinline fn hash2d(x: i16, y: i16, seed: u16) u16 {
    var h: u16 = @bitCast(x *% 3747 +% y *% 6682 +% @as(i16, @bitCast(seed)));
    h ^= h >> 7;
    h *%= 2246;
    h ^= h >> 8;
    return h;
}

fn onLCorridor(x1: i8, y1: i8, x2: i8, y2: i8, wx: i8, wy: i8) bool {
    if (wy == y1 and wx >= @min(x1, x2) and wx <= @max(x1, x2)) return true;
    if (wx == x2 and wy >= @min(y1, y2) and wy <= @max(y1, y2)) return true;
    return false;
}

pub fn rawTile(fl: u8, wx: i8, wy: i8, seed: u16) gfx.Sprite {
    return rawTileMode(fl, wx, wy, seed, false);
}

pub fn rawTileMode(fl: u8, wx: i8, wy: i8, seed: u16, arena_expanded: bool) gfx.Sprite {
    if (wx <= 0 or wy <= 0 or wx >= MAP_W - 1 or wy >= MAP_H - 1) return .wall;

    if (fl == 10) {
        if (wx == 3 and wy == 7) return .stairs_up;
        if (arena_expanded) return .floor;
        return if (wx >= 2 and wx <= 9 and wy >= 4 and wy <= 10) .floor else .wall;
    }

    if (fl == 5) {
        const r0 = getRoom(5, seed, 0);
        const r1 = getRoom(5, seed, 1);
        const r2 = getRoom(5, seed, 2);
        if (r0.contains(wx, wy)) {
            return if (wx == r0.cx() and wy == r0.cy()) .stairs_up else .floor;
        }
        if (r2.contains(wx, wy)) {
            if ((wx == r2.x0 or wx == r2.x0 + r2.w - 1) and (wy == r2.y0 or wy == r2.y0 + r2.h - 1)) return .chest;
            return .floor;
        }
        if (wx == 15 and wy == 7) return .stairs_down;
        if (r1.contains(wx, wy)) {
            const h = hash2d(@as(i16, wx), @as(i16, wy), seed ^ 0x55AA);
            if ((h & 7) == 0) return .water;
            if ((h & 15) == 3) return .grass_high;
            return .floor;
        }
        if (onLCorridor(r0.cx(), r0.cy(), r1.x0, r0.cy(), wx, wy) or
            onLCorridor(r0.cx(), r0.cy(), r2.cx(), r2.y0, wx, wy))
        {
            if (r0.onWallRing(wx, wy) or r1.onWallRing(wx, wy) or r2.onWallRing(wx, wy)) return .door_closed;
            return .floor;
        }
        return .wall;
    }

    const dew_idx: usize = if ((seed & 1) == 0) 1 else 3;
    var idx: usize = 0;
    while (idx < MAX_ROOMS) : (idx += 1) {
        const rm = getRoom(fl, seed, idx);
        if (!rm.contains(wx, wy)) continue;

        const rcx = rm.cx();
        const rcy = rm.cy();

        if (idx == 0) {
            return if (wx == rcx and wy == rcy) .stairs_up else .floor;
        }
        if (idx == 4 and wx == rcx and wy == rcy) return .stairs_down;

        if (idx == 2) {
            if (wx == rcx and wy == rcy) {
                if (fl == 2) return .rose;
                if (fl == 1 or fl == 4) return .key;
                if (fl == 7) return .floor;
                return .alchemy_pot;
            }
            if (fl == 4 and wx == rm.x0 and wy == rm.y0) return .alchemy_pot;
        }

        if (idx == 5) {
            if (fl == 6) return .floor;
            if (wx == rcx and wy == rcy) return .chest;
            if (wx == rm.x0 and wy == rm.y0) return .ration;
            if (wx == rm.x0 + rm.w - 1 and wy == rm.y0 + rm.h - 1) return .gold;
            return .floor;
        }

        if (fl == 1 and idx == dew_idx and wx == rcx and wy == rcy) {
            return .dew_vial;
        }

        const chash = hash2d(@as(i16, wx), @as(i16, wy), seed +% @as(u16, fl) * 17);
        if (wx == rcx and wy == rcy) {
            if ((chash & 15) == 0) return .ring;
            return switch (@as(u8, @intCast(chash & 7))) {
                0, 1 => .chest,
                2 => .gold,
                3 => .potion,
                4 => .scroll,
                5 => .ration,
                6 => .meat_raw,
                else => .dew,
            };
        }
        const low4: u8 = @intCast(chash & 15);
        if (low4 == 7) return .water;
        if (low4 == 11 or low4 == 12) return .grass_high;
        const low5: u8 = @intCast(chash & 31);
        if (low5 == 19) return .trap_fire;
        if (low5 == 23) return .trap_poison;
        return .floor;
    }

    var on_corr = false;
    var i: usize = 0;
    while (i < 4) : (i += 1) {
        const ra = getRoom(fl, seed, i);
        const rb = getRoom(fl, seed, i + 1);
        if (onLCorridor(ra.cx(), ra.cy(), rb.cx(), rb.cy(), wx, wy)) {
            on_corr = true;
            break;
        }
    }

    const r5 = getRoom(fl, seed, 5);
    if (!on_corr) {
        const r3 = getRoom(fl, seed, 3);
        on_corr = onLCorridor(r3.cx(), r3.cy(), r5.cx(), r5.cy(), wx, wy);
    }

    if (on_corr) {
        if (r5.onWallRing(wx, wy)) {
            return if (fl == 2 or fl == 3) .secret_door else if (fl == 6) .door_closed else .door_locked;
        }
        var r_idx: usize = 0;
        while (r_idx < 5) : (r_idx += 1) {
            if (getRoom(fl, seed, r_idx).onWallRing(wx, wy)) return .door_closed;
        }
        return .floor;
    }

    return .wall;
}

// Tile state is resolved from many gameplay and drawing paths. Keep one shared
// implementation instead of copying the resolver into each caller.
pub noinline fn tileAt(fl: u8, wx: i8, wy: i8, seed: u16, state: *const FloorState) gfx.Sprite {
    const raw = rawTileMode(fl, wx, wy, seed, state.tengu_arena_expanded);
    const altered = state.isAltered(wx, wy);
    const rev = state.isRevealed(wx, wy);

    if (isFloorPickup(raw)) return if (altered) .floor else raw;

    if (raw == .floor and rev) {
        return if (altered) .grass_trampled else .grass_high;
    }

    return switch (raw) {
        .door_closed, .door_locked => if (altered) .door_open else raw,
        .secret_door => if (altered) .door_open else if (rev) .door_closed else .wall,
        .trap_fire, .trap_poison => if (altered) .floor else if (rev) raw else .floor,
        .grass_high => if (altered) .grass_trampled else .grass_high,
        else => raw,
    };
}

pub inline fn isWalkable(sp: gfx.Sprite) bool {
    return switch (sp) {
        .wall, .door_locked, .secret_door => false,
        else => true,
    };
}

// Shared classification for loose loot: rendering hides picked-up instances,
// and revisiting a floor restores the same cells as already altered.
pub noinline fn isFloorPickup(sp: gfx.Sprite) bool {
    return switch (sp) {
        .chest, .ration, .meat_raw, .dew, .dew_vial, .ring, .key, .potion, .scroll, .rose, .gold => true,
        else => false,
    };
}

pub fn rollSeed(fl: u8, wx: i8, wy: i8, seed: u16) ItemKind {
    const h = hash2d(@as(i16, wx) * 5, @as(i16, wy) * 9, seed +% @as(u16, fl) * 41);
    return @enumFromInt(@intFromEnum(ItemKind.seed_fire) + @as(u8, @intCast(h & 3)));
}

pub fn rollGroundItem(fl: u8, wx: i8, wy: i8, seed: u16, is_potion: bool) ItemKind {
    const h = hash2d(@as(i16, wx) * 7, @as(i16, wy) * 11, seed +% @as(u16, fl) * 23);
    const roll: u8 = @intCast(h & 7);
    const idx: u8 = if (roll >= 6) roll - 6 else roll;
    return if (is_potion)
        @enumFromInt(@intFromEnum(ItemKind.pot_heal) + idx)
    else
        @enumFromInt(@intFromEnum(ItemKind.scr_upgrade) + idx);
}

pub fn rollChestLoot(fl: u8, wx: i8, wy: i8, seed: u16, is_vault: bool) ItemKind {
    const h = hash2d(@as(i16, wx) * 3, @as(i16, wy) * 5, seed +% @as(u16, fl) * 31);
    const r: u8 = @intCast(h & 7);
    if (is_vault) {
        return switch (r) {
            0 => .scr_upgrade,
            1 => .wand_regrowth,
            2 => .spear,
            3 => .armor_leather,
            4 => .pot_heal,
            5 => .wand_missile,
            6 => rollRing(fl, wx, wy, seed),
            else => .ration,
        };
    }
    return switch (r) {
        0 => .scr_upgrade,
        1 => .pot_heal,
        2 => .pot_gas,
        3 => .scr_lullaby,
        4 => .spear,
        5 => .armor_leather,
        6 => .wand_regrowth,
        else => .ration,
    };
}

pub fn rollRing(fl: u8, wx: i8, wy: i8, seed: u16) ItemKind {
    const h = hash2d(@as(i16, wx) * 13, @as(i16, wy) * 17, seed +% @as(u16, fl) * 47);
    const idx: u8 = @intCast(h % 5);
    return @enumFromInt(@intFromEnum(ItemKind.ring_agility) + idx);
}

