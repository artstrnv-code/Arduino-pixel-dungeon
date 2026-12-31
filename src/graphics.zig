// src/graphics.zig — Плоские таблицы во Flash (.text) + чтение через LPM (0 байт в SRAM, экономия >10 КБ Flash)

pub const Sprite = enum(u8) {
    empty = 0,
    floor,
    wall,
    door_closed,
    door_open,
    door_locked,
    secret_door,
    stairs_down,
    stairs_up,
    grass_high,
    grass_trampled,
    water,
    chest,
    alchemy_pot,
    trap_hidden,
    trap_fire,
    trap_poison,
    plant_sprout,
    warrior,
    mage,
    rogue,
    huntress,
    ration,
    meat_raw,
    meat_cooked,
    meat_stewed,
    wand_missile,
    wand_regrowth,
    dew,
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
    gold,
    seed,
    potion,
    scroll,
    rat,
    gnoll,
    crab,
    fly,
    slime,
    rat_king,
    sad_ghost,
    boss_goo,
    blast,
    gas_cloud,
    frost_cloud,
    telegraph,
    aim_cross,
    hud_heart,
    hud_search,
    hud_bag,
    ring,
    dm100,
    thief,
    guard,
    skeleton,
    boss_tengu,
    shopkeeper,
    wandmaker,
    bag_seeds,
    bag_quiver,
    bag_wands,
    bag_scrolls,
    corpse_dust,
    tengu_mask,
    bomb,
    electric_plus,
    electric_cross,
};

const packed_text = @import("compressed_text.zig");

pub const TextId = enum(u8) {
    title,
    warrior,
    mage,
    rogue,
    huntress,
    seed_lbl,
    start_btn,
    ram_lbl,
    bag_title,
    back_btn,
    lv_lbl,
    food_lbl,
    gold_lbl,
    use_btn,
    throw_btn,
    qs1_btn,
    qs2_btn,
    drop_btn,
    inspect_title,
    close_btn,
    hp_lbl,
    desc_warrior,
    desc_mage,
    desc_rogue,
    desc_huntress,
    win_msg,
    lose_msg,
    restart_btn,
    ghost_title,
    ghost_ask1,
    ghost_ask2,
    ghost_thx1,
    ghost_thx2,
    ghost_wep,
    ghost_arm,
    it_ration,
    it_meat_raw,
    it_meat_cook,
    it_meat_stew,
    it_wnd_msl,
    it_wnd_grs,
    it_dew_vial,
    it_sword,
    it_spear,
    it_dagger,
    it_bow,
    it_cloak,
    it_arm_cloth,
    it_arm_leath,
    it_stone,
    it_seal,
    it_key,
    it_rose,
    it_seed_fire,
    it_seed_sun,
    it_seed_ice,
    it_seed_sor,
    it_empty,
    pot_red,
    pot_blue,
    pot_green,
    pot_amber,
    pot_violet,
    pot_silver,
    pot_heal,
    pot_flame,
    pot_gas,
    pot_invis,
    pot_frost,
    pot_pure,
    scr_kaunan,
    scr_sowilo,
    scr_laguz,
    scr_yngvi,
    scr_gyfu,
    scr_raido,
    scr_upgrade,
    scr_ident,
    scr_lullaby,
    scr_tele,
    scr_rage,
    scr_rechg,
    mob_rat,
    mob_gnoll,
    mob_crab,
    mob_fly,
    mob_slime,
    mob_king,
    mob_ghost,
    mob_goo,
    d_rat,
    d_gnoll,
    d_crab,
    d_fly,
    d_slime,
    d_king,
    d_ghost,
    d_goo,
    t_wall,
    t_floor,
    t_door_c,
    t_door_o,
    t_door_l,
    t_st_dn,
    t_st_up,
    t_grass_h,
    t_grass_t,
    t_water,
    t_chest,
    t_pot,
    t_trap,
    t_plant,
    t_key,
    t_rose,
    t_gold,
    d_wall,
    d_door_c,
    d_door_l,
    d_grass_h,
    d_water,
    d_chest,
    d_pot,
    d_trap,
    d_plant,
    it_ring_agility,
    it_ring_accuracy,
    it_ring_protection,
    it_ring_elements,
    it_ring_wealth,
    it_seed_pouch,
    it_quiver,
    it_wand_holster,
    it_scroll_holder,
    it_corpse_dust,
    it_tengu_mask,
    mob_dm100,
    mob_thief,
    mob_guard,
    mob_skeleton,
    mob_tengu,
    mob_shopkeeper,
    mob_wandmaker,
    d_dm100,
    d_thief,
    d_guard,
    d_skeleton,
    d_tengu,
    shop_title,
    shop_close,
    shop_sold,
    shop_no_gold,
    shop_no_space,
    shop_gold,
    wand_title,
    wand_intro,
    wand_search,
    wand_choose,
    wand_done,
    wand_full,
    wand_plus,
    wand_dust,
    container_title,
    container_take,
    container_empty,
    t_bomb,
    t_electro,
    win_mask,
};

