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

// Store the price class in the upper two bits and ItemKind in the lower six.
// The five sale states live in one mask on World instead of one bool per slot.
const ShopPriceClass = enum(u2) {
    ration = 0, // 5 * floor
    scroll = 1, // 15 * floor
    potion = 2, // 20 * floor
    bag = 3, // 30 * floor
};

comptime {
    if (@intFromEnum(gen.ItemKind.tengu_mask) > 0x3F) {
        @compileError("Shop item kind no longer fits in the lower six ID bits");
    }
}

pub const INV_SIZE: usize = 6;
pub const SHOP_SIZE: usize = 5;

pub const World = struct {
    seed: u16 = 0x1337,
    rng: u16 = 0xACE1,
    hero: HeroClass = .warrior,

    floor: u8 = 1,
    visited_floors: u16 = 0,
    px: i8 = 3,
    py: i8 = 3,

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
    shop_dialog: bool = false,
    wand_dialog: bool = false,
    wand_quest_accepted: bool = false,
    wand_reward_claimed: bool = false,
    corpse_dust_owed: bool = false,
    corpse_dust_pending: bool = false,
    goo_defeated: bool = false,
    tengu_phase: u8 = 1,
    tengu_defeated: bool = false,
    has_tengu_mask: bool = false,
    shop_notice: u8 = 0,
    wand_notice: u8 = 0,

    // Два настраиваемых быстрых слота HUD (индекс в bag 0..5 или 255 = экипированное оружие/посох/лук)
    quick1: u8 = 2,
    quick2: u8 = 1,

    weapon: ItemSlot = .{ .kind = .sword, .count = 1, .upgrade = 0 },
    armor: ItemSlot = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 },
    ring: ItemSlot = .{},
    has_seal: bool = false,
    bag: [INV_SIZE]ItemSlot = @splat(.{}),
    container_kind: gen.ItemKind = .none,
    container_items: [INV_SIZE]ItemSlot = @splat(.{}),
    shop_stock: [SHOP_SIZE]u8 = @splat(0),
    shop_for_sale: u8 = 0,

    auto_walking: bool = false,
    goal_x: i8 = 3,
    goal_y: i8 = 3,

    aiming: bool = false,
    aim_slot: usize = 0,
    aim_x: i8 = 0,
    aim_y: i8 = 0,
    blast_timer: u8 = 0,
    skeleton_blast_timer: u8 = 0,
    skeleton_blast_x: i8 = 0,
    skeleton_blast_y: i8 = 0,

    game_over: bool = false,
    victory: bool = false,
    turn: u16 = 0,

    floor_state: gen.FloorState = .{},
    enemies: mob.EnemyPool = .{},

    // Prepare run state only. The caller enters the first floor after this
    // frame returns, keeping floor generation off the initialization stack.
    pub noinline fn initRunState(self: *World, hero: HeroClass, seed: u16) void {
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
        self.gas_x = 0;
        self.gas_y = 0;
        self.gas_turns = 0;
        self.plant_x = 0;
        self.plant_y = 0;
        self.plant_kind = .none;
        self.ghost_done = false;
        self.ghost_dialog = false;
        self.shop_dialog = false;
        self.wand_dialog = false;
        self.wand_quest_accepted = false;
        self.wand_reward_claimed = false;
        self.corpse_dust_owed = false;
        self.corpse_dust_pending = false;
        self.goo_defeated = false;
        self.tengu_phase = 1;
        self.tengu_defeated = false;
        self.has_tengu_mask = false;
        self.shop_notice = 0;
        self.wand_notice = 0;
        self.auto_walking = false;
        self.goal_x = 0;
        self.goal_y = 0;
        self.aiming = false;
        self.aim_slot = 0;
        self.aim_x = 0;
        self.aim_y = 0;
        self.blast_timer = 0;
        self.skeleton_blast_timer = 0;
        self.skeleton_blast_x = 0;
        self.skeleton_blast_y = 0;
        self.game_over = false;
        self.victory = false;
        self.turn = 0;

        self.rot_a = if ((seed & 1) == 0) 1 else 5;
        const rot_roll: u8 = @intCast((seed >> 1) & 7);
        self.rot_b = if (rot_roll >= 6) rot_roll - 6 else rot_roll;
        self.id_potions = 0;
        self.id_scrolls = 0;

        for (&self.bag) |*slot| slot.* = .{};
        for (&self.container_items) |*slot| slot.* = .{};
        self.container_kind = .none;
        self.initShopStock();
        self.bag[0] = .{ .kind = .ration, .count = 1 };
        self.quick2 = 1;
        // All heroes start with the same basic armor and default seal state.
        self.max_hp = 20;
        self.hp = 20;
        self.has_seal = false;
        self.armor = .{ .kind = .armor_cloth, .count = 1, .upgrade = 0 };

        // Share the repeated slot setup across heroes; keep only class-specific
        // values in compact switches and one small follow-up effect branch.
        const starting_hp: u8 = if (hero == .warrior) 22 else if (hero == .mage) 18 else 20;
        const weapon_kind: gen.ItemKind = switch (hero) {
            .warrior => .sword,
            .mage => .wand_missile,
            .rogue => .dagger,
            .huntress => .bow,
        };
        const bag_kind: gen.ItemKind = switch (hero) {
            .warrior => .stone,
            .mage, .huntress => .wand_regrowth,
            .rogue => .cloak,
        };
        const bag_count: u8 = if (hero == .warrior or hero == .mage) 3 else if (hero == .rogue) 4 else 2;
        self.max_hp = starting_hp;
        self.hp = starting_hp;
        self.has_seal = hero == .warrior;
        self.seal_shield = if (hero == .warrior) 3 else 0;
        self.cloak_charges = if (hero == .rogue) 4 else 0;
        self.weapon = .{
            .kind = weapon_kind,
            .count = if (hero == .mage) 4 else 1,
            .upgrade = 0,
        };
        self.bag[2] = .{
            .kind = bag_kind,
            .count = bag_count,
            .upgrade = 0,
        };
        self.quick1 = if (hero == .mage or hero == .huntress) 255 else 2;

        switch (hero) {
            .warrior => {
                self.markPotionId(.pot_heal);
            },
            .mage => {
                self.markScrollId(.scr_ident);
            },
            .rogue => {
                self.markPotionId(.pot_invis);
            },
            .huntress => {
                self.markPotionId(.pot_flame);
            },
        }
    }

    // Reset and place the hero without spawning enemies. Startup calls this
    // separately so enemy placement does not share the initialization frame.
    pub noinline fn prepareFloor(self: *World, fl: u8, from_below: bool) void {
        const fl_bit: u16 = @as(u16, 1) << @intCast(fl & 15);
        const already_visited = (self.visited_floors & fl_bit) != 0;
        self.visited_floors |= fl_bit;

        self.floor = fl;
        self.auto_walking = false;
        self.aiming = false;
        self.gas_turns = 0;
        self.plant_kind = .none;
        self.floor_state.reset();
        self.floor_state.tengu_arena_expanded = fl == 10 and self.tengu_phase >= 2;

        if (already_visited) {
            var wy: i8 = 1;
            while (wy < gen.MAP_H - 1) : (wy += 1) {
                var wx: i8 = 1;
                while (wx < gen.MAP_W - 1) : (wx += 1) {
                    const raw = gen.rawTile(fl, wx, wy, self.seed);
                    const restore_item = if (raw == .rose)
                        self.ghost_done or self.hasRose()
                    else
                        gen.isFloorPickup(raw) or raw == .door_locked or raw == .secret_door;
                    if (restore_item) {
                        self.floor_state.setAltered(wx, wy);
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

    }

    pub noinline fn spawnCurrentFloor(self: *World) void {
        self.enemies.spawnFloor(self.floor, self.seed, &self.floor_state, &self.rng, self.ghost_done, self.goo_defeated, self.tengu_phase);
    }

    // Keep floor transitions behind one call while allowing startup to split
    // the two stack-heavy phases into separate calls.
    pub noinline fn enterFloor(self: *World, fl: u8, from_below: bool) void {
        self.prepareFloor(fl, from_below);
        self.spawnCurrentFloor();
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
                self.beginAiming(255);
            }
            return;
        }
        if (idx < INV_SIZE and self.bag[idx].kind != .none) {
            self.useBagItem(idx, 0);
        }
    }

    // Every ranged item starts from the hero's current tile and stops auto-walk.
    fn beginAiming(self: *World, slot: usize) void {
        self.aiming = true;
        self.aim_slot = slot;
        self.aim_x = self.px;
        self.aim_y = self.py;
        self.auto_walking = false;
    }

    fn potionIndex(k: gen.ItemKind) u8 {
        return @intFromEnum(k) - @intFromEnum(gen.ItemKind.pot_heal);
    }

    fn scrollIndex(k: gen.ItemKind) u8 {
        return @intFromEnum(k) - @intFromEnum(gen.ItemKind.scr_upgrade);
    }

    fn rotatedVisual(self: *const World, idx: u8) u8 {
        // rot_a is seeded as either +1 or -1 modulo six; keep the result in
        // range with one comparison instead of general modulo arithmetic.
        if (self.rot_a == 1) {
            const sum = idx + self.rot_b;
            return if (sum >= 6) sum - 6 else sum;
        }
        return if (self.rot_b >= idx)
            self.rot_b - idx
        else
            self.rot_b + 6 - idx;
    }

    pub fn markPotionId(self: *World, k: gen.ItemKind) void {
        if (!gen.isPotion(k)) return;
        self.id_potions |= (@as(u8, 1) << @intCast(potionIndex(k)));
    }

    pub fn markScrollId(self: *World, k: gen.ItemKind) void {
        if (!gen.isScroll(k)) return;
        self.id_scrolls |= (@as(u8, 1) << @intCast(scrollIndex(k)));
    }

    pub noinline fn itemSprite(kind: gen.ItemKind) gfx.Sprite {
        const value = @intFromEnum(kind);
        if (value >= 23 and value <= 28) return .potion;
        if (value >= 29 and value <= 34) return .scroll;
        if (value >= 19 and value <= 22) return .seed;
        if (value >= 1 and value <= 6) {
            return @enumFromInt(@intFromEnum(gfx.Sprite.ration) + value - 1);
        }
        if (value == 7) return .dew_vial;
        if (value >= 8 and value <= 18) {
            return @enumFromInt(@intFromEnum(gfx.Sprite.sword) + value - 8);
        }
        if (value >= 35 and value <= 39) return .ring;
        if (value >= 40 and value <= 45) {
            return @enumFromInt(@intFromEnum(gfx.Sprite.bag_seeds) + value - 40);
        }
        return .empty;
    }

    pub noinline fn itemNameId(self: *const World, kind: gen.ItemKind) gfx.TextId {
        if (gen.isPotion(kind)) {
            const idx = potionIndex(kind);
            if ((self.id_potions & (@as(u8, 1) << @intCast(idx))) != 0) {
                return @enumFromInt(@intFromEnum(gfx.TextId.pot_heal) + idx);
            }
            const visual = self.rotatedVisual(idx);
            return @enumFromInt(@intFromEnum(gfx.TextId.pot_red) + visual);
        }
        if (gen.isScroll(kind)) {
            const idx = scrollIndex(kind);
            if ((self.id_scrolls & (@as(u8, 1) << @intCast(idx))) != 0) {
                return @enumFromInt(@intFromEnum(gfx.TextId.scr_upgrade) + idx);
            }
            const visual = self.rotatedVisual(idx);
            return @enumFromInt(@intFromEnum(gfx.TextId.scr_kaunan) + visual);
        }
        const value = @intFromEnum(kind);
        if (value >= 1 and value <= 22) {
            return @enumFromInt(@intFromEnum(gfx.TextId.it_ration) + value - 1);
        }
        if (value >= 35 and value <= 45) {
            return @enumFromInt(@intFromEnum(gfx.TextId.it_ring_agility) + value - 35);
        }
        return .it_empty;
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
        if (self.containerAccepts(kind) and self.storeInContainer(.{ .kind = kind, .count = qty })) {
            return true;
        }
        return self.addToBackpack(.{ .kind = kind, .count = qty });
    }

    fn addToBackpack(self: *World, incoming: ItemSlot) bool {
        return insertSlot(&self.bag, incoming, false);
    }

    fn isStackable(kind: gen.ItemKind) bool {
        return kind == .ration or kind == .meat_raw or kind == .meat_cooked or kind == .meat_stewed or
            kind == .stone or kind == .key or gen.isPotion(kind) or gen.isScroll(kind) or gen.isSeed(kind) or
            kind == .corpse_dust;
    }

    pub fn isBagItem(kind: gen.ItemKind) bool {
        return kind == .seed_pouch or kind == .missile_quiver or kind == .wand_holster or kind == .scroll_holder;
    }

    fn containerAccepts(self: *const World, kind: gen.ItemKind) bool {
        return switch (self.container_kind) {
            .seed_pouch => gen.isSeed(kind),
            .missile_quiver => kind == .stone,
            .wand_holster => kind == .wand_missile or kind == .wand_regrowth,
            .scroll_holder => gen.isScroll(kind),
            else => false,
        };
    }

    fn storeInContainer(self: *World, incoming: ItemSlot) bool {
        return insertSlot(&self.container_items, incoming, true);
    }

    // Both inventories merge matching stackable items before using an empty
    // slot. Wands are mergeable only inside a wand holster.
    fn insertSlot(slots: []ItemSlot, incoming: ItemSlot, allow_wands: bool) bool {
        if (incoming.kind == .none) return false;
        const mergeable = isStackable(incoming.kind) or
            (allow_wands and (incoming.kind == .wand_missile or incoming.kind == .wand_regrowth));
        if (mergeable) {
            for (slots) |*slot| {
                if (slot.kind == incoming.kind and slot.upgrade == incoming.upgrade) {
                    slot.count +|= incoming.count;
                    return true;
                }
            }
        }
        for (slots) |*slot| {
            if (slot.kind == .none) {
                slot.* = incoming;
                return true;
            }
        }
        return false;
    }

    fn initShopStock(self: *World) void {
        const bag_roll: u8 = @intCast(mob.EnemyPool.nextRng(&self.rng) & 3);
        const potion_roll: u8 = @intCast(mob.EnemyPool.nextRng(&self.rng) % 6);
        const scroll_roll: u8 = @intCast(mob.EnemyPool.nextRng(&self.rng) % 6);
        self.shop_stock = .{
            shopCode(.ration, .ration),
            shopCode(.ration, .ration),
            shopCode(@enumFromInt(@intFromEnum(gen.ItemKind.seed_pouch) + bag_roll), .bag),
            shopCode(@enumFromInt(@intFromEnum(gen.ItemKind.pot_heal) + potion_roll), .potion),
            shopCode(@enumFromInt(@intFromEnum(gen.ItemKind.scr_upgrade) + scroll_roll), .scroll),
        };
        self.shop_for_sale = (1 << SHOP_SIZE) - 1;
    }

    fn shopCode(kind: gen.ItemKind, price_class: ShopPriceClass) u8 {
        return (@as(u8, @intFromEnum(price_class)) << 6) | (@intFromEnum(kind) & 0x3F);
    }

    pub fn shopItemKind(code: u8) gen.ItemKind {
        return @enumFromInt(code & 0x3F);
    }

    pub fn shopPrice(code: u8, floor: u8) u16 {
        const price_class: ShopPriceClass = @enumFromInt(code >> 6);
        const coefficient: u16 = switch (price_class) {
            .ration => 5,
            .scroll => 15,
            .potion => 20,
            .bag => 30,
        };
        return coefficient * @as(u16, floor);
    }

    pub fn shopIsForSale(self: *const World, idx: usize) bool {
        if (idx >= SHOP_SIZE) return false;
        return (self.shop_for_sale & (@as(u8, 1) << @intCast(idx))) != 0;
    }

    pub fn buyShopItem(self: *World, idx: usize) bool {
        self.shop_notice = 0;
        if (idx >= SHOP_SIZE or !self.shopIsForSale(idx)) return false;
        const stock = self.shop_stock[idx];
        const kind = shopItemKind(stock);
        const price = shopPrice(stock, self.floor);
        if (self.gold < price) {
            self.shop_notice = 1;
            return false;
        }
        if (isBagItem(kind) and self.container_kind != .none) {
            self.shop_notice = 2;
            return false;
        }
        if (!self.addItemRaw(kind, 1)) {
            self.shop_notice = 2;
            return false;
        }
        self.gold -= price;
        self.shop_for_sale &= ~(@as(u8, 1) << @intCast(idx));
        if (isBagItem(kind)) self.container_kind = kind;
        return true;
    }

    pub fn takeContainerItem(self: *World, idx: usize) bool {
        if (idx >= INV_SIZE or self.container_items[idx].kind == .none) return false;
        if (!self.addToBackpack(self.container_items[idx])) return false;
        self.container_items[idx] = .{};
        return true;
    }

    pub fn hasCorpseDust(self: *const World) bool {
        if (self.corpse_dust_pending) return true;
        for (self.bag) |slot| if (slot.kind == .corpse_dust and slot.count > 0) return true;
        return false;
    }

    fn collectPendingDust(self: *World) void {
        if (!self.corpse_dust_pending) return;
        if (self.addToBackpack(.{ .kind = .corpse_dust, .count = 1 })) self.corpse_dust_pending = false;
    }

    fn consumeCorpseDust(self: *World) void {
        if (self.corpse_dust_pending) {
            self.corpse_dust_pending = false;
            return;
        }
        for (&self.bag, 0..) |slot, i| {
            if (slot.kind == .corpse_dust) {
                self.consumeSlot(i);
                return;
            }
        }
    }

    pub fn claimWandReward(self: *World, choice: u8) bool {
        self.wand_notice = 0;
        if (self.wand_reward_claimed or !self.hasCorpseDust()) return false;
        const kind: gen.ItemKind = if (choice == 0) .wand_missile else .wand_regrowth;
        var reward_added = false;
        if (self.weapon.kind == kind) {
            self.weapon.upgrade +|= 1;
            reward_added = true;
        } else {
            for (&self.bag) |*slot| {
                if (slot.kind == kind) {
                    slot.upgrade +|= 1;
                    reward_added = true;
                    break;
                }
            }
        }
        if (!reward_added) {
            reward_added = self.addToBackpack(.{ .kind = kind, .count = 3, .upgrade = 1 });
        }
        if (!reward_added) {
            self.wand_notice = 1;
            return false;
        }
        self.consumeCorpseDust();
        self.wand_reward_claimed = true;
        self.wand_dialog = false;
        self.endPlayerTurn();
        return true;
    }

    fn wealthBonusPercent(self: *const World) u8 {
        if (self.ring.kind != .ring_wealth) return 0;
        const upgrade = self.ring.upgrade;
        if (upgrade >= 6) return 100;
        return 15 + upgrade * 15;
    }

    // Every current gold source is at most 100, so byte input and a 16-bit
    // intermediate preserve the rounded result without 32-bit arithmetic.
    fn scaleGold(self: *const World, amount: u8) u16 {
        const pct = self.wealthBonusPercent();
        const amount16: u16 = amount;
        const factor: u16 = 100 + @as(u16, pct);
        return (amount16 * factor + 50) / 100;
    }

    pub fn consumeSlot(self: *World, idx: usize) void {
        if (idx >= INV_SIZE) return;
        if (self.bag[idx].count > 1) {
            self.bag[idx].count -= 1;
        } else {
            self.bag[idx] = .{};
        }
        self.collectPendingDust();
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
        const rad: i8 = if (self.hero == .rogue) 2 else 1;
        var dy: i8 = -rad;
        while (dy <= rad) : (dy += 1) {
            var dx: i8 = -rad;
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

    pub fn weaponReach(self: *const World) i8 {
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

    pub fn startAutoWalk(self: *World, wx: i8, wy: i8) void {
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
                if (@abs(@as(i8, e.x) - self.px) <= 3 and @abs(@as(i8, e.y) - self.py) <= 3) {
                    self.auto_walking = false;
                    return false;
                }
            }
        }
        const dx: i8 = if (self.goal_x > self.px) 1 else if (self.goal_x < self.px) -1 else 0;
        const dy: i8 = if (self.goal_y > self.py) 1 else if (self.goal_y < self.py) -1 else 0;
        const moved = self.stepTurn(dx, dy, false);
        if (self.ghost_dialog or self.shop_dialog or self.wand_dialog) {
            self.auto_walking = false;
            return false;
        }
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

        if (action == 1 or action == 2) {
            if (item.kind == .cloak or item.kind == .rose or item.kind == .corpse_dust or item.kind == .tengu_mask or isBagItem(item.kind)) return;
            if (action == 2) {
                self.bag[idx] = .{};
                self.collectPendingDust();
            } else {
                self.beginAiming(idx);
            }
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
            .ration, .meat_cooked, .meat_stewed => {
                const food: struct { hunger: u8, healing: u8 } = switch (item.kind) {
                    .ration => .{ .hunger = 90, .healing = 2 },
                    .meat_cooked => .{ .hunger = 65, .healing = 3 },
                    else => .{ .hunger = 85, .healing = 5 },
                };
                self.hunger = @min(150, self.hunger + food.hunger);
                self.hp = @min(self.max_hp, self.hp + food.healing);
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
                swapSlots(&self.ring, &self.bag[idx]);
                self.endPlayerTurn();
            },
            .cloak => {
                _ = self.activateCloak();
            },
            .sword, .spear, .dagger => {
                swapSlots(&self.weapon, &self.bag[idx]);
                self.endPlayerTurn();
            },
            .armor_cloth, .armor_leather => {
                swapSlots(&self.armor, &self.bag[idx]);
                self.endPlayerTurn();
            },
            .wand_missile, .wand_regrowth, .stone, .seed_fire, .seed_sun, .seed_ice, .seed_sorrow => {
                self.beginAiming(idx);
            },
            else => {},
        }
    }

    // Equipment and bag slots exchange the full item state, including charges/upgrades.
    fn swapSlots(a: *ItemSlot, b: *ItemSlot) void {
        const old = a.*;
        a.* = b.*;
        b.* = old;
    }

    fn applyPotionEffect(self: *World, kind: gen.ItemKind, tx: i8, ty: i8) void {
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
                self.affectSplashEnemies(tx, ty, true);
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
                self.affectSplashEnemies(tx, ty, false);
            },
            .pot_pure => {
                self.pure_turns = 8;
                self.caustic = 0;
            },
            else => {},
        }
    }

    // Flame and frost share the same 3x3 target scan; only the effect differs.
    fn affectSplashEnemies(self: *World, tx: i8, ty: i8, burn: bool) void {
        for (&self.enemies.list, 0..) |*e, i| {
            if (e.hp == 0 or e.kind == .none or e.kind == .sad_ghost or
                @abs(@as(i8, e.x) - tx) > 1 or @abs(@as(i8, e.y) - ty) > 1) continue;
            if (burn) {
                self.damageEnemy(i, 9, false);
            } else {
                e.setFrozen(true);
                e.setTimer(4);
            }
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
                self.setNearbyEnemyState(4, 6);
            },
            .scr_tele => {
                const r_idx: usize = @intCast(mob.EnemyPool.nextRng(&self.rng) & 3);
                const rm = gen.getRoom(self.floor, self.seed, r_idx);
                self.px = rm.cx();
                self.py = rm.cy();
            },
            .scr_rage => {
                self.setNearbyEnemyState(5, 0);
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

    // Shared range and eligibility checks for scrolls that alter nearby foes.
    // A zero timer preserves the enemy's existing timer, as the rage scroll did.
    fn setNearbyEnemyState(self: *World, state: u8, timer: u8) void {
        for (&self.enemies.list) |*e| {
            if (e.hp > 0 and e.kind != .none and e.kind != .sad_ghost and @abs(@as(i8, e.x) - self.px) <= 8 and @abs(@as(i8, e.y) - self.py) <= 5) {
                e.setState(state);
                if (timer != 0) e.setTimer(timer);
            }
        }
    }

    fn triggerPlantAt(self: *World, tx: i8, ty: i8, on_hero: bool) void {
        if (self.plant_kind == .none or @as(i8, self.plant_x) != tx or @as(i8, self.plant_y) != ty) return;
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

    pub fn fireAtTarget(self: *World, tx: i8, ty: i8) void {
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

        if (kind == .bow or kind == .wand_missile) {
            const is_bow = kind == .bow;
            if (!is_bow) {
                if (self.aim_slot == 255 and self.weapon.count > 0) self.weapon.count -= 1;
                if (self.aim_slot < INV_SIZE and self.bag[self.aim_slot].count > 0) self.bag[self.aim_slot].count -= 1;
            }
            if (self.enemies.enemyAt(tx, ty)) |e_idx| {
                const dmg: u8 = if (is_bow) blk: {
                    const surprise = self.isHeroHidden();
                    break :blk 4 + self.lvl + (if (surprise) @as(u8, 3) else 0);
                } else blk: {
                    const wand_upgrade = if (self.aim_slot == 255) self.weapon.upgrade else self.bag[self.aim_slot].upgrade;
                    break :blk 7 + self.lvl + wand_upgrade * 2;
                };
                self.damageEnemy(e_idx, dmg, false);
            }
            self.endPlayerTurn();
            return;
        }

        if (kind == .wand_regrowth) {
            if (self.aim_slot < INV_SIZE and self.bag[self.aim_slot].count > 0) self.bag[self.aim_slot].count -= 1;
            const wand_upgrade = if (self.aim_slot == 255) self.weapon.upgrade else self.bag[self.aim_slot].upgrade;
            const dx: i8 = if (tx > self.px) 1 else if (tx < self.px) -1 else 0;
            const dy: i8 = if (ty > self.py) 1 else if (ty < self.py) -1 else 0;
            var step: i8 = 1;
            while (step <= 3 + @as(i8, @intCast(wand_upgrade))) : (step += 1) {
                const cx = self.px + dx * step;
                const cy = self.py + dy * step;
                var oy: i8 = -1;
                while (oy <= 1) : (oy += 1) {
                    var ox: i8 = -1;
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

    // Contact and attack interactions use the same NPC quest/dialog transitions.
    fn tryOpenNpcDialog(self: *World, kind: mob.EnemyKind) bool {
        switch (kind) {
            .sad_ghost => {
                self.ghost_dialog = true;
            },
            .shopkeeper => {
                self.shop_dialog = true;
                self.shop_notice = 0;
            },
            .wandmaker => {
                self.wand_dialog = true;
                if (!self.wand_quest_accepted and !self.wand_reward_claimed) self.corpse_dust_owed = true;
                self.wand_quest_accepted = true;
            },
            else => return false,
        }
        return true;
    }

    fn damageEnemy(self: *World, idx: usize, dmg: u8, physical: bool) void {
        const e = &self.enemies.list[idx];
        if (self.tryOpenNpcDialog(e.kind)) return;
        if (physical) self.invis_turns = 0;
        var dealt = dmg;
        if (self.ring.kind == .ring_accuracy) {
            dealt +|= 1;
            dealt +|= self.ring.upgrade;
        }

        if (e.kind == .tengu and self.tengu_phase == 1) {
            if (e.hp <= 100 or dealt >= e.hp - 100) {
                e.hp = 100;
                e.max_hp = 100;
                e.x = 18;
                e.y = 7;
                self.tengu_phase = 2;
                self.floor_state.tengu_arena_expanded = true;
                self.enemies.tengu = .{ .phase = 2 };
                self.px = 12;
                self.py = 7;
            } else {
                e.hp -= dealt;
            }
            return;
        }

        if (e.hp <= dealt) {
            const dead_x: i8 = e.x;
            const dead_y: i8 = e.y;
            const dead_kind = e.kind;
            e.hp = 0;
            e.kind = .none;
            self.resolveEnemyDeath(dead_kind, dead_x, dead_y, false);
        } else {
            e.hp -= dealt;
            if (physical) {
                self.enemies.onEnemyDamaged(idx, self.floor, self.seed, &self.floor_state);
            }
        }
    }

    fn resolveEnemyDeath(self: *World, kind: mob.EnemyKind, dead_x: i8, dead_y: i8, from_enemy_turn: bool) void {
        // Enemy-versus-enemy and gas kills keep their existing reduced reward:
        // gnolls drop 15 gold and Goo grants its boss XP/flag.
        if (from_enemy_turn) {
            if (kind == .gnoll) self.gold +|= self.scaleGold(15);
            if (kind == .goo) {
                self.gainXp(20);
                self.goo_defeated = true;
            }
            return;
        }

        const drop_gold: u8 = switch (kind) {
            .gnoll => 10 + @as(u8, @intCast(mob.EnemyPool.nextRng(&self.rng) & 15)),
            .crab => 4 + @as(u8, @intCast(mob.EnemyPool.nextRng(&self.rng) & 7)),
            .goo => 100,
            .skeleton => 6 + @as(u8, @intCast(mob.EnemyPool.nextRng(&self.rng) & 7)),
            else => if ((mob.EnemyPool.nextRng(&self.rng) & 1) == 0) 3 else 0,
        };
        self.gold +|= self.scaleGold(drop_gold);
        self.gainXp(if (kind == .goo or kind == .tengu) 20 else 4);

        if (kind == .goo) self.goo_defeated = true;
        if (kind == .tengu) {
            self.tengu_defeated = true;
            self.has_tengu_mask = true;
            self.victory = true;
        }
        if (kind == .skeleton) {
            self.skeleton_blast_x = @intCast(dead_x);
            self.skeleton_blast_y = @intCast(dead_y);
            self.skeleton_blast_timer = 2;
            if (self.corpse_dust_owed and !self.hasCorpseDust()) {
                self.corpse_dust_owed = false;
                if (!self.addItemRaw(.corpse_dust, 1)) self.corpse_dust_pending = true;
            }
            if (@abs(dead_x - self.px) <= 1 and @abs(dead_y - self.py) <= 1) self.applyDamage(4, true);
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

    pub fn stepTurn(self: *World, dx: i8, dy: i8, wait_turn: bool) bool {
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
            if (self.tryOpenNpcDialog(self.enemies.list[e_idx].kind)) return true;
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

        if (tile == .stairs_down and self.floor < gen.MAX_FLOORS) {
            self.enterFloor(self.floor + 1, false);
            return true;
        }

        if (tile == .stairs_up and self.floor > 1) {
            self.enterFloor(self.floor - 1, true);
            return true;
        }

        switch (tile) {
            .water => self.caustic = 0,
            .grass_high => {
                self.floor_state.setAltered(nx, ny);
                const r = mob.EnemyPool.nextRng(&self.rng);
                if ((r & 1) == 0) self.collectDew();
                if ((r & 3) == 1) _ = self.addItem(gen.rollSeed(self.floor, nx, ny, self.seed), 1);
            },
            .dew => {
                self.floor_state.setAltered(nx, ny);
                self.collectDew();
            },
            .gold => {
                self.floor_state.setAltered(nx, ny);
                const amt: u8 = 12 + @as(u8, @intCast(gen.hash2d(@as(i16, nx), @as(i16, ny), self.seed) & 15));
                self.gold +|= self.scaleGold(amt);
            },
            .dew_vial => self.collectGroundItem(.dew_vial, 0, nx, ny),
            .ring => self.collectGroundItem(gen.rollRing(self.floor, nx, ny, self.seed), 1, nx, ny),
            .ration, .meat_raw, .key, .rose, .potion, .scroll => {
                const kind: gen.ItemKind = switch (tile) {
                    .ration => .ration,
                    .meat_raw => .meat_raw,
                    .key => .key,
                    .rose => .rose,
                    .potion => gen.rollGroundItem(self.floor, nx, ny, self.seed, true),
                    .scroll => gen.rollGroundItem(self.floor, nx, ny, self.seed, false),
                    else => unreachable,
                };
                self.collectGroundItem(kind, 1, nx, ny);
            },
            .chest => {
                const is_vault = self.floor < 5 and gen.getRoom(self.floor, self.seed, 5).contains(nx, ny);
                const loot = gen.rollChestLoot(self.floor, nx, ny, self.seed, is_vault);
                self.collectGroundItem(loot, 1, nx, ny);
            },
            else => {},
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

    fn collectGroundItem(self: *World, kind: gen.ItemKind, qty: u8, wx: i8, wy: i8) void {
        if (self.addItem(kind, qty)) self.floor_state.setAltered(wx, wy);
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

        var dead_idx: usize = 0;
        while (dead_idx < mob.MAX_ENEMIES) : (dead_idx += 1) {
            if ((outcome.dead_mask & (@as(u8, 1) << @intCast(dead_idx))) == 0) continue;
            const e = &self.enemies.list[dead_idx];
            const kind = e.kind;
            const dead_x: i8 = e.x;
            const dead_y: i8 = e.y;
            e.kind = .none;
            self.resolveEnemyDeath(kind, dead_x, dead_y, true);
        }

        if (outcome.pull_dx != 0 or outcome.pull_dy != 0) {
            const pulled_x = self.px + @as(i8, outcome.pull_dx);
            const pulled_y = self.py + @as(i8, outcome.pull_dy);
            const pull_tile = gen.tileAt(self.floor, pulled_x, pulled_y, self.seed, &self.floor_state);
            if (gen.isWalkable(pull_tile) and pull_tile != .door_closed and !self.enemies.isOccupied(pulled_x, pulled_y)) {
                self.px = pulled_x;
                self.py = pulled_y;
            }
        }

        if (self.plant_kind != .none and self.enemies.enemyAt(self.plant_x, self.plant_y) != null) {
            self.triggerPlantAt(self.plant_x, self.plant_y, false);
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
