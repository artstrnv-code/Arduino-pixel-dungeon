// src/world.zig — Игровая логика PD: 4 класса, возврат по этажам, золото, Quickslots 1/2, поиск, котёл, квест Призрака

const gfx = @import("graphics.zig");
const gen = @import("gen.zig");
const mob = @import("enemies.zig");

pub const HeroClass = enum(u8) {
    warrior = 0,
    mage = 1,
    rogue = 2,
    huntress = 3,
};

pub const ItemSlot = struct {
    kind: gen.ItemKind = .none,
    count: u8 = 0,
    upgrade: u8 = 0,
};

pub const INV_SIZE: usize = 6;

pub const World = struct {
    seed: u16 = 0x1337,
    rng: u16 = 0xACE1,
    hero: HeroClass = .warrior,

    floor: u8 = 1,
    visited_floors: u8 = 0,
    px: i16 = 3,
    py: i16 = 3,

    hp: u8 = 20,
    max_hp: u8 = 20,
    lvl: u8 = 1,
    xp: u8 = 0,
    gold: u16 = 0,
    hunger: u8 = 120,
    caustic: u8 = 0,
    invis_turns: u8 = 0,
    pure_turns: u8 = 0,
    sun_regen: u8 = 0,
    seal_shield: u8 = 0,
    cloak_charges: u8 = 0,
    defending: bool = false,

    rot_a: u8 = 1,
    rot_b: u8 = 0,
    id_potions: u8 = 0,
    id_scrolls: u8 = 0,

    gas_x: i8 = 0,
    gas_y: i8 = 0,
    gas_turns: u8 = 0,

    plant_x: i8 = 0,
    plant_y: i8 = 0,
    plant_kind: gen.ItemKind = .none,

    ghost_done: bool = false,
    ghost_dialog: bool = false,

    // Два настраиваемых быстрых слота HUD (индекс в bag 0..5 или 255 = экипированное оружие/посох/лук)
    quick1: u8 = 2,
    quick2: u8 = 1,

    weapon: ItemSlot = .{ .kind = .sword, .count = 1, .upgrade = 0 },
    armor: ItemSlot = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 },
    ring: ItemSlot = .{},
    has_seal: bool = false,
    bag: [INV_SIZE]ItemSlot = @splat(.{}),

    auto_walking: bool = false,
    goal_x: i16 = 3,
    goal_y: i16 = 3,

    aiming: bool = false,
    aim_slot: usize = 0,
    aim_x: i16 = 0,
    aim_y: i16 = 0,
    blast_timer: u8 = 0,

    game_over: bool = false,
    victory: bool = false,
    turn: u16 = 0,

    floor_state: gen.FloorState = .{},
    enemies: mob.EnemyPool = .{},

    pub fn initRun(self: *World, hero: HeroClass, seed: u16) void {
        self.seed = seed;
        self.rng = seed ^ 0xACE1;
        self.hero = hero;

        self.visited_floors = 0;
        self.lvl = 1;
        self.xp = 0;
        self.gold = 0;
        self.ring = .{};
        self.hunger = 120;
        self.caustic = 0;
        self.invis_turns = 0;
        self.pure_turns = 0;
        self.sun_regen = 0;
        self.seal_shield = 0;
        self.cloak_charges = 0;
        self.defending = false;
        self.gas_turns = 0;
        self.plant_kind = .none;
        self.ghost_done = false;
        self.ghost_dialog = false;
        self.auto_walking = false;
        self.aiming = false;
        self.blast_timer = 0;
        self.game_over = false;
        self.victory = false;
        self.turn = 0;

        self.rot_a = if ((seed & 1) == 0) 1 else 5;
        self.rot_b = @intCast(((seed >> 1) & 7) % 6);
        self.id_potions = 0;
        self.id_scrolls = 0;

        for (&self.bag) |*slot| slot.* = .{};
        self.bag[0] = .{ .kind = .ration, .count = 1 };
        self.quick2 = 1;
        switch (hero) {
            .warrior => {
                self.max_hp = 22;
                self.hp = 22;
                self.has_seal = true;
                self.seal_shield = 3;
                self.weapon = .{ .kind = .sword, .count = 1, .upgrade = 0 };
                self.armor = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 };
                self.bag[2] = .{ .kind = .stone, .count = 3 };
                self.quick1 = 2;
                self.markPotionId(.pot_heal);
            },
            .mage => {
                self.max_hp = 18;
                self.hp = 18;
                self.has_seal = false;
                self.weapon = .{ .kind = .wand_missile, .count = 4, .upgrade = 0 };
                self.armor = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 };
                self.bag[2] = .{ .kind = .wand_regrowth, .count = 3 };
                self.quick1 = 255;
                self.markScrollId(.scr_ident);
            },
            .rogue => {
                self.max_hp = 20;
                self.hp = 20;
                self.has_seal = false;
                self.cloak_charges = 4;
                self.weapon = .{ .kind = .dagger, .count = 1, .upgrade = 0 };
                self.armor = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 };
                self.bag[2] = .{ .kind = .cloak, .count = 4 };
                self.quick1 = 2;
                self.markPotionId(.pot_invis);
            },
            .huntress => {
                self.max_hp = 20;
                self.hp = 20;
                self.has_seal = false;
                self.weapon = .{ .kind = .bow, .count = 1, .upgrade = 0 };
                self.armor = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 };
                self.bag[2] = .{ .kind = .wand_regrowth, .count = 2 };
                self.quick1 = 255;
                self.markPotionId(.pot_flame);
            },
        }

        self.enterFloor(1, false);
    }

    pub fn enterFloor(self: *World, fl: u8, from_below: bool) void {
        const fl_bit: u8 = @as(u8, 1) << @intCast(fl & 7);
        const already_visited = (self.visited_floors & fl_bit) != 0;
        self.visited_floors |= fl_bit;

        self.floor = fl;
        self.auto_walking = false;
        self.aiming = false;
        self.gas_turns = 0;
        self.plant_kind = .none;
        self.floor_state.reset();

        if (already_visited) {
            var wy: i16 = 1;
            while (wy < gen.MAP_H - 1) : (wy += 1) {
                var wx: i16 = 1;
                while (wx < gen.MAP_W - 1) : (wx += 1) {
                    const raw = gen.rawTile(fl, wx, wy, self.seed);
                    switch (raw) {
                        .chest, .ration, .meat_raw, .dew, .dew_vial, .ring, .key, .potion, .scroll, .gold, .door_locked, .secret_door => {
                            self.floor_state.setAltered(wx, wy);
                        },
                        .rose => {
                            if (self.ghost_done or self.hasRose()) {
                                self.floor_state.setAltered(wx, wy);
                            }
                        },
                        else => {},
                    }
                }
            }
        }

        if (from_below) {
            const st = gen.stairsDownXY(fl, self.seed);
            self.px = st.x;
            self.py = st.y;
        } else {
            const st = gen.startXY(fl, self.seed);
            self.px = st.x;
            self.py = st.y;
        }

        self.enemies.spawnFloor(fl, self.seed, &self.floor_state, &self.rng, self.ghost_done);
    }

    pub fn setQuickSlot(self: *World, which: u8, bag_idx: usize) void {
        if (bag_idx >= INV_SIZE) return;
        if (which == 1) self.quick1 = @intCast(bag_idx) else self.quick2 = @intCast(bag_idx);
    }

    pub fn quickSlotInfo(self: *const World, which: u8) ItemSlot {
        const idx = if (which == 1) self.quick1 else self.quick2;
        if (idx == 255) return self.weapon;
        if (idx < INV_SIZE) return self.bag[idx];
        return .{};
    }

    pub fn triggerQuickSlot(self: *World, which: u8) void {
        const idx = if (which == 1) self.quick1 else self.quick2;
        if (idx == 255) {
            if (self.weapon.kind == .bow or (self.weapon.kind == .wand_missile and self.weapon.count > 0)) {
                self.aiming = true;
                self.aim_slot = 255;
                self.aim_x = self.px;
                self.aim_y = self.py;
                self.auto_walking = false;
            }
            return;
        }
        if (idx < INV_SIZE and self.bag[idx].kind != .none) {
            self.useBagItem(idx, 0);
        }
    }

    fn potionIndex(k: gen.ItemKind) u8 {
        return @intFromEnum(k) - @intFromEnum(gen.ItemKind.pot_heal);
    }

    fn scrollIndex(k: gen.ItemKind) u8 {
        return @intFromEnum(k) - @intFromEnum(gen.ItemKind.scr_upgrade);
    }

    pub fn markPotionId(self: *World, k: gen.ItemKind) void {
        if (!gen.isPotion(k)) return;
        self.id_potions |= (@as(u8, 1) << @intCast(potionIndex(k)));
    }

    pub fn markScrollId(self: *World, k: gen.ItemKind) void {
        if (!gen.isScroll(k)) return;
        self.id_scrolls |= (@as(u8, 1) << @intCast(scrollIndex(k)));
    }

    pub fn itemSprite(kind: gen.ItemKind) gfx.Sprite {
        if (gen.isPotion(kind)) return .potion;
        if (gen.isScroll(kind)) return .scroll;
        if (gen.isSeed(kind)) return .seed;
        return switch (kind) {
            .ration => .ration,
            .meat_raw => .meat_raw,
            .meat_cooked => .meat_cooked,
            .meat_stewed => .meat_stewed,
            .wand_missile => .wand_missile,
            .wand_regrowth => .wand_regrowth,
            .dew_vial => .dew_vial,
            .ring_agility, .ring_accuracy, .ring_protection, .ring_elements, .ring_wealth => .ring,
            .sword => .sword,
            .spear => .spear,
            .dagger => .dagger,
            .bow => .bow,
            .cloak => .cloak,
            .armor_cloth => .armor_cloth,
            .armor_leather => .armor_leather,
            .stone => .stone,
            .seal => .seal,
            .key => .key,
            .rose => .rose,
            else => .empty,
        };
    }

    pub fn itemNameId(self: *const World, kind: gen.ItemKind) gfx.TextId {
        if (gen.isPotion(kind)) {
            const idx = potionIndex(kind);
            if ((self.id_potions & (@as(u8, 1) << @intCast(idx))) != 0) {
                return @enumFromInt(@intFromEnum(gfx.TextId.pot_heal) + idx);
            }
            const visual: u8 = (idx * self.rot_a + self.rot_b) % 6;
            return @enumFromInt(@intFromEnum(gfx.TextId.pot_red) + visual);
        }
        if (gen.isScroll(kind)) {
            const idx = scrollIndex(kind);
            if ((self.id_scrolls & (@as(u8, 1) << @intCast(idx))) != 0) {
                return @enumFromInt(@intFromEnum(gfx.TextId.scr_upgrade) + idx);
            }
            const visual: u8 = (idx * self.rot_a + self.rot_b) % 6;
            return @enumFromInt(@intFromEnum(gfx.TextId.scr_kaunan) + visual);
        }
        return switch (kind) {
            .ration => .it_ration,
            .meat_raw => .it_meat_raw,
            .meat_cooked => .it_meat_cook,
            .meat_stewed => .it_meat_stew,
            .wand_missile => .it_wnd_msl,
            .wand_regrowth => .it_wnd_grs,
            .dew_vial => .it_dew_vial,
            .ring_agility => .it_ring_agility,
            .ring_accuracy => .it_ring_accuracy,
            .ring_protection => .it_ring_protection,
            .ring_elements => .it_ring_elements,
            .ring_wealth => .it_ring_wealth,
            .sword => .it_sword,
            .spear => .it_spear,
            .dagger => .it_dagger,
            .bow => .it_bow,
            .cloak => .it_cloak,
            .armor_cloth => .it_arm_cloth,
            .armor_leather => .it_arm_leath,
            .stone => .it_stone,
            .seal => .it_seal,
            .key => .it_key,
            .rose => .it_rose,
            .seed_fire => .it_seed_fire,
            .seed_sun => .it_seed_sun,
            .seed_ice => .it_seed_ice,
            .seed_sorrow => .it_seed_sor,
            else => .it_empty,
        };
    }

    pub fn addItem(self: *World, kind: gen.ItemKind, qty: u8) bool {
        if (!self.addItemRaw(kind, qty)) return false;
        // Wealth can add a copy of ordinary loot; rings and the unique vial
        // are never duplicated by this bonus.
        if (kind == .dew_vial or gen.isRing(kind)) return true;

        const bonus_pct = self.wealthBonusPercent();
        if (bonus_pct > 0 and mob.EnemyPool.nextRng(&self.rng) % 100 < bonus_pct) {
            _ = self.addItemRaw(kind, 1);
        }
        return true;
    }

    fn addItemRaw(self: *World, kind: gen.ItemKind, qty: u8) bool {
        if (kind == .none) return false;
        if (kind == .ration or kind == .meat_raw or kind == .meat_cooked or kind == .meat_stewed or kind == .stone or kind == .key or gen.isPotion(kind) or gen.isScroll(kind) or gen.isSeed(kind)) {
            for (&self.bag) |*slot| {
                if (slot.kind == kind) {
                    slot.count +|= qty;
                    return true;
                }
            }
        }
        for (&self.bag) |*slot| {
            if (slot.kind == .none) {
                slot.* = .{ .kind = kind, .count = qty, .upgrade = 0 };
                return true;
            }
        }
        return false;
    }

    fn wealthBonusPercent(self: *const World) u8 {
        if (self.ring.kind != .ring_wealth) return 0;
        const pct: u16 = 15 + @as(u16, self.ring.upgrade) * 15;
        return @intCast(@min(100, pct));
    }

    fn scaleGold(self: *const World, amount: u16) u16 {
        const pct = self.wealthBonusPercent();
        return @intCast(@min(65535, (@as(u32, amount) * (100 + pct) + 50) / 100));
    }

    pub fn consumeSlot(self: *World, idx: usize) void {
        if (idx >= INV_SIZE) return;
        if (self.bag[idx].count > 1) {
            self.bag[idx].count -= 1;
        } else {
            self.bag[idx] = .{};
        }
    }

    pub fn hasRose(self: *const World) bool {
        for (self.bag) |s| if (s.kind == .rose and s.count > 0) return true;
        return false;
    }

    pub fn claimGhostReward(self: *World, choice: u8) void {
        self.ghost_dialog = false;
        if (!self.hasRose() or self.ghost_done) return;
        for (&self.bag, 0..) |s, i| {
            if (s.kind == .rose) {
                self.consumeSlot(i);
                break;
            }
        }
        self.ghost_done = true;
        if (choice == 0) {
            if (self.weapon.kind != .bow) self.weapon.upgrade +|= 1 else self.lvl += 1;
        } else {
            self.armor.upgrade +|= 1;
        }
        for (&self.enemies.list) |*e| {
            if (e.kind == .sad_ghost) {
                e.hp = 0;
                e.kind = .none;
            }
        }
        self.endPlayerTurn();
    }

    pub fn searchAround(self: *World) void {
        const rad: i16 = if (self.hero == .rogue) 2 else 1;
        var dy: i16 = -rad;
        while (dy <= rad) : (dy += 1) {
            var dx: i16 = -rad;
            while (dx <= rad) : (dx += 1) {
                const wx = self.px + dx;
                const wy = self.py + dy;
                const raw = gen.rawTile(self.floor, wx, wy, self.seed);
                if (raw == .secret_door or raw == .trap_fire or raw == .trap_poison) {
                    self.floor_state.setRevealed(wx, wy);
                }
            }
        }
        self.endPlayerTurn();
    }

    pub fn armorBlock(self: *const World) u8 {
        const base: u8 = switch (self.armor.kind) {
            .armor_leather => 2 + self.armor.upgrade,
            .armor_cloth => 1 + self.armor.upgrade,
            else => 0,
        };
        return base + (if (self.has_seal) @as(u8, 1) else 0);
    }

    pub fn weaponDamage(self: *const World, surprise: bool) u8 {
        var dmg: u8 = switch (self.weapon.kind) {
            .spear => 6 + self.weapon.upgrade * 2,
            .sword => 5 + self.weapon.upgrade * 2,
            .dagger => 4 + self.weapon.upgrade * 2,
            .wand_missile => 4 + self.weapon.upgrade,
            else => 3,
        };
        dmg += (self.lvl -| 1);
        if (surprise) {
            dmg += if (self.weapon.kind == .dagger) @as(u8, 6) else 3;
        }
        return dmg;
    }

    pub fn weaponReach(self: *const World) i16 {
        return if (self.weapon.kind == .spear) 2 else 1;
    }

    pub fn isHeroHidden(self: *const World) bool {
        if (self.invis_turns > 0) return true;
        return gen.tileAt(self.floor, self.px, self.py, self.seed, &self.floor_state) == .grass_high;
    }

    pub fn activateCloak(self: *World) bool {
        if (self.hero != .rogue or self.cloak_charges == 0) return false;
        self.cloak_charges -= 1;
        self.invis_turns = 5;
        for (&self.bag) |*s| if (s.kind == .cloak) {
            s.count = self.cloak_charges;
        };
        self.endPlayerTurn();
        return true;
    }

    pub fn startAutoWalk(self: *World, wx: i16, wy: i16) void {
        if (wx == self.px and wy == self.py) {
            self.auto_walking = false;
            _ = self.stepTurn(0, 0, true);
            return;
        }
        self.goal_x = @max(1, @min(gen.MAP_W - 2, wx));
        self.goal_y = @max(1, @min(gen.MAP_H - 2, wy));
        self.auto_walking = true;
    }

    pub fn stepAutoWalk(self: *World) bool {
        if (!self.auto_walking or self.game_over or self.victory) return false;
        if (self.px == self.goal_x and self.py == self.goal_y) {
            self.auto_walking = false;
            return false;
        }
        for (self.enemies.list) |e| {
            if (e.hp > 0 and e.kind != .none and e.kind != .rat_king and e.kind != .sad_ghost and e.getState() != 4) {
                if (@abs(@as(i16, e.x) - self.px) <= 3 and @abs(@as(i16, e.y) - self.py) <= 3) {
                    self.auto_walking = false;
                    return false;
                }
            }
        }
        const dx: i16 = if (self.goal_x > self.px) 1 else if (self.goal_x < self.px) -1 else 0;
        const dy: i16 = if (self.goal_y > self.py) 1 else if (self.goal_y < self.py) -1 else 0;
        const moved = self.stepTurn(dx, dy, false);
        if (!moved or (self.px == self.goal_x and self.py == self.goal_y)) {
            self.auto_walking = false;
            return false;
        }
        return true;
    }

    pub fn useBagItem(self: *World, idx: usize, action: u8) void {
        if (idx >= INV_SIZE) return;
        const item = self.bag[idx];
        if (item.kind == .none) return;

        if (action == 2) {
            if (item.kind == .cloak or item.kind == .rose) return;
            self.bag[idx] = .{};
            return;
        }

        if (action == 1) {
            if (item.kind == .cloak or item.kind == .rose) return;
            self.aiming = true;
            self.aim_slot = idx;
            self.aim_x = self.px;
            self.aim_y = self.py;
            self.auto_walking = false;
            return;
        }

        if (gen.isPotion(item.kind)) {
            self.markPotionId(item.kind);
            self.consumeSlot(idx);
            self.applyPotionEffect(item.kind, self.px, self.py);
            self.endPlayerTurn();
            return;
        }

        if (gen.isScroll(item.kind)) {
            self.markScrollId(item.kind);
            self.consumeSlot(idx);
            self.applyScrollEffect(item.kind);
            self.endPlayerTurn();
            return;
        }

        switch (item.kind) {
            .ration => {
                self.hunger = @min(150, self.hunger + 90);
                self.hp = @min(self.max_hp, self.hp + 2);
                self.consumeSlot(idx);
                self.endPlayerTurn();
            },
            .meat_cooked => {
                self.hunger = @min(150, self.hunger + 65);
                self.hp = @min(self.max_hp, self.hp + 3);
                self.consumeSlot(idx);
                self.endPlayerTurn();
            },
            .meat_stewed => {
                self.hunger = @min(150, self.hunger + 85);
                self.hp = @min(self.max_hp, self.hp + 5);
                self.consumeSlot(idx);
                self.endPlayerTurn();
            },
            .meat_raw => {
                self.hunger = @min(150, self.hunger + 40);
                if ((mob.EnemyPool.nextRng(&self.rng) & 3) == 0) self.caustic +|= 2;
                self.consumeSlot(idx);
                self.endPlayerTurn();
            },
            .dew_vial => {
                if (item.count > 0) {
                    const heal: u8 = item.count * 2;
                    self.hp = @min(self.max_hp, self.hp + heal);
                    self.bag[idx].count = 0;
                    self.endPlayerTurn();
                }
            },
            .ring_agility, .ring_accuracy, .ring_protection, .ring_elements, .ring_wealth => {
                const old = self.ring;
                self.ring = item;
                self.bag[idx] = old;
                self.endPlayerTurn();
            },
            .cloak => {
                _ = self.activateCloak();
            },
            .sword, .spear, .dagger => {
                const old = self.weapon;
                self.weapon = item;
                self.bag[idx] = old;
                self.endPlayerTurn();
            },
            .armor_cloth, .armor_leather => {
                const old = self.armor;
                self.armor = item;
                self.bag[idx] = old;
                self.endPlayerTurn();
            },
            .wand_missile, .wand_regrowth, .stone, .seed_fire, .seed_sun, .seed_ice, .seed_sorrow => {
                self.aiming = true;
                self.aim_slot = idx;
                self.aim_x = self.px;
                self.aim_y = self.py;
                self.auto_walking = false;
            },
            else => {},
        }
    }

    fn applyPotionEffect(self: *World, kind: gen.ItemKind, tx: i16, ty: i16) void {
        switch (kind) {
            .pot_heal => {
                self.hp = self.max_hp;
                self.caustic = 0;
            },
            .pot_flame => {
                self.blast_timer = 2;
                self.aim_x = tx;
                self.aim_y = ty;
                for (&self.bag) |*s| if (s.kind == .meat_raw) {
                    s.kind = .meat_cooked;
                };
                for (&self.enemies.list, 0..) |*e, i| {
                    if (e.hp > 0 and e.kind != .none and e.kind != .sad_ghost and @abs(@as(i16, e.x) - tx) <= 1 and @abs(@as(i16, e.y) - ty) <= 1) {
                        self.damageEnemy(i, 9, false);
                    }
                }
            },
            .pot_gas => {
                self.gas_x = @intCast(tx);
                self.gas_y = @intCast(ty);
                self.gas_turns = 5;
            },
            .pot_invis => {
                self.invis_turns = 6;
            },
            .pot_frost => {
                for (&self.enemies.list) |*e| {
                    if (e.hp > 0 and e.kind != .none and e.kind != .sad_ghost and @abs(@as(i16, e.x) - tx) <= 1 and @abs(@as(i16, e.y) - ty) <= 1) {
                        e.setFrozen(true);
                        e.setTimer(4);
                    }
                }
            },
            .pot_pure => {
                self.pure_turns = 8;
                self.caustic = 0;
            },
            else => {},
        }
    }

    fn applyScrollEffect(self: *World, kind: gen.ItemKind) void {
        switch (kind) {
            .scr_upgrade => {
                if (gen.isRing(self.ring.kind)) {
                    self.ring.upgrade +|= 1;
                } else if (self.weapon.kind != .bow) {
                    self.weapon.upgrade +|= 1;
                } else {
                    self.armor.upgrade +|= 1;
                }
                self.hp = @min(self.max_hp, self.hp + 4);
            },
            .scr_ident => {
                for (self.bag) |s| {
                    self.markPotionId(s.kind);
                    self.markScrollId(s.kind);
                }
            },
            .scr_lullaby => {
                for (&self.enemies.list) |*e| {
                    if (e.hp > 0 and e.kind != .none and e.kind != .sad_ghost and @abs(@as(i16, e.x) - self.px) <= 8 and @abs(@as(i16, e.y) - self.py) <= 5) {
                        e.setState(4);
                        e.setTimer(6);
                    }
                }
            },
            .scr_tele => {
                const r_idx: usize = @intCast(mob.EnemyPool.nextRng(&self.rng) & 3);
                const rm = gen.getRoom(self.floor, self.seed, r_idx);
                self.px = rm.cx();
                self.py = rm.cy();
            },
            .scr_rage => {
                for (&self.enemies.list) |*e| {
                    if (e.hp > 0 and e.kind != .none and e.kind != .sad_ghost and @abs(@as(i16, e.x) - self.px) <= 8 and @abs(@as(i16, e.y) - self.py) <= 5) {
                        e.setState(5);
                    }
                }
            },
            .scr_rechg => {
                if (self.hero == .mage and self.weapon.kind == .wand_missile) self.weapon.count = 4;
                if (self.hero == .rogue) {
                    self.cloak_charges = 4;
                    for (&self.bag) |*s| if (s.kind == .cloak) {
                        s.count = 4;
                    };
                }
                for (&self.bag) |*s| if (s.kind == .wand_regrowth or s.kind == .wand_missile) {
                    s.count = 4;
                };
            },
            else => {},
        }
    }

    fn triggerPlantAt(self: *World, tx: i16, ty: i16, on_hero: bool) void {
        if (self.plant_kind == .none or @as(i16, self.plant_x) != tx or @as(i16, self.plant_y) != ty) return;
        const pk = self.plant_kind;
        self.plant_kind = .none;

        switch (pk) {
            .seed_fire => self.applyPotionEffect(.pot_flame, tx, ty),
            .seed_ice => self.applyPotionEffect(.pot_frost, tx, ty),
            .seed_sorrow => self.applyPotionEffect(.pot_gas, tx, ty),
            .seed_sun => {
                if (on_hero) {
                    self.sun_regen = 5;
                } else {
                    self.hp = @min(self.max_hp, self.hp + 4);
                }
            },
            else => {},
        }
    }

    pub fn fireAtTarget(self: *World, tx: i16, ty: i16) void {
        self.aiming = false;
        self.aim_x = tx;
        self.aim_y = ty;
        self.blast_timer = 2;

        const kind: gen.ItemKind = if (self.aim_slot == 255)
            self.weapon.kind
        else if (self.aim_slot < INV_SIZE)
            self.bag[self.aim_slot].kind
        else
            .none;

        if (kind == .bow) {
            if (self.enemies.enemyAt(tx, ty)) |e_idx| {
                const surprise = self.isHeroHidden();
                const dmg: u8 = 4 + self.lvl + (if (surprise) @as(u8, 3) else 0);
                self.damageEnemy(e_idx, dmg, false);
            }
            self.endPlayerTurn();
            return;
        }

        if (kind == .wand_missile) {
            if (self.aim_slot == 255 and self.weapon.count > 0) self.weapon.count -= 1;
            if (self.aim_slot < INV_SIZE and self.bag[self.aim_slot].count > 0) self.bag[self.aim_slot].count -= 1;

            if (self.enemies.enemyAt(tx, ty)) |e_idx| {
                const dmg: u8 = 7 + self.lvl + self.weapon.upgrade * 2;
                self.damageEnemy(e_idx, dmg, false);
            }
            self.endPlayerTurn();
            return;
        }

        if (kind == .wand_regrowth) {
            if (self.aim_slot < INV_SIZE and self.bag[self.aim_slot].count > 0) self.bag[self.aim_slot].count -= 1;
            const dx: i16 = if (tx > self.px) 1 else if (tx < self.px) -1 else 0;
            const dy: i16 = if (ty > self.py) 1 else if (ty < self.py) -1 else 0;
            var step: i16 = 1;
            while (step <= 3) : (step += 1) {
                const cx = self.px + dx * step;
                const cy = self.py + dy * step;
                var oy: i16 = -1;
                while (oy <= 1) : (oy += 1) {
                    var ox: i16 = -1;
                    while (ox <= 1) : (ox += 1) {
                        if (@abs(ox) + @abs(oy) <= step - 1) {
                            const gx = cx + ox;
                            const gy = cy + oy;
                            if (gen.tileAt(self.floor, gx, gy, self.seed, &self.floor_state) == .floor) {
                                self.floor_state.addGrownGrass(gx, gy);
                            }
                        }
                    }
                }
            }
            self.endPlayerTurn();
            return;
        }

        if (self.aim_slot < INV_SIZE) {
            const target_tile = gen.tileAt(self.floor, tx, ty, self.seed, &self.floor_state);

            if (target_tile == .alchemy_pot) {
                if (kind == .meat_raw) {
                    self.consumeSlot(self.aim_slot);
                    _ = self.addItem(.meat_stewed, 1);
                    self.endPlayerTurn();
                    return;
                }
                if (gen.isSeed(kind)) {
                    const cnt = self.bag[self.aim_slot].count;
                    if (cnt >= 2) {
                        self.consumeSlot(self.aim_slot);
                        self.consumeSlot(self.aim_slot);
                        const pot: gen.ItemKind = switch (kind) {
                            .seed_fire => .pot_flame,
                            .seed_sun => .pot_heal,
                            .seed_ice => .pot_frost,
                            .seed_sorrow => .pot_gas,
                            else => .pot_heal,
                        };
                        self.markPotionId(pot);
                        _ = self.addItem(pot, 1);
                        self.endPlayerTurn();
                        return;
                    }
                }
            }

            if (gen.isSeed(kind)) {
                self.consumeSlot(self.aim_slot);
                self.plant_x = @intCast(tx);
                self.plant_y = @intCast(ty);
                self.plant_kind = kind;
                if (self.enemies.enemyAt(tx, ty) != null) self.triggerPlantAt(tx, ty, false);
                self.endPlayerTurn();
                return;
            }

            if (gen.isPotion(kind)) {
                self.markPotionId(kind);
                self.consumeSlot(self.aim_slot);
                self.applyPotionEffect(kind, tx, ty);
                self.endPlayerTurn();
                return;
            }

            if (self.enemies.enemyAt(tx, ty)) |e_idx| {
                const dmg: u8 = if (kind == .stone) 5 else 2;
                self.damageEnemy(e_idx, dmg, false);
            }
            self.consumeSlot(self.aim_slot);
            self.endPlayerTurn();
        }
    }

    fn damageEnemy(self: *World, idx: usize, dmg: u8, physical: bool) void {
        const e = &self.enemies.list[idx];
        if (e.kind == .sad_ghost) {
            self.ghost_dialog = true;
            return;
        }
        if (physical) self.invis_turns = 0;
        var dealt = dmg;
        if (self.ring.kind == .ring_accuracy) {
            dealt +|= 1;
            dealt +|= self.ring.upgrade;
        }

        if (e.hp <= dealt) {
            const was_goo = (e.kind == .goo);
            const drop_gold: u16 = switch (e.kind) {
                .gnoll => 10 + (mob.EnemyPool.nextRng(&self.rng) & 15),
                .crab => 4 + (mob.EnemyPool.nextRng(&self.rng) & 7),
                .goo => 100,
                else => if ((mob.EnemyPool.nextRng(&self.rng) & 1) == 0) 3 else 0,
            };
            self.gold +|= self.scaleGold(drop_gold);
            e.hp = 0;
            e.kind = .none;
            self.gainXp(if (was_goo) 20 else 4);
            if (was_goo) self.victory = true;
        } else {
            e.hp -= dealt;
            if (physical) {
                self.enemies.onEnemyDamaged(idx, self.floor, self.seed, &self.floor_state);
            }
        }
    }

    fn gainXp(self: *World, amount: u8) void {
        self.xp +|= amount;
        const need: u8 = 10 + self.lvl * 4;
        if (self.xp >= need) {
            self.xp -= need;
            self.lvl += 1;
            self.max_hp += 5;
            self.hp = self.max_hp;
        }
    }

    pub fn stepTurn(self: *World, dx: i16, dy: i16, wait_turn: bool) bool {
        if (self.game_over or self.victory) return false;
        self.defending = false;

        if (wait_turn or (dx == 0 and dy == 0)) {
            self.defending = true;
            if (gen.tileAt(self.floor, self.px, self.py, self.seed, &self.floor_state) == .water) {
                self.caustic = 0;
            }
            self.endPlayerTurn();
            return true;
        }

        const nx = self.px + dx;
        const ny = self.py + dy;

        const surprise = self.isHeroHidden() or
            (gen.tileAt(self.floor, self.px, self.py, self.seed, &self.floor_state) == .door_open);

        if (self.enemies.enemyAt(nx, ny)) |e_idx| {
            if (self.enemies.list[e_idx].kind == .sad_ghost) {
                self.ghost_dialog = true;
                return true;
            }
            self.damageEnemy(e_idx, self.weaponDamage(surprise), true);
            self.endPlayerTurn();
            return true;
        }

        if (self.weaponReach() == 2) {
            const nx2 = self.px + dx * 2;
            const ny2 = self.py + dy * 2;
            const mid = gen.tileAt(self.floor, nx, ny, self.seed, &self.floor_state);
            if (gen.isWalkable(mid) and mid != .door_closed) {
                if (self.enemies.enemyAt(nx2, ny2)) |e_idx2| {
                    if (self.enemies.list[e_idx2].kind != .sad_ghost) {
                        self.damageEnemy(e_idx2, self.weaponDamage(surprise), true);
                        self.endPlayerTurn();
                        return true;
                    }
                }
            }
        }

        const tile = gen.tileAt(self.floor, nx, ny, self.seed, &self.floor_state);

        if (tile == .door_closed) {
            self.floor_state.setAltered(nx, ny);
            self.endPlayerTurn();
            return true;
        }

        if (tile == .door_locked) {
            for (&self.bag, 0..) |*slot, i| {
                if (slot.kind == .key and slot.count > 0) {
                    self.consumeSlot(i);
                    self.floor_state.setAltered(nx, ny);
                    self.endPlayerTurn();
                    return true;
                }
            }
            return false;
        }

        if (!gen.isWalkable(tile)) return false;

        self.px = nx;
        self.py = ny;

        const raw = gen.rawTile(self.floor, nx, ny, self.seed);
        if ((raw == .trap_fire or raw == .trap_poison) and !self.floor_state.isAltered(nx, ny)) {
            self.floor_state.setAltered(nx, ny);
            self.floor_state.setRevealed(nx, ny);
            if (raw == .trap_fire) {
                self.applyPotionEffect(.pot_flame, nx, ny);
            } else {
                self.caustic = 3;
            }
        }

        self.triggerPlantAt(nx, ny, true);

        if (tile == .stairs_down and self.floor < 5) {
            self.enterFloor(self.floor + 1, false);
            return true;
        }

        if (tile == .stairs_up and self.floor > 1) {
            self.enterFloor(self.floor - 1, true);
            return true;
        }

        if (tile == .water) {
            self.caustic = 0;
        } else if (tile == .grass_high) {
            self.floor_state.setAltered(nx, ny);
            const r = mob.EnemyPool.nextRng(&self.rng);
            if ((r & 1) == 0) self.collectDew();
            if ((r & 3) == 1) _ = self.addItem(gen.rollSeed(self.floor, nx, ny, self.seed), 1);
        } else if (tile == .dew) {
            self.floor_state.setAltered(nx, ny);
            self.collectDew();
        } else if (tile == .gold) {
            self.floor_state.setAltered(nx, ny);
            const amt: u16 = 12 + (gen.hash2d(nx, ny, self.seed) & 15);
            self.gold +|= self.scaleGold(amt);
        } else if (tile == .dew_vial) {
            if (self.addItem(.dew_vial, 0)) self.floor_state.setAltered(nx, ny);
        } else if (tile == .ring) {
            const ring = gen.rollRing(self.floor, nx, ny, self.seed);
            if (self.addItem(ring, 1)) self.floor_state.setAltered(nx, ny);
        } else if (tile == .ration or tile == .meat_raw or tile == .key or tile == .rose or tile == .potion or tile == .scroll) {
            const k: gen.ItemKind = switch (tile) {
                .ration => .ration,
                .meat_raw => .meat_raw,
                .key => .key,
                .rose => .rose,
                .potion => gen.rollGroundItem(self.floor, nx, ny, self.seed, true),
                .scroll => gen.rollGroundItem(self.floor, nx, ny, self.seed, false),
                else => .none,
            };
            if (self.addItem(k, 1)) {
                self.floor_state.setAltered(nx, ny);
            }
        } else if (tile == .chest) {
            const is_vault = self.floor < 5 and gen.getRoom(self.floor, self.seed, 5).contains(nx, ny);
            const loot = gen.rollChestLoot(self.floor, nx, ny, self.seed, is_vault);
            if (self.addItem(loot, 1)) {
                self.floor_state.setAltered(nx, ny);
            }
        }

        self.endPlayerTurn();
        return true;
    }

    fn collectDew(self: *World) void {
        for (&self.bag) |*slot| {
            if (slot.kind == .dew_vial and slot.count < 10) {
                slot.count += 1;
                return;
            }
        }
    }

    fn endPlayerTurn(self: *World) void {
        self.turn +%= 1;

        if (self.invis_turns > 0) self.invis_turns -= 1;
        if (self.pure_turns > 0) self.pure_turns -= 1;
        if (self.sun_regen > 0) {
            self.sun_regen -= 1;
            self.hp = @min(self.max_hp, self.hp + 2);
        }

        if (self.hunger > 0) {
            self.hunger -= 1;
            if ((self.turn & 7) == 0 and self.hp < self.max_hp) {
                self.hp += 1;
            }
        } else if ((self.turn & 3) == 0) {
            self.applyDamage(1, false);
        }

        if (self.caustic > 0) {
            self.caustic -= 1;
            if (self.pure_turns == 0) self.applyDamage(1, false);
        }

        if (self.gas_turns > 0) {
            if (self.pure_turns == 0 and @abs(self.px - self.gas_x) <= 1 and @abs(self.py - self.gas_y) <= 1) {
                self.applyDamage(2, false);
            }
            self.gas_turns -= 1;
        }

        if (self.hero == .mage and self.weapon.kind == .wand_missile and self.weapon.count < 4 and (self.turn & 7) == 0) {
            self.weapon.count += 1;
        }
        if (self.hero == .rogue and self.cloak_charges < 4 and (self.turn & 7) == 0) {
            self.cloak_charges += 1;
            for (&self.bag) |*s| if (s.kind == .cloak) {
                s.count = self.cloak_charges;
            };
        }
        if (self.has_seal and self.seal_shield < 3 and (self.turn & 7) == 0) {
            self.seal_shield += 1;
        }

        const outcome = self.enemies.tick(
            self.floor,
            self.seed,
            &self.floor_state,
            self.px,
            self.py,
            self.isHeroHidden(),
            self.defending,
            self.armorBlock(),
            self.gas_x,
            self.gas_y,
            self.gas_turns > 0,
            &self.rng,
        );

        self.gold +|= self.scaleGold(outcome.gold_dropped);

        if (self.plant_kind != .none and self.enemies.enemyAt(self.plant_x, self.plant_y) != null) {
            self.triggerPlantAt(self.plant_x, self.plant_y, false);
        }

        if (outcome.goo_killed) {
            self.gainXp(20);
            self.victory = true;
        }
        if (outcome.apply_caustic and self.pure_turns == 0) {
            self.caustic = 3;
        }
        if (outcome.dmg_taken > 0) {
            if (self.enemies.telegraph.active == 3) {
                for (&self.bag) |*slot| {
                    if (slot.kind == .meat_raw) slot.kind = .meat_cooked;
                }
            }
            self.applyDamage(outcome.dmg_taken, true);
        }
    }

    fn applyDamage(self: *World, raw_dmg: u8, avoidable: bool) void {
        var dmg = raw_dmg;
        if (avoidable and self.ring.kind == .ring_agility) {
            const chance: u16 = @min(60, 10 + @as(u16, self.ring.upgrade) * 5);
            if (mob.EnemyPool.nextRng(&self.rng) % 100 < chance) return;
        }
        if (self.seal_shield > 0) {
            const absorbed = @min(self.seal_shield, dmg);
            self.seal_shield -= absorbed;
            dmg -= absorbed;
        }
        if (self.ring.kind == .ring_elements) {
            const resist: u16 = @min(60, 10 + @as(u16, self.ring.upgrade) * 5);
            dmg = @intCast((@as(u16, dmg) * (100 - resist)) / 100);
        }
        if (self.ring.kind == .ring_protection) {
            const block: u16 = 1 + @as(u16, self.ring.upgrade);
            dmg = if (dmg > block) @intCast(dmg - block) else 0;
        }
        if (dmg == 0) return;

        if (self.hp <= dmg) {
            for (&self.bag) |*slot| {
                if (slot.kind == .dew_vial and slot.count >= 10) {
                    self.hp = self.max_hp;
                    slot.count = 0;
                    return;
                }
            }
            self.hp = 0;
            self.game_over = true;
            self.auto_walking = false;
        } else {
            self.hp -= dmg;
        }
    }
};