inline fn flashByte(ptr: [*]const u8, offset: u16) u8 {
    const addr = @intFromPtr(ptr) +% offset;
    return asm volatile (
        \\ lpm %[res], Z
        : [res] "=r" (-> u8),
        : [addr] "z" (addr),
    );
}

inline fn flashWord(ptr: [*]const u16, idx: u8) u16 {
    const p: [*]const u8 = @ptrCast(ptr);
    const off: u16 = @as(u16, idx) << 1;
    const lo = flashByte(p, off);
    const hi = flashByte(p, off + 1);
    return (@as(u16, hi) << 8) | lo;
}

// Decode one character at a time so OLED text drawing does not keep a
// 24-byte temporary line on the AVR stack.
pub const TextReader = struct {
    position: u16,
    end: u16,
    wanted_line: u8,
    line: u8 = 0,
    phrase_pos: u8 = 0,
    in_phrase: bool = false,
    emitted: u8 = 0,
    finished: bool = false,

    pub fn init(id: TextId) TextReader {
        const text_index: usize = @intFromEnum(id);
        const block = text_index / packed_text.strings_per_block;
        const offsets: [*]const u16 = @ptrCast(&packed_text.block_offsets);
        return .{
            .position = flashWord(offsets, @intCast(block)),
            .end = flashWord(offsets, @intCast(block + 1)),
            .wanted_line = @intCast(text_index % packed_text.strings_per_block),
        };
    }

    pub noinline fn next(self: *TextReader) ?u8 {
        if (self.finished or self.emitted >= 24) return null;

        const blob: [*]const u8 = @ptrCast(&packed_text.blob);
        const dictionary_offsets: [*]const u8 = @ptrCast(&packed_text.dictionary_offsets);
        const dictionary: [*]const u8 = @ptrCast(&packed_text.dictionary);
        const dictionary_len: u8 = @intCast(packed_text.dictionary.len);
        const phrase_count: u8 = @intCast(packed_text.dictionary_offsets.len);

        while (self.position < self.end) {
            if (self.in_phrase) {
                if (self.phrase_pos >= dictionary_len) {
                    self.finished = true;
                    return null;
                }
                const ch = flashByte(dictionary, self.phrase_pos);
                if (ch == 0) {
                    self.in_phrase = false;
                    continue;
                }
                self.phrase_pos += 1;
                if (self.line == self.wanted_line) {
                    self.emitted += 1;
                    return ch;
                }
                continue;
            }

            const token = flashByte(blob, self.position);
            self.position += 1;
            if (token == 0) {
                if (self.line == self.wanted_line) {
                    self.finished = true;
                    return null;
                }
                self.line += 1;
                continue;
            }
            if (token < 0x80) {
                if (self.line == self.wanted_line) {
                    self.emitted += 1;
                    return token;
                }
                continue;
            }

            const phrase_index = token & 0x7F;
            if (phrase_index >= phrase_count) {
                self.finished = true;
                return null;
            }
            self.phrase_pos = flashByte(dictionary_offsets, phrase_index);
            self.in_phrase = true;
        }

        self.finished = true;
        return null;
    }
};

pub inline fn focus_col(dx: u8) u8 {
    return switch (dx) {
        0, 7 => 0b11000011,
        1, 6 => 0b10000001,
        else => 0,
    };
}

// Derived silhouettes keep only their XOR pixels and reuse their base at draw time.
// With these patches, the three old 8-byte table entries become 18 patch bytes.
const sprite_delta_data linksection(".text") = [_]u8{
    // rat -> gnoll, rows 0..6
    60, 30, 71, 98, 70, 104, 32,
    // rat -> rat king, rows 2..5
    5, 3, 7, 1,
    // rogue -> shopkeeper, rows 0..6
    76, 2, 4, 1, 4, 2, 76,
};

