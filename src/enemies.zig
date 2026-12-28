// src/enemies.zig — Компактный пул мобов (6 байт/враг), гноллы, быстрые крабы (2 хода), Грустный Призрак и босс Гу

const gfx = @import("graphics.zig");
const gen = @import("gen.zig");

pub const MAX_ENEMIES: usize = 6;

pub const EnemyKind = enum(u8) {
    none = 0,
    rat,
    gnoll,
    crab,
    fly,
    slime,
    rat_king,
    sad_ghost,
    goo,
};

pub const Enemy = struct {
    x: i8 = 0,
    y: i8 = 0,
    hp: u8 = 0,
    max_hp: u8 = 0,
    kind: EnemyKind = .none,
    flags: u8 = 0,

    pub fn getState(self: Enemy) u8 {
        return self.flags & 0x07;
    }

    pub fn setState(self: *Enemy, st: u8) void {
        self.flags = (self.flags & 0xF8) | (st & 0x07);
    }

    pub fn getTimer(self: Enemy) u8 {
        return (self.flags >> 3) & 0x0F;
    }

    pub fn setTimer(self: *Enemy, t: u8) void {
        self.flags = (self.flags & 0x87) | ((t & 0x0F) << 3);
    }

    pub fn isFrozen(self: Enemy) bool {
        return (self.flags & 0x80) != 0;
    }

    pub fn setFrozen(self: *Enemy, frz: bool) void {
        if (frz) self.flags |= 0x80 else self.flags &= 0x7F;
    }
};

pub const BossTelegraph = struct {
    active: u8 = 0, // 0=нет, 1=рамка 3x3 (1-й ход), 2=рамка 5x5 (2-й ход), 3=взрыв 5x5
    cx: i8 = 0,
    cy: i8 = 0,
};

