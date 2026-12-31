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
    dm100,
    thief,
    guard,
    skeleton,
    tengu,
    shopkeeper,
    wandmaker,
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

pub const TenguTrap = packed struct {
    // x:5 + y:4 + turns:2 + active:1 + reserved:4 = 16 bits.
    // Map coordinates fit in these fields; four traps now take 8 bytes.
    x_bits: u5 = 0,
    y_bits: u4 = 0,
    turns: u2 = 0, // 2 = warning; 0 = armed; removed after triggering
    active: bool = false,
    reserved: u4 = 0,

    pub fn init(x_coord: i8, y_coord: i8, turns: u2) TenguTrap {
        return .{
            .x_bits = @intCast(x_coord),
            .y_bits = @intCast(y_coord),
            .turns = turns,
            .active = true,
        };
    }

    pub fn x(self: TenguTrap) i8 {
        return @intCast(self.x_bits);
    }

    pub fn y(self: TenguTrap) i8 {
        return @intCast(self.y_bits);
    }
};

comptime {
    if (@sizeOf(TenguTrap) != 2) @compileError("TenguTrap must stay packed into two bytes");
}

pub const TenguState = struct {
    phase: u8 = 0,
    action_cooldown: u8 = 0,
    trap_cooldown: u8 = 0,
    next_attack: u8 = 0, // 0 = bomb, 1 = electric pattern
    bomb_x: i8 = 0,
    bomb_y: i8 = 0,
    bomb_timer: u8 = 0,
    bomb_flash: u8 = 0,
    electric_x: i8 = 0,
    electric_y: i8 = 0,
    electric_timer: u8 = 0,
    electric_pattern: u8 = 0, // 0 = plus, 1 = diagonal cross
    poison_traps: [4]TenguTrap = @splat(.{}),
    trap_rng: u16 = 0xACE1,
};