const sprite_table linksection(".text") = [_][8]u8{
    .{ 0, 0, 0, 0, 0, 0, 0, 0 }, // empty
    .{ 0, 0, 0, 16, 0, 0, 0, 0 }, // floor
    .{ 255, 137, 137, 255, 161, 161, 255, 0 }, // wall
    .{ 255, 129, 189, 165, 189, 129, 255, 0 }, // door_closed
    .{ 255, 129, 1, 1, 1, 129, 255, 0 }, // door_open
    .{ 255, 153, 189, 189, 153, 129, 255, 0 }, // door_locked
    .{ 255, 137, 137, 255, 161, 161, 255, 0 }, // secret_door
    .{ 127, 65, 97, 81, 73, 69, 127, 0 }, // stairs_down
    .{ 127, 69, 73, 81, 97, 65, 127, 0 }, // stairs_up
    .{ 96, 28, 120, 62, 120, 28, 96, 0 }, // grass_high
    .{ 64, 96, 64, 96, 64, 96, 64, 0 }, // grass_trampled
    .{ 16, 8, 16, 32, 16, 8, 16, 0 }, // water
    .{ 124, 66, 90, 90, 66, 124, 0, 0 }, // chest
    .{ 56, 124, 254, 186, 254, 124, 56, 0 }, // alchemy_pot
    .{ 0, 0, 0, 16, 0, 0, 0, 0 }, // trap_hidden
    .{ 129, 90, 60, 126, 60, 90, 129, 0 }, // trap_fire
    .{ 129, 66, 36, 24, 36, 66, 129, 0 }, // trap_poison
    .{ 0, 64, 96, 124, 96, 64, 0, 0 }, // plant_sprout
    .{ 56, 68, 126, 127, 126, 24, 124, 0 }, // warrior
    .{ 16, 56, 124, 126, 56, 16, 127, 1 }, // mage
    .{ 112, 124, 94, 127, 94, 124, 112, 0 }, // rogue
    .{ 24, 60, 126, 60, 24, 66, 60, 0 }, // huntress
    .{ 60, 102, 126, 126, 102, 60, 0, 0 }, // ration
    .{ 24, 60, 126, 102, 60, 24, 0, 0 }, // meat_raw
    .{ 24, 60, 126, 126, 60, 24, 0, 0 }, // meat_cooked
    .{ 60, 126, 255, 219, 255, 126, 60, 0 }, // meat_stewed
    .{ 64, 32, 16, 8, 4, 2, 5, 0 }, // wand_missile
    .{ 64, 32, 24, 12, 6, 11, 4, 0 }, // wand_regrowth
    .{ 0, 48, 120, 126, 120, 48, 0, 0 }, // dew
    .{ 0, 120, 132, 158, 132, 120, 0, 0 }, // dew_vial
    .{ 64, 32, 80, 40, 20, 10, 6, 0 }, // sword
    .{ 64, 32, 16, 8, 4, 6, 7, 0 }, // spear
    .{ 0, 64, 48, 24, 12, 6, 0, 0 }, // dagger
    .{ 0, 66, 36, 24, 126, 0, 0, 0 }, // bow
    .{ 124, 126, 62, 62, 126, 124, 0, 0 }, // cloak
    .{ 62, 65, 126, 126, 65, 62, 0, 0 }, // armor_cloth
    .{ 62, 127, 118, 118, 127, 62, 0, 0 }, // armor_leather
    .{ 0, 24, 60, 60, 24, 0, 0, 0 }, // stone
    .{ 60, 66, 153, 165, 153, 66, 60, 0 }, // seal
    .{ 12, 18, 12, 8, 8, 24, 8, 0 }, // key
    .{ 16, 58, 124, 58, 16, 8, 0, 0 }, // rose
    .{ 0, 24, 60, 126, 60, 24, 0, 0 }, // gold
    .{ 0, 0, 24, 60, 24, 0, 0, 0 }, // seed
    .{ 0, 112, 136, 158, 136, 112, 0, 0 }, // potion
    .{ 60, 66, 90, 90, 66, 60, 0, 0 }, // scroll
    .{ 64, 32, 56, 60, 58, 40, 0, 0 }, // rat
    .{ 118, 60, 126, 60, 118, 0, 0, 0 }, // crab
    .{ 20, 42, 28, 62, 28, 42, 20, 0 }, // fly
    .{ 96, 112, 120, 124, 120, 112, 96, 0 }, // slime
    .{ 124, 130, 146, 130, 146, 130, 124, 0 }, // sad_ghost
    .{ 112, 248, 250, 254, 250, 248, 112, 0 }, // boss_goo
    .{ 165, 66, 36, 255, 36, 66, 165, 0 }, // blast
    .{ 36, 82, 36, 74, 36, 82, 36, 0 }, // gas_cloud
    .{ 73, 42, 28, 127, 28, 42, 73, 0 }, // frost_cloud
    .{ 255, 129, 0, 0, 0, 0, 129, 255 }, // telegraph
    .{ 24, 36, 66, 153, 66, 36, 24, 0 }, // aim_cross
    .{ 12, 30, 60, 120, 60, 30, 12, 0 }, // hud_heart
    .{ 28, 34, 34, 28, 32, 64, 0, 0 }, // hud_search
    .{ 120, 132, 142, 142, 132, 120, 0, 0 }, // hud_bag
    .{ 60, 66, 129, 129, 66, 60, 0, 0 }, // ring
    .{ 60, 126, 90, 126, 60, 102, 90, 0 }, // dm100
    .{ 24, 60, 126, 90, 126, 24, 36, 0 }, // thief
    .{ 126, 126, 90, 126, 60, 60, 36, 0 }, // guard
    .{ 60, 66, 90, 126, 90, 66, 60, 0 }, // skeleton
    .{ 60, 126, 90, 126, 126, 66, 60, 0 }, // boss_tengu
    .{ 60, 66, 126, 90, 126, 66, 60, 0 }, // wandmaker
    .{ 0, 60, 66, 90, 90, 66, 60, 0 }, // bag_seeds
    .{ 0, 60, 66, 126, 126, 66, 60, 0 }, // bag_quiver
    .{ 0, 60, 66, 90, 126, 66, 60, 0 }, // bag_wands
    .{ 0, 60, 66, 126, 90, 66, 60, 0 }, // bag_scrolls
    .{ 0, 24, 60, 126, 60, 24, 0, 0 }, // corpse_dust
    .{ 60, 126, 219, 255, 219, 126, 60, 0 }, // tengu_mask
    .{ 0, 60, 126, 255, 126, 60, 0, 0 }, // bomb
    .{ 24, 24, 126, 24, 24, 0, 126, 0 }, // electric_plus
    .{ 66, 36, 24, 24, 36, 66, 0, 0 }, // electric_cross
};