pub const EnemyPool = struct {
    list: [MAX_ENEMIES]Enemy = @splat(.{}),
    telegraph: BossTelegraph = .{},

    pub fn clear(self: *EnemyPool) void {
        for (&self.list) |*e| e.* = .{};
        self.telegraph = .{};
    }

    pub fn spriteOf(kind: EnemyKind) gfx.Sprite {
        return switch (kind) {
            .rat => .rat,
            .gnoll => .gnoll,
            .crab => .crab,
            .fly => .fly,
            .slime => .slime,
            .rat_king => .rat_king,
            .sad_ghost => .sad_ghost,
            .goo => .boss_goo,
            .none => .empty,
        };
    }

    pub fn enemyAt(self: *const EnemyPool, wx: i16, wy: i16) ?usize {
        for (self.list, 0..) |e, i| {
            if (e.hp > 0 and e.kind != .none and @as(i16, e.x) == wx and @as(i16, e.y) == wy) return i;
        }
        return null;
    }

    pub fn isOccupied(self: *const EnemyPool, wx: i16, wy: i16) bool {
        return self.enemyAt(wx, wy) != null;
    }

    pub fn nextRng(rng: *u16) u16 {
        rng.* = (rng.* >> 1) | ((((rng.* >> 0) ^ (rng.* >> 2) ^ (rng.* >> 3) ^ (rng.* >> 5)) & 1) << 15);
        return rng.*;
    }

    pub fn spawnFloor(self: *EnemyPool, fl: u8, seed: u16, state: *const gen.FloorState, rng: *u16, ghost_done: bool) void {
        self.clear();

        if (fl == 5) {
            self.list[0] = .{ .x = 15, .y = 7, .hp = 34, .max_hp = 34, .kind = .goo, .flags = (5 << 3) };
            self.list[1] = .{ .x = 4, .y = 11, .hp = 12, .max_hp = 12, .kind = .rat_king, .flags = 0 };
            return;
        }

        var spawned: usize = 0;

        if (fl == 2 and !ghost_done) {
            const r1 = gen.getRoom(2, seed, 1);
            self.list[0] = .{
                .x = r1.x0,
                .y = r1.y0,
                .hp = 99,
                .max_hp = 99,
                .kind = .sad_ghost,
                .flags = 0,
            };
            spawned = 1;
        }

        const st = gen.startXY(fl, seed);
        var tries: u8 = 0;
        while (spawned < 4 and tries < 40) : (tries += 1) {
            const r = nextRng(rng);
            const ex: i16 = 2 + @as(i16, @intCast(r & 15)) + @as(i16, @intCast((r >> 4) & 3));
            const ey: i16 = 2 + @as(i16, @intCast((r >> 8) & 15));
            if (ex >= gen.MAP_W - 1 or ey >= gen.MAP_H - 1) continue;
            if (@abs(ex - st.x) <= 4 and @abs(ey - st.y) <= 4) continue;
            if (self.isOccupied(ex, ey)) continue;

            const sp = gen.tileAt(fl, ex, ey, seed, state);
            if (!gen.isWalkable(sp) or sp == .door_closed) continue;

            const kind: EnemyKind = switch (fl) {
                1 => if ((r & 3) == 0) .fly else .rat,
                2 => switch (r & 3) {
                    0 => .rat,
                    1, 2 => .gnoll,
                    else => .fly,
                },
                3 => switch (r & 3) {
                    0 => .gnoll,
                    1 => .crab,
                    2 => .fly,
                    else => .slime,
                },
                else => switch (r & 3) {
                    0 => .crab,
                    1 => .gnoll,
                    else => .slime,
                },
            };

            const base_hp: u8 = switch (kind) {
                .rat => 6 + fl,
                .gnoll => 9 + fl * 2,
                .crab => 13 + fl * 2,
                .fly => 8 + fl * 2,
                .slime => 11 + fl * 2,
                else => 6,
            };

            self.list[spawned] = .{
                .x = @intCast(ex),
                .y = @intCast(ey),
                .hp = base_hp,
                .max_hp = base_hp,
                .kind = kind,
                .flags = 0,
            };
            spawned += 1;
        }
    }

    pub fn onEnemyDamaged(self: *EnemyPool, idx: usize, fl: u8, seed: u16, state: *const gen.FloorState) void {
        if (idx >= MAX_ENEMIES) return;
        const e = &self.list[idx];
        if (e.kind == .sad_ghost) return;
        if (e.getState() == 4) e.setState(1);
        e.setFrozen(false);

        if (e.kind == .rat_king) {
            e.setState(1);
            return;
        }
        if (e.kind != .fly or e.hp <= 1) return;

        var free_slot: ?usize = null;
        for (self.list, 0..) |slot, i| {
            if (slot.hp == 0 or slot.kind == .none) {
                free_slot = i;
                break;
            }
        }
        const s_idx = free_slot orelse return;

        var dy: i16 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i16 = -1;
            while (dx <= 1) : (dx += 1) {
                if (dx == 0 and dy == 0) continue;
                const nx = @as(i16, e.x) + dx;
                const ny = @as(i16, e.y) + dy;
                if (self.isOccupied(nx, ny)) continue;
                const t = gen.tileAt(fl, nx, ny, seed, state);
                if (gen.isWalkable(t) and t != .door_closed) {
                    const half_hp = e.hp >> 1;
                    if (half_hp == 0) return;
                    e.hp -= half_hp;
                    self.list[s_idx] = .{
                        .x = @intCast(nx),
                        .y = @intCast(ny),
                        .hp = half_hp,
                        .max_hp = half_hp,
                        .kind = .fly,
                        .flags = 1,
                    };
                    return;
                }
            }
        }
    }

    pub const TickOutcome = struct {
        dmg_taken: u8 = 0,
        apply_caustic: bool = false,
        goo_killed: bool = false,
        gold_dropped: u8 = 0,
    };

    pub fn tick(
        self: *EnemyPool,
        fl: u8,
        seed: u16,
        state: *gen.FloorState,
        px: i16,
        py: i16,
        player_invisible: bool,
        player_defending: bool,
        armor_block: u8,
        gas_x: i16,
        gas_y: i16,
        gas_active: bool,
        rng: *u16,
    ) TickOutcome {
        var out: TickOutcome = .{};

        if (self.telegraph.active == 3) self.telegraph.active = 0;

        if (fl < 5) {
            const r = nextRng(rng);
            if ((r & 15) == 0) {
                for (&self.list) |*slot| {
                    if (slot.hp == 0 or slot.kind == .none) {
                        const sx = px + (if ((r & 16) == 0) @as(i16, -9) else 9);
                        const sy = py + @as(i16, @intCast((r >> 5) & 3)) - 1;
                        if (sx > 1 and sy > 1 and sx < gen.MAP_W - 2 and sy < gen.MAP_H - 2 and !self.isOccupied(sx, sy)) {
                            const t = gen.tileAt(fl, sx, sy, seed, state);
                            if (gen.isWalkable(t) and t != .door_closed) {
                                const k: EnemyKind = switch (fl) {
                                    1 => .rat,
                                    2 => .gnoll,
                                    3 => .crab,
                                    else => .slime,
                                };
                                const mhp: u8 = switch (k) {
                                    .rat => 7,
                                    .gnoll => 13,
                                    .crab => 19,
                                    else => 14,
                                };
                                slot.* = .{
                                    .x = @intCast(sx),
                                    .y = @intCast(sy),
                                    .hp = mhp,
                                    .max_hp = mhp,
                                    .kind = k,
                                    .flags = 0,
                                };
                            }
                        }
                        break;
                    }
                }
            }
        }

        for (&self.list, 0..) |*e, idx| {
            if (e.hp == 0 or e.kind == .none or e.kind == .sad_ghost) continue;

            const ex: i16 = e.x;
            const ey: i16 = e.y;

            if (gas_active and @abs(ex - gas_x) <= 1 and @abs(ey - gas_y) <= 1) {
                if (e.hp <= 2) {
                    if (e.kind == .goo) out.goo_killed = true;
                    if (e.kind == .gnoll) out.gold_dropped +|= 15;
                    e.hp = 0;
                    e.kind = .none;
                    continue;
                } else {
                    e.hp -= 2;
                    if (e.getState() == 4) e.setState(1);
                }
            }

            if (e.isFrozen()) {
                const tm = e.getTimer();
                if (tm > 1) {
                    e.setTimer(tm - 1);
                } else {
                    e.setFrozen(false);
                    e.setTimer(0);
                }
                continue;
            }

            const dist_x = @abs(ex - px);
            const dist_y = @abs(ey - py);
            if (e.kind != .goo and (dist_x > 11 or dist_y > 8)) continue;

            var st = e.getState();

            if (st == 4) {
                const tm = e.getTimer();
                if (tm > 1) {
                    e.setTimer(tm - 1);
                    continue;
                } else {
                    e.setState(1);
                    st = 1;
                }
            }

            if (st == 0 and !player_invisible and dist_x <= 6 and dist_y <= 5) {
                if (e.kind != .rat_king) {
                    e.setState(1);
                    st = 1;
                }
            }

            if (e.kind == .rat_king) {
                if (st == 0) continue;
                const r = nextRng(rng);
                const dx: i16 = @as(i16, @intCast(r & 3)) - 1;
                const dy: i16 = @as(i16, @intCast((r >> 2) & 3)) - 1;
                const nx = ex + dx;
                const ny = ey + dy;
                if ((nx != px or ny != py) and !self.isOccupied(nx, ny)) {
                    const t = gen.tileAt(fl, nx, ny, seed, state);
                    if (gen.isWalkable(t) and t != .door_closed) {
                        e.x = @intCast(nx);
                        e.y = @intCast(ny);
                    }
                }
                continue;
            }

            if (e.kind == .goo) {
                var cd = e.getTimer();
                if (gen.tileAt(fl, ex, ey, seed, state) == .water and e.hp < e.max_hp and (cd & 1) == 0) {
                    e.hp += 1;
                }
                if (st == 2) {
                    e.setState(3);
                    self.telegraph = .{ .active = 2, .cx = e.x, .cy = e.y };
                    continue;
                }
                if (st == 3) {
                    e.setState(1);
                    e.setTimer(7);
                    self.telegraph = .{ .active = 3, .cx = e.x, .cy = e.y };
                    if (dist_x <= 2 and dist_y <= 2) {
                        const raw_dmg: u8 = 10;
                        const blocked = armor_block + (if (player_defending) @as(u8, 2) else 0);
                        out.dmg_taken +|= if (raw_dmg > blocked) raw_dmg - blocked else 2;
                        out.apply_caustic = true;
                    }
                    continue;
                }
                if (cd > 0) {
                    cd -= 1;
                    e.setTimer(cd);
                } else if (st == 1 and !player_invisible and dist_x <= 2 and dist_y <= 2) {
                    e.setState(2);
                    self.telegraph = .{ .active = 1, .cx = e.x, .cy = e.y };
                    continue;
                }
            }

            const max_steps: u8 = if (e.kind == .crab) 2 else 1;
            var step_i: u8 = 0;
            while (step_i < max_steps) : (step_i += 1) {
                const cur_ex: i16 = e.x;
                const cur_ey: i16 = e.y;

                var target_x = px;
                var target_y = py;
                var rage_target: ?usize = null;
                if (st == 5) {
                    for (self.list, 0..) |other, o_idx| {
                        if (o_idx != idx and other.hp > 0 and other.kind != .none and other.kind != .sad_ghost) {
                            target_x = other.x;
                            target_y = other.y;
                            rage_target = o_idx;
                            break;
                        }
                    }
                }

                if (st == 0 or (st != 5 and player_invisible)) break;

                const sx: i16 = if (target_x > cur_ex) 1 else if (target_x < cur_ex) -1 else 0;
                const sy: i16 = if (target_y > cur_ey) 1 else if (target_y < cur_ey) -1 else 0;
                const tx = cur_ex + sx;
                const ty = cur_ey + sy;

                if (rage_target) |r_idx| {
                    if (tx == target_x and ty == target_y) {
                        if (self.list[r_idx].hp <= 3) {
                            if (self.list[r_idx].kind == .goo) out.goo_killed = true;
                            if (self.list[r_idx].kind == .gnoll) out.gold_dropped +|= 15;
                            self.list[r_idx].hp = 0;
                            self.list[r_idx].kind = .none;
                        } else {
                            self.list[r_idx].hp -= 3;
                        }
                        continue;
                    }
                } else if (tx == px and ty == py) {
                    const base_dmg: u8 = switch (e.kind) {
                        .rat => 2,
                        .fly => 2,
                        .gnoll => 3,
                        .crab => 3,
                        .slime => 3,
                        .goo => 3,
                        else => 1,
                    };
                    const blocked = armor_block + (if (player_defending) @as(u8, 1) else 0);
                    out.dmg_taken +|= if (base_dmg > blocked) base_dmg - blocked else 0;

                    if (e.kind == .slime or e.kind == .goo) {
                        const r = nextRng(rng);
                        if ((r & 3) == 0) out.apply_caustic = true;
                    }
                    continue;
                }

                if (self.canStepTo(fl, tx, ty, px, py, seed, state)) {
                    e.x = @intCast(tx);
                    e.y = @intCast(ty);
                } else if (sx != 0 and self.canStepTo(fl, tx, cur_ey, px, py, seed, state)) {
                    e.x = @intCast(tx);
                } else if (sy != 0 and self.canStepTo(fl, cur_ex, ty, px, py, seed, state)) {
                    e.y = @intCast(ty);
                }
            }
        }

        return out;
    }

    fn canStepTo(self: *const EnemyPool, fl: u8, nx: i16, ny: i16, px: i16, py: i16, seed: u16, state: *gen.FloorState) bool {
        if (nx == px and ny == py) return false;
        if (self.isOccupied(nx, ny)) return false;
        const t = gen.tileAt(fl, nx, ny, seed, state);
        if (!gen.isWalkable(t)) return false;
        if (t == .door_closed) state.setAltered(nx, ny);
        return true;
    }
};