pub const EnemyPool = struct {
    list: [MAX_ENEMIES]Enemy = @splat(.{}),
    telegraph: BossTelegraph = .{},
    tengu: TenguState = .{},

    pub fn clear(self: *EnemyPool) void {
        for (&self.list) |*e| e.* = .{};
        self.telegraph = .{};
        self.tengu = .{};
    }

    pub noinline fn spriteOf(kind: EnemyKind) gfx.Sprite {
        const value = @intFromEnum(kind);
        if (value >= 1 and value <= 8) {
            return @enumFromInt(@intFromEnum(gfx.Sprite.rat) + value - 1);
        }
        if (value >= 9 and value <= 15) {
            return @enumFromInt(@intFromEnum(gfx.Sprite.dm100) + value - 9);
        }
        return .empty;
    }

    // The same scan is used by movement, attacks, and drawing; keep one body.
    pub noinline fn enemyAt(self: *const EnemyPool, wx: i8, wy: i8) ?usize {
        for (self.list, 0..) |e, i| {
            if (e.hp > 0 and e.kind != .none and @as(i8, e.x) == wx and @as(i8, e.y) == wy) return i;
        }
        return null;
    }

    pub fn isOccupied(self: *const EnemyPool, wx: i8, wy: i8) bool {
        return self.enemyAt(wx, wy) != null;
    }

    pub fn nextRng(rng: *u16) u16 {
        rng.* = (rng.* >> 1) | ((((rng.* >> 0) ^ (rng.* >> 2) ^ (rng.* >> 3) ^ (rng.* >> 5)) & 1) << 15);
        return rng.*;
    }

    pub noinline fn spawnFloor(self: *EnemyPool, fl: u8, seed: u16, state: *const gen.FloorState, rng: *u16, ghost_done: bool, goo_defeated: bool, tengu_phase: u8) void {
        self.clear();

        if (fl == 5) {
            if (!goo_defeated) self.list[0] = .{ .x = 15, .y = 7, .hp = 100, .max_hp = 100, .kind = .goo, .flags = (5 << 3) };
            self.list[1] = .{ .x = 4, .y = 11, .hp = 12, .max_hp = 12, .kind = .rat_king, .flags = 0 };
            return;
        }

        if (fl == 10) {
            self.tengu.phase = if (tengu_phase >= 2) 2 else 1;
            self.tengu.trap_rng = seed ^ 0xA5C3;
            if (self.tengu.trap_rng == 0) self.tengu.trap_rng = 0xACE1;
            const bx: i8 = if (self.tengu.phase == 2) 18 else 8;
            const by: i8 = 7;
            const hp: u8 = if (self.tengu.phase == 2) 100 else 200;
            self.list[0] = .{ .x = bx, .y = by, .hp = hp, .max_hp = hp, .kind = .tengu, .flags = 0 };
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

        if (fl == 6) {
            const shop = gen.getRoom(fl, seed, 5);
            self.list[spawned] = .{ .x = @intCast(shop.cx()), .y = @intCast(shop.cy()), .hp = 255, .max_hp = 255, .kind = .shopkeeper, .flags = 0 };
            spawned += 1;
        } else if (fl == 7) {
            const rm = gen.getRoom(fl, seed, 2);
            self.list[spawned] = .{ .x = @intCast(rm.cx()), .y = @intCast(rm.cy()), .hp = 255, .max_hp = 255, .kind = .wandmaker, .flags = 0 };
            spawned += 1;
        }

        const st = gen.startXY(fl, seed);
        var tries: u8 = 0;
        while (spawned < 4 and tries < 56) : (tries += 1) {
            const r = nextRng(rng);
            const ex: i8 = 2 + @as(i8, @intCast(r & 15)) + @as(i8, @intCast((r >> 4) & 3));
            const ey: i8 = 2 + @as(i8, @intCast((r >> 8) & 15));
            if (ex >= gen.MAP_W - 1 or ey >= gen.MAP_H - 1) continue;
            if (fl == 6 and gen.getRoom(fl, seed, 5).contains(ex, ey)) continue;
            if (fl == 7 and gen.getRoom(fl, seed, 2).contains(ex, ey)) continue;
            if (@abs(ex - st.x) <= 4 and @abs(ey - st.y) <= 4) continue;
            if (self.isOccupied(ex, ey)) continue;

            const sp = gen.tileAt(fl, ex, ey, seed, state);
            if (!gen.isWalkable(sp) or sp == .door_closed) continue;

            const kind: EnemyKind = if (fl >= 6 and fl <= 9) switch (r & 7) {
                0, 1 => .skeleton,
                2 => .dm100,
                3 => .thief,
                4 => .guard,
                else => .fly,
            } else switch (fl) {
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
                .dm100 => 20,
                .thief => 20,
                .guard => 40,
                .skeleton => 18,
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

        var dy: i8 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i8 = -1;
            while (dx <= 1) : (dx += 1) {
                if (dx == 0 and dy == 0) continue;
                const nx = @as(i8, e.x) + dx;
                const ny = @as(i8, e.y) + dy;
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
        // Slots killed by enemy-turn effects are finalized by World after the
        // update finishes, so all kill rewards use one shared path.
        dead_mask: u8 = 0,
        pull_dx: i8 = 0,
        pull_dy: i8 = 0,
    };

    // Shared nonnegative damage calculation for every incoming hit.
    fn damageAfterBlock(raw: u8, blocked: u8) u8 {
        return if (raw > blocked) raw - blocked else 0;
    }

    // Returns true when the stored timer has expired. Frozen and sleeping
    // enemies share the decrement, but clear different flags on expiry.
    noinline fn tickEnemyTimer(e: *Enemy, wake_sleeping: bool) bool {
        const timer = e.getTimer();
        if (timer > 1) {
            e.setTimer(timer - 1);
            return false;
        }
        if (wake_sleeping) {
            e.setState(1);
        } else {
            e.setFrozen(false);
            e.setTimer(0);
        }
        return true;
    }

    // Shared one-cell direction calculation for pursuit, retreat, and pulls.
    noinline fn stepDelta(target: i8, origin: i8) i8 {
        return if (target > origin) 1 else if (target < origin) -1 else 0;
    }

    // Keep the large enemy update in one shared code body instead of folding
    // it into the already large player-turn routine.
    pub noinline fn tick(
        self: *EnemyPool,
        fl: u8,
        seed: u16,
        state: *gen.FloorState,
        px: i8,
        py: i8,
        player_invisible: bool,
        player_defending: bool,
        armor_block: u8,
        gas_x: i8,
        gas_y: i8,
        gas_active: bool,
        rng: *u16,
    ) TickOutcome {
        var out: TickOutcome = .{};
        // Ordinary attacks add one block while the heavy attacks add two.
        const block_one = armor_block + (if (player_defending) @as(u8, 1) else 0);
        const block_two = armor_block + (if (player_defending) @as(u8, 2) else 0);

        if (self.telegraph.active == 3) self.telegraph.active = 0;

        if (fl < 5) {
            const r = nextRng(rng);
            if ((r & 15) == 0) {
                for (&self.list) |*slot| {
                    if (slot.hp == 0 or slot.kind == .none) {
                        const sx = px + (if ((r & 16) == 0) @as(i8, -9) else 9);
                        const sy = py + @as(i8, @intCast((r >> 5) & 3)) - 1;
                        if (sx > 1 and sy > 1 and sx < gen.MAP_W - 2 and sy < gen.MAP_H - 2 and !self.isOccupied(sx, sy)) {
                            const t = gen.tileAt(fl, sx, sy, seed, state);
                            if (gen.isWalkable(t) and t != .door_closed) {
                                const spawn: struct { kind: EnemyKind, hp: u8 } = switch (fl) {
                                    1 => .{ .kind = EnemyKind.rat, .hp = 7 },
                                    2 => .{ .kind = EnemyKind.gnoll, .hp = 13 },
                                    3 => .{ .kind = EnemyKind.crab, .hp = 19 },
                                    else => .{ .kind = EnemyKind.slime, .hp = 14 },
                                };
                                slot.* = .{
                                    .x = @intCast(sx),
                                    .y = @intCast(sy),
                                    .hp = spawn.hp,
                                    .max_hp = spawn.hp,
                                    .kind = spawn.kind,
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
            if (e.kind == .shopkeeper or e.kind == .wandmaker) continue;

            const ex: i8 = e.x;
            const ey: i8 = e.y;

            if (e.kind != .tengu and gas_active and @abs(ex - gas_x) <= 1 and @abs(ey - gas_y) <= 1) {
                if (e.hp <= 2) {
                    e.hp = 0;
                    out.dead_mask |= @as(u8, 1) << @intCast(idx);
                    continue;
                } else {
                    e.hp -= 2;
                    if (e.getState() == 4) e.setState(1);
                }
            }

            if (e.isFrozen()) {
                _ = tickEnemyTimer(e, false);
                continue;
            }

            const dist_x = @abs(ex - px);
            const dist_y = @abs(ey - py);
            if (e.kind == .tengu) {
                self.tickTengu(e, fl, seed, state, px, py, player_invisible, block_one, block_two, rng, &out);
                continue;
            }
            if (e.kind != .goo and (dist_x > 11 or dist_y > 8)) continue;

            var st = e.getState();
            if (st == 4) {
                if (!tickEnemyTimer(e, true)) {
                    continue;
                }
                st = 1;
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
                const dx: i8 = @as(i8, @intCast(r & 3)) - 1;
                const dy: i8 = @as(i8, @intCast((r >> 2) & 3)) - 1;
                const nx = ex + dx;
                const ny = ey + dy;
                if (self.canStepTo(fl, nx, ny, px, py, seed, state, false)) {
                    e.x = @intCast(nx);
                    e.y = @intCast(ny);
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
                        out.dmg_taken +|= @max(@as(u8, 2), damageAfterBlock(10, block_two));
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

            if (st == 0 or player_invisible) continue;

            if (e.kind == .dm100 and dist_x <= 7 and dist_y <= 5) {
                if (dist_x <= 1 and dist_y <= 1) {
                    out.dmg_taken +|= damageAfterBlock(2, block_one);
                } else {
                    const r = nextRng(rng);
                    if ((r & 1) == 0) {
                        out.dmg_taken +|= damageAfterBlock(5, block_one);
                    }
                }
                continue;
            }

            if (e.kind == .guard and dist_x <= 4 and dist_y <= 4 and (dist_x > 1 or dist_y > 1)) {
                const sx = stepDelta(ex, px);
                const sy = stepDelta(ey, py);
                out.pull_dx = @intCast(sx);
                out.pull_dy = @intCast(sy);
                out.dmg_taken +|= damageAfterBlock(2, block_one);
                continue;
            }

            const max_steps: u8 = if (e.kind == .crab) 2 else 1;
            var step_i: u8 = 0;
            while (step_i < max_steps) : (step_i += 1) {
                const cur_ex: i8 = e.x;
                const cur_ey: i8 = e.y;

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

                const sx = stepDelta(target_x, cur_ex);
                const sy = stepDelta(target_y, cur_ey);
                const tx = cur_ex + sx;
                const ty = cur_ey + sy;

                if (rage_target) |r_idx| {
                    if (tx == target_x and ty == target_y) {
                        if (self.list[r_idx].hp <= 3) {
                            self.list[r_idx].hp = 0;
                            out.dead_mask |= @as(u8, 1) << @intCast(r_idx);
                        } else {
                            self.list[r_idx].hp -= 3;
                        }
                        continue;
                    }
                } else if (tx == px and ty == py) {
                    // The preceding branches leave only ordinary melee foes
                    // here. Their damage falls into two compact groups.
                    const strong_hit = e.kind == .gnoll or e.kind == .crab or e.kind == .slime or e.kind == .goo or e.kind == .skeleton;
                    const base_dmg: u8 = if (strong_hit) 3 else 2;
                    out.dmg_taken +|= damageAfterBlock(base_dmg, block_one);

                    if (e.kind == .slime or e.kind == .goo) {
                        const r = nextRng(rng);
                        if ((r & 3) == 0) out.apply_caustic = true;
                    }
                    if (e.kind == .thief) {
                        const flee_x = cur_ex + stepDelta(cur_ex, px);
                        const flee_y = cur_ey + stepDelta(cur_ey, py);
                        if (self.canStepTo(fl, flee_x, flee_y, px, py, seed, state, true)) {
                            e.x = @intCast(flee_x);
                            e.y = @intCast(flee_y);
                        }
                    }
                    continue;
                }

                if (self.canStepTo(fl, tx, ty, px, py, seed, state, true)) {
                    e.x = @intCast(tx);
                    e.y = @intCast(ty);
                } else if (sx != 0 and self.canStepTo(fl, tx, cur_ey, px, py, seed, state, true)) {
                    e.x = @intCast(tx);
                } else if (sy != 0 and self.canStepTo(fl, cur_ex, ty, px, py, seed, state, true)) {
                    e.y = @intCast(ty);
                }
            }
        }

        return out;
    }

    noinline fn tickTengu(
        self: *EnemyPool,
        e: *Enemy,
        fl: u8,
        seed: u16,
        state: *gen.FloorState,
        px: i8,
        py: i8,
        player_invisible: bool,
        block_one: u8,
        block_two: u8,
        rng: *u16,
        out: *TickOutcome,
    ) void {
        if (self.tengu.bomb_flash > 0) self.tengu.bomb_flash -= 1;
        if (self.tengu.phase == 0) self.tengu.phase = 1;
        if (self.tengu.phase == 1) {
            for (&self.tengu.poison_traps) |*trap| {
                if (!trap.active) continue;
                if (trap.turns > 0) trap.turns -= 1;
                if (trap.turns == 0 and @as(i8, trap.x()) == px and @as(i8, trap.y()) == py) {
                    out.apply_caustic = true;
                    trap.active = false;
                }
            }

            if (self.tengu.trap_cooldown > 0) {
                self.tengu.trap_cooldown -= 1;
            } else if (!player_invisible) {
                // Keep the shared RNG stream stable for other Tengu actions,
                // while deriving trap directions from the floor seed and trap-attempt sequence.
                _ = nextRng(rng);
                const trap_roll = nextRng(&self.tengu.trap_rng);
                const tx = px + (switch (trap_roll & 3) {
                    0 => @as(i8, 1),
                    1 => -1,
                    else => 0,
                });
                const ty = py + (switch (trap_roll & 3) {
                    2 => @as(i8, 1),
                    3 => -1,
                    else => 0,
                });
                if (self.canStepTo(fl, tx, ty, px, py, seed, state, false)) {
                    for (&self.tengu.poison_traps) |*trap| {
                        if (!trap.active) {
                            trap.* = TenguTrap.init(@intCast(tx), @intCast(ty), 2);
                            self.tengu.trap_cooldown = 6;
                            break;
                        }
                    }
                }
            }

            const dist_x = @abs(@as(i8, e.x) - px);
            const dist_y = @abs(@as(i8, e.y) - py);
            if (player_invisible) return;

            if ((nextRng(rng) & 7) == 0) {
                var tries: u8 = 0;
                while (tries < 8) : (tries += 1) {
                    const r = nextRng(rng);
                    const tx: i8 = 2 + @as(i8, @intCast(r & 7));
                    const ty: i8 = 4 + @as(i8, @intCast((r >> 4) & 6));
                    if ((tx != px or ty != py) and !self.isOccupied(tx, ty) and gen.isWalkable(gen.tileAt(fl, tx, ty, seed, state))) {
                        e.x = @intCast(tx);
                        e.y = @intCast(ty);
                        return;
                    }
                }
            }

            if (self.tengu.action_cooldown > 0) {
                self.tengu.action_cooldown -= 1;
                return;
            }
            if (dist_x <= 1 and dist_y <= 1) {
                out.dmg_taken +|= damageAfterBlock(2, block_one);
                self.tengu.action_cooldown = 1;
            } else if (dist_x <= 7 and dist_y <= 5) {
                out.dmg_taken +|= damageAfterBlock(4, block_one);
                self.tengu.action_cooldown = 2;
            } else {
                const cur_x: i8 = e.x;
                const cur_y: i8 = e.y;
                const sx = stepDelta(px, cur_x);
                const sy = stepDelta(py, cur_y);
                if (self.canStepTo(fl, cur_x + sx, cur_y + sy, px, py, seed, state, true)) {
                    e.x = @intCast(cur_x + sx);
                    e.y = @intCast(cur_y + sy);
                }
            }
            return;
        }

        const bomb_pending = self.tengu.bomb_timer > 0;
        if (bomb_pending or self.tengu.electric_timer > 0) {
            const timer = if (bomb_pending) &self.tengu.bomb_timer else &self.tengu.electric_timer;
            timer.* -= 1;
            if (timer.* == 0) {
                if (bomb_pending) {
                    if (@abs(px - @as(i8, self.tengu.bomb_x)) <= 2 and @abs(py - @as(i8, self.tengu.bomb_y)) <= 2) {
                        out.dmg_taken +|= damageAfterBlock(8, block_two);
                    }
                    self.tengu.bomb_flash = 1;
                } else {
                    if (electricHits(px, py, self.tengu.electric_x, self.tengu.electric_y, self.tengu.electric_pattern)) {
                        out.dmg_taken +|= damageAfterBlock(6, block_two);
                    }
                    self.tengu.electric_pattern ^= 1;
                }
                self.tengu.action_cooldown = 2;
            }
            return;
        }

        if (self.tengu.action_cooldown > 0) {
            self.tengu.action_cooldown -= 1;
            return;
        }
        if (self.tengu.next_attack == 0) {
            self.tengu.bomb_x = @intCast(px);
            self.tengu.bomb_y = @intCast(py);
            self.tengu.bomb_timer = 4;
            self.tengu.next_attack = 1;
        } else {
            self.tengu.electric_x = @intCast(px);
            self.tengu.electric_y = @intCast(py);
            self.tengu.electric_timer = 2;
            self.tengu.next_attack = 0;
        }
    }

    pub fn electricHits(px: i8, py: i8, cx8: i8, cy8: i8, pattern: u8) bool {
        const dx = px - @as(i8, cx8);
        const dy = py - @as(i8, cy8);
        if (@abs(dx) > 3 or @abs(dy) > 3) return false;
        if ((pattern & 1) == 0) return dx == 0 or dy == 0;
        return dx == dy or dx == -dy;
    }

    noinline fn canStepTo(self: *const EnemyPool, fl: u8, nx: i8, ny: i8, px: i8, py: i8, seed: u16, state: *gen.FloorState, open_door: bool) bool {
        if (nx == px and ny == py) return false;
        if (self.isOccupied(nx, ny)) return false;
        const t = gen.tileAt(fl, nx, ny, seed, state);
        if (!gen.isWalkable(t)) return false;
        if (t == .door_closed) {
            if (!open_door) return false;
            state.setAltered(nx, ny);
        }
        return true;
    }
};