inline fn rawSpriteIndex(sp: Sprite) u16 {
    const index: u16 = @intFromEnum(sp);
    if (index > @intFromEnum(Sprite.shopkeeper)) return index - 3;
    if (index > @intFromEnum(Sprite.rat_king)) return index - 2;
    if (index > @intFromEnum(Sprite.gnoll)) return index - 1;
    return index;
}

// Read one row directly from Flash. Derived sprites apply their XOR patch on
// demand, so the OLED path never needs an eight-byte temporary sprite buffer.
pub noinline fn sprite_byte(sp: Sprite, row: u8) u8 {
    if (row >= 8) return 0;

    var base_sprite = sp;
    if (sp == .gnoll or sp == .rat_king) base_sprite = .rat;
    if (sp == .shopkeeper) base_sprite = .rogue;

    const table: [*]const u8 = @ptrCast(&sprite_table);
    const base = rawSpriteIndex(base_sprite) * 8 + @as(u16, row);
    var value = flashByte(table, base);

    const patch: [*]const u8 = @ptrCast(&sprite_delta_data);
    if (sp == .gnoll and row < 7) {
        value ^= flashByte(patch, row);
    } else if (sp == .rat_king and row >= 2 and row < 6) {
        value ^= flashByte(patch, 7 + @as(u16, row - 2));
    } else if (sp == .shopkeeper and row < 7) {
        value ^= flashByte(patch, 11 + @as(u16, row));
    }
    return value;
}

// Kept for callers that need a complete sprite; normal rendering streams rows
// with sprite_byte() and does not allocate this array.
pub fn sprite_bytes(sp: Sprite) [8]u8 {
    var result: [8]u8 = undefined;
    var row: u8 = 0;
    while (row < 8) : (row += 1) result[row] = sprite_byte(sp, row);
    return result;
}

const font_alnum linksection(".text") = [_][5]u8{
    // 0..9 (индексы 0..9)
    .{ 62, 81, 73, 69, 62 },
    .{ 0, 66, 127, 64, 0 },
    .{ 66, 97, 81, 73, 70 },
    .{ 33, 65, 69, 75, 49 },
    .{ 24, 20, 18, 127, 16 },
    .{ 39, 69, 69, 69, 57 },
    .{ 60, 74, 73, 73, 48 },
    .{ 1, 113, 9, 5, 3 },
    .{ 54, 73, 73, 73, 54 },
    .{ 6, 73, 73, 41, 30 },
    // A..Z (индексы 10..35)
    .{ 124, 18, 17, 18, 124 },
    .{ 127, 73, 73, 73, 54 },
    .{ 62, 65, 65, 65, 34 },
    .{ 127, 65, 65, 65, 62 },
    .{ 127, 73, 73, 73, 65 },
    .{ 127, 9, 9, 1, 1 },
    .{ 62, 65, 81, 81, 50 },
    .{ 127, 8, 8, 8, 127 },
    .{ 0, 65, 127, 65, 0 },
    .{ 32, 64, 65, 63, 1 },
    .{ 127, 8, 20, 34, 65 },
    .{ 127, 64, 64, 64, 64 },
    .{ 127, 2, 12, 2, 127 },
    .{ 127, 4, 8, 16, 127 },
    .{ 62, 65, 65, 65, 62 },
    .{ 127, 9, 9, 9, 6 },
    .{ 62, 65, 81, 33, 94 },
    .{ 127, 9, 25, 41, 70 },
    .{ 70, 73, 73, 73, 49 },
    .{ 1, 1, 127, 1, 1 },
    .{ 63, 64, 64, 64, 63 },
    .{ 31, 32, 64, 32, 31 },
    .{ 63, 64, 56, 64, 63 },
    .{ 99, 20, 8, 20, 99 },
    .{ 7, 8, 112, 8, 7 },
    .{ 97, 81, 73, 69, 67 },
};

pub noinline fn glyph_byte(ch: u8, col: u8) u8 {
    if (col >= 5) return 0;

    var glyph_index: u8 = 0;
    if (ch >= '0' and ch <= '9') {
        glyph_index = ch - '0';
    } else if (ch >= 'A' and ch <= 'Z') {
        glyph_index = ch - 'A' + 10;
    } else {
        return switch (ch) {
            ':' => if (col == 1 or col == 2) 54 else 0,
            '-' => 8,
            '+' => if (col == 2) 62 else 8,
            '/' => switch (col) { 0 => 32, 1 => 16, 2 => 8, 3 => 4, else => 2 },
            '<' => switch (col) { 0 => 8, 1 => 20, 2 => 34, 3 => 65, else => 0 },
            '>' => switch (col) { 0 => 0, 1 => 65, 2 => 34, 3 => 20, else => 8 },
            '.' => if (col == 1 or col == 2) 96 else 0,
            '!' => if (col == 2) 95 else 0,
            '?' => switch (col) { 0 => 2, 1 => 1, 2 => 81, 3 => 9, else => 6 },
            else => 0,
        };
    }

    const base: u16 = @as(u16, glyph_index) * 5 + @as(u16, col);
    const p: [*]const u8 = @ptrCast(&font_alnum);
    return flashByte(p, base);
}

pub fn glyph(ch: u8) [5]u8 {
    var result: [5]u8 = undefined;
    var col: u8 = 0;
    while (col < 5) : (col += 1) result[col] = glyph_byte(ch, col);
    return result;
}

// Source strings for pack_text.py. Runtime reads the generated dictionary-coded table below.
const raw_strings = [_][]const u8{
    "PIXEL DUNGEON",
    "WARRIOR",
    "MAGE",
    "ROGUE",
    "HUNTRESS",
    "SEED:",
    "START",
    "SP:",
    "BAG",
    "BACK",
    "LV:",
    "FD:",
    "AU:",
    "USE / EQUIP",
    "THROW",
    "QUICKSLOT 1",
    "QUICKSLOT 2",
    "DROP",
    "INSPECT",
    "CLOSE",
    "HP:",
    "SEAL + STONE",
    "MAGIC STAFF",
    "CLOAK + 5X5 SRCH",
    "SPIRIT BOW",
    "TENGU DEFEATED!",
    "YOU DIED...",
    "RESTART",
    "SAD GHOST",
    "FIND MY DRIED ROSE",
    "IN THIS FLOOR...",
    "MY ROSE! TAKE THIS",
    "CHOOSE REWARD:",
    "WEAPON +1",
    "ARMOR +1",
    "RATION",
    "RAW MEAT",
    "COOK MEAT",
    "STEW MEAT",
    "WND MISSL",
    "WND GRASS",
    "DEW VIAL",
    "SWORD",
    "SPEAR",
    "DAGGER",
    "SPIRIT BOW",
    "SHAD CLOAK",
    "CLOTH ARM",
    "LEATH ARM",
    "STONE",
    "WAR SEAL",
    "IRON KEY",
    "DRIED ROSE",
    "FIRE SEED",
    "SUN SEED",
    "ICE SEED",
    "GAS SEED",
    "EMPTY",
    "RED POTION",
    "BLUE POTN",
    "GREEN POTN",
    "AMBER POTN",
    "VIOLT POTN",
    "SILVR POTN",
    "POT HEAL",
    "POT FLAME",
    "POT GAS",
    "POT INVIS",
    "POT FROST",
    "POT PURE",
    "SCR KAUNAN",
    "SCR SOWILO",
    "SCR LAGUZ",
    "SCR YNGVI",
    "SCR GYFU",
    "SCR RAIDO",
    "SCR UPGRD",
    "SCR IDENT",
    "SCR LULLBY",
    "SCR TELEP",
    "SCR RAGE",
    "SCR RECHG",
    "SEWER RAT",
    "GNOLL SCOUT",
    "SEWER CRAB",
    "SWARM FLIES",
    "ACID SLIME",
    "RAT KING",
    "SAD GHOST",
    "BOSS: GOO",
    "SEWER VERMIN",
    "DROPS GOLD",
    "FAST + TOUGH",
    "SPLITS ON HIT",
    "ACID ATTACK",
    "GUARD CHESTS",
    "WANTS DRIED ROSE",
    "2T BLAST+WATER",
    "STONE WALL",
    "SEWER FLOOR",
    "CLOSED DOOR",
    "OPEN DOOR",
    "LOCKED VAULT",
    "STAIRS DOWN",
    "STAIRS UP",
    "HIGH GRASS",
    "TRAMPLED",
    "WATER",
    "CHEST",
    "ALCHEMY POT",
    "DANGER TRAP",
    "MAGIC PLANT",
    "IRON KEY",
    "DRIED ROSE",
    "GOLD COINS",
    "SOLID WALL",
    "SURPRISE HIT",
    "NEEDS KEY",
    "DEW + SEEDS",
    "WASHES ACID",
    "GEAR OR POTN",
    "THROW 2 SEEDS/MEAT",
    "STEP TRIGGERS!",
    "STEP TO ACTIVATE",
    "RING AGILITY",
    "RING ACCURACY",
    "RING PROTECT",
    "RING ELEMENTS",
    "RING WEALTH",
    "SEED POUCH",
    "MISSILE QUIVER",
    "WAND HOLSTER",
    "SCROLL HOLDER",
    "CORPSE DUST",
    "TENGU MASK",
    "DM-100",
    "THIEF",
    "PRISON GUARD",
    "SKELETON",
    "TENGU",
    "SHOPKEEPER",
    "WANDMAKER",
    "RANGED LIGHTNING",
    "ATTACKS AND FLEES",
    "PULLS YOU CLOSE",
    "BONE BLAST 3X3",
    "SHURIKENS + TRAPS",
    "SHOP",
    "CLOSE",
    "SOLD",
    "NEED MORE GOLD",
    "BAG IS FULL",
    "GOLD:",
    "WANDMAKER",
    "BRING CORPSE DUST",
    "SKELETONS DROP IT",
    "CHOOSE WAND +1",
    "THANK YOU",
    "FREE A BAG SLOT",
    "+1",
    "CORPSE DUST:",
    "CONTAINER",
    "TAKE ITEM",
    "EMPTY",
    "BOMB 5X5",
    "ELECTRIC TRAP",
    "MASK OBTAINED",
};

pub fn decodeText(id: TextId, out: *[24]u8) u8 {
    out.* = @splat(0);
    var length: u8 = 0;
    var reader = TextReader.init(id);
    while (reader.next()) |ch| {
        out[length] = ch;
        length += 1;
    }
    return length;
}
