// src/main.zig — Главный цикл порта Pixel Dungeon (4 класса, золото, Quickslots 1/2, поиск 3x3/5x5, квест Призрака)

const hal = @import("hal.zig");
const gfx = @import("graphics.zig");
const gen = @import("gen.zig");
const mob = @import("enemies.zig");
const wrd = @import("world.zig");

// The title screen never reads World; initRunState prepares it before play mode starts.
// Keep it out of Flash's .data copy image and let startup place it in .bss.
var world: wrd.World = undefined;

const UiMode = enum(u8) {
    title = 0,
    play,
    bag,
    item_menu,
    inspect_view,
    ghost_dialog,
    shop,
    wandmaker,
    container,
    end_screen,
};

const PlayFocus = struct {
    gx: u8 = 8,
    gy: u8 = 3,
    hud_btn: u8 = 0,
};

const HeroVisuals = struct {
    sprite: gfx.Sprite,
    name: gfx.TextId,
    description: gfx.TextId,
};

// HeroClass, Sprite, and these TextId groups use the same four-value order.
fn heroVisuals(hero: wrd.HeroClass) HeroVisuals {
    const index = @intFromEnum(hero);
    return .{
        .sprite = @enumFromInt(@intFromEnum(gfx.Sprite.warrior) + index),
        .name = @enumFromInt(@intFromEnum(gfx.TextId.warrior) + index),
        .description = @enumFromInt(@intFromEnum(gfx.TextId.desc_warrior) + index),
    };
}

const EnemyTextIds = struct {
    title: gfx.TextId,
    description: gfx.TextId,
};

fn enemyTextIds(kind: mob.EnemyKind) EnemyTextIds {
    const value = @intFromEnum(kind);
    if (value == @intFromEnum(mob.EnemyKind.none)) return .{ .title = .it_empty, .description = .it_empty };
    if (value <= @intFromEnum(mob.EnemyKind.goo)) {
        const index = value - @intFromEnum(mob.EnemyKind.rat);
        return .{
            .title = @enumFromInt(@intFromEnum(gfx.TextId.mob_rat) + index),
            .description = @enumFromInt(@intFromEnum(gfx.TextId.d_rat) + index),
        };
    }
    if (value <= @intFromEnum(mob.EnemyKind.tengu)) {
        const index = value - @intFromEnum(mob.EnemyKind.dm100);
        return .{
            .title = @enumFromInt(@intFromEnum(gfx.TextId.mob_dm100) + index),
            .description = @enumFromInt(@intFromEnum(gfx.TextId.d_dm100) + index),
        };
    }
    const npc_text: gfx.TextId = if (kind == .shopkeeper) .shop_title else .wand_title;
    return .{ .title = npc_text, .description = npc_text };
}

fn telegraphEdgeMask(w: *const wrd.World, wx: i8, wy: i8) u8 {
    var mask: u8 = 0;
    if (w.enemies.tengu.bomb_timer > 0) {
        const dx = wx - @as(i8, w.enemies.tengu.bomb_x);
        const dy = wy - @as(i8, w.enemies.tengu.bomb_y);
        if (@abs(dx) <= 2 and @abs(dy) <= 2) {
            if (dx == -2) mask |= 1;
            if (dx == 2) mask |= 2;
            if (dy == -2) mask |= 4;
            if (dy == 2) mask |= 8;
        }
    }
    const act = w.enemies.telegraph.active;
    if (act != 1 and act != 2) return mask;
    const rad: i8 = if (act == 1) 1 else 2;
    const cx: i8 = w.enemies.telegraph.cx;
    const cy: i8 = w.enemies.telegraph.cy;
    const dx = wx - cx;
    const dy = wy - cy;
    if (@abs(dx) > rad or @abs(dy) > rad) return mask;

    var goo_mask: u8 = 0;
    if (dx == -rad) goo_mask |= 1;
    if (dx == rad) goo_mask |= 2;
    if (dy == -rad) goo_mask |= 4;
    if (dy == rad) goo_mask |= 8;
    return mask | goo_mask;
}

fn screenCellSprite(w: *const wrd.World, wx: i8, wy: i8, gx: u8, gy: u8, inspecting: bool) gfx.Sprite {
    if (w.enemies.telegraph.active == 3) {
        const dx = @abs(wx - @as(i8, w.enemies.telegraph.cx));
        const dy = @abs(wy - @as(i8, w.enemies.telegraph.cy));
        if (dx <= 2 and dy <= 2) return .blast;
    }

    if (w.skeleton_blast_timer > 0 and
        @abs(wx - @as(i8, w.skeleton_blast_x)) <= 1 and
        @abs(wy - @as(i8, w.skeleton_blast_y)) <= 1)
    {
        return .blast;
    }

    if (w.enemies.tengu.bomb_flash > 0 and
        @abs(wx - @as(i8, w.enemies.tengu.bomb_x)) <= 2 and
        @abs(wy - @as(i8, w.enemies.tengu.bomb_y)) <= 2)
    {
        return .blast;
    }

    if (w.enemies.tengu.bomb_timer > 0 and wx == w.enemies.tengu.bomb_x and wy == w.enemies.tengu.bomb_y) {
        return .bomb;
    }
    if (w.enemies.tengu.electric_timer > 0 and mob.EnemyPool.electricHits(wx, wy, w.enemies.tengu.electric_x, w.enemies.tengu.electric_y, w.enemies.tengu.electric_pattern)) {
        return if (w.enemies.tengu.electric_pattern == 0) .electric_plus else .electric_cross;
    }

    if (w.blast_timer > 0 and wx == w.aim_x and wy == w.aim_y) {
        return .blast;
    }

    if ((w.aiming or inspecting) and wx == w.aim_x and wy == w.aim_y) {
        return .aim_cross;
    }

    if (gx == 8 and gy == 3) {
        return heroVisuals(w.hero).sprite;
    }

    if (w.enemies.enemyAt(wx, wy)) |idx| {
        const e = w.enemies.list[idx];
        if (e.isFrozen()) return .frost_cloud;
        return mob.EnemyPool.spriteOf(e.kind);
    }

    for (w.enemies.tengu.poison_traps) |trap| {
        if (trap.active and wx == @as(i8, trap.x()) and wy == @as(i8, trap.y())) return .trap_poison;
    }

    if (w.gas_turns > 0 and @abs(wx - @as(i8, w.gas_x)) <= 1 and @abs(wy - @as(i8, w.gas_y)) <= 1) {
        return .gas_cloud;
    }

    if (w.plant_kind != .none and wx == @as(i8, w.plant_x) and wy == @as(i8, w.plant_y)) {
        return .plant_sprout;
    }

    return gen.tileAt(w.floor, wx, wy, w.seed, &w.floor_state);
}

fn drawCell(w: *const wrd.World, gx: u8, gy: u8, foc: PlayFocus, inspecting: bool) void {
    const wx: i8 = w.px - 8 + @as(i8, @intCast(gx));
    const wy: i8 = w.py - 3 + @as(i8, @intCast(gy));
    const is_foc = (foc.gy == gy and foc.gx == gx);
    const edge = telegraphEdgeMask(w, wx, wy);
    hal.stream_sprite_ex(gy, gx, screenCellSprite(w, wx, wy, gx, gy, inspecting), is_foc, edge);
    if (w.enemies.tengu.bomb_timer > 0 and wx == w.enemies.tengu.bomb_x and wy == w.enemies.tengu.bomb_y) {
        hal.stream_char(gy, gx * 8 + 1, '0' + @as(u8, @min(9, w.enemies.tengu.bomb_timer)));
    }
}

fn drawQuickSlotIcon(w: *const wrd.World, which: u8, grid_x: u8, cnt_col: u8, focused: bool) void {
    const info = w.quickSlotInfo(which);
    if (info.kind == .none) {
        hal.stream_sprite(7, grid_x, .empty, focused);
        hal.stream_char(7, cnt_col, '-');
        return;
    }
    hal.stream_sprite(7, grid_x, wrd.World.itemSprite(info.kind), focused);
    if (info.kind == .bow) {
        hal.stream_char(7, cnt_col, '8');
    } else if (info.kind == .dew_vial and info.count >= 10) {
        hal.stream_char(7, cnt_col, 'F');
    } else {
        hal.stream_char(7, cnt_col, '0' + @as(u8, @min(9, info.count)));
    }
}

fn drawHud(w: *const wrd.World, foc: PlayFocus, inspecting: bool) void {
    const on_hud = (foc.gy == 7);

    hal.stream_sprite(7, 0, .hud_heart, false);
    hal.stream_num(7, 8, w.hp, 2);
    hal.stream_char(7, 20, ' ');

    hal.stream_char(7, 26, 'F');
    hal.stream_char(7, 32, '0' + w.floor);
    hal.stream_char(7, 38, ' ');

    hal.stream_sprite(7, 5, if (inspecting) .aim_cross else .hud_search, on_hud and foc.hud_btn == 0);
    hal.stream_sprite(7, 6, .empty, false);

    drawQuickSlotIcon(w, 1, 7, 64, on_hud and foc.hud_btn == 1);
    hal.stream_char(7, 70, ' ');

    drawQuickSlotIcon(w, 2, 9, 80, on_hud and foc.hud_btn == 2);
    hal.stream_char(7, 86, ' ');

    hal.stream_sprite(7, 11, .hud_bag, on_hud and foc.hud_btn == 3);
    hal.stream_sprite(7, 12, .empty, false);

    hal.stream_char(7, 104, 'R');
    hal.stream_num(7, 110, hal.used_sram(), 3);
}

fn drawFullGame(w: *const wrd.World, foc: PlayFocus, inspecting: bool) void {
    // The map view is exactly 16 columns wide, so one byte index replaces two loops.
    var cell: u8 = 0;
    while (cell < 112) : (cell += 1) {
        drawCell(w, cell & 15, cell >> 4, foc, inspecting);
    }
    drawHud(w, foc, inspecting);
}

fn redrawPlay(w: *const wrd.World, foc: PlayFocus, inspecting: bool) void {
    hal.clear_screen();
    drawFullGame(w, foc, inspecting);
}

fn updateLeds(w: *const wrd.World) void {
    const low_hp = (w.hp <= 6);
    const hungry_or_acid = (w.hunger == 0 or w.caustic > 0);
    const shield_or_stealth = (w.seal_shield > 0 or w.isHeroHidden() or w.pure_turns > 0 or w.sun_regen > 0);
    const boss_charge = (w.enemies.telegraph.active == 1 or w.enemies.telegraph.active == 2 or
        w.enemies.tengu.bomb_timer > 0 or w.enemies.tengu.electric_timer > 0);
    hal.set_leds(low_hp, hungry_or_acid, shield_or_stealth, boss_charge);
}

noinline fn drawEndScreen(victory: bool) void {
    hal.clear_screen();
    _ = hal.stream_text(3, 18, if (victory) .win_msg else .lose_msg);
    if (victory) _ = hal.stream_text(4, 30, .win_mask);
    _ = hal.stream_text_inv(5, 42, .restart_btn, true);
}

noinline fn drawTitleScreen(hero: wrd.HeroClass, seed: u16, menu_idx: u8) void {
    _ = hal.stream_text(0, 24, .title);
    const visuals = heroVisuals(hero);

    hal.stream_sprite(2, 1, visuals.sprite, menu_idx == 0);
    hal.stream_char(2, 18, '<');
    const end_h = hal.stream_text_inv(2, 24, visuals.name, menu_idx == 0);
    var pad = end_h;
    while (pad < 78) : (pad += 6) hal.stream_char(2, pad, ' ');
    hal.stream_char(2, 80, '>');

    const end_d = hal.stream_text(3, 18, visuals.description);
    var dpad = end_d;
    while (dpad < 120) : (dpad += 6) hal.stream_char(3, dpad, ' ');

    const end_s = hal.stream_text_inv(5, 18, .seed_lbl, menu_idx == 1);
    hal.stream_char(5, end_s + 2, '<');
    hal.stream_hex(5, end_s + 8, seed);
    hal.stream_char(5, end_s + 32, '>');

    _ = hal.stream_text_inv(7, 18, .start_btn, menu_idx == 2);
    const end_r = hal.stream_text(7, 74, .ram_lbl);
    hal.stream_num(7, end_r, hal.used_sram(), 3);
}


// Draw one inventory row. Both complete screen draws and selection-only
// updates use this path so changing focus does not resend every line over I2C.
fn drawItemRow(
    w: *const wrd.World,
    slot: wrd.ItemSlot,
    row: u8,
    selected: bool,
    count_x: u8,
    number_x: u8,
    show_upgrade: bool,
    show_empty_vial_count: bool,
) void {
    hal.stream_sprite(row, 1, wrd.World.itemSprite(slot.kind), selected);
    _ = hal.stream_text_inv(row, 20, w.itemNameId(slot.kind), selected);

    if (show_upgrade and slot.upgrade > 0) {
        hal.stream_char(row, 76, '+');
        hal.stream_num(row, 82, slot.upgrade, 1);
    }

    const show_count = if (show_empty_vial_count)
        slot.kind == .dew_vial or (slot.kind != .none and slot.count > 0)
    else
        slot.count > 1;
    if (show_count) {
        hal.stream_char(row, count_x, 'X');
        hal.stream_num(row, number_x, slot.count, 2);
    }
}

noinline fn drawItemRows(
    w: *const wrd.World,
    slots: []const wrd.ItemSlot,
    menu_idx: u8,
    count_x: u8,
    number_x: u8,
    show_upgrade: bool,
    show_empty_vial_count: bool,
) bool {
    var any = false;
    for (slots, 0..) |slot, i| {
        if (slot.kind != .none) any = true;
        drawItemRow(
            w,
            slot,
            @intCast(i + 1),
            menu_idx == @as(u8, @intCast(i)),
            count_x,
            number_x,
            show_upgrade,
            show_empty_vial_count,
        );
    }
    return any;
}

// Only the old and new focused rows need redrawing when selection moves.
noinline fn redrawItemSelection(
    w: *const wrd.World,
    slots: []const wrd.ItemSlot,
    previous: u8,
    current: u8,
    count_x: u8,
    number_x: u8,
    show_upgrade: bool,
    show_empty_vial_count: bool,
) void {
    const previous_index: usize = @intCast(previous);
    const current_index: usize = @intCast(current);
    if (previous_index < slots.len) {
        drawItemRow(w, slots[previous_index], @intCast(previous_index + 1), current == previous, count_x, number_x, show_upgrade, show_empty_vial_count);
    }
    if (current_index < slots.len and current != previous) {
        drawItemRow(w, slots[current_index], @intCast(current_index + 1), true, count_x, number_x, show_upgrade, show_empty_vial_count);
    }
}

noinline fn drawBagScreen(w: *const wrd.World, menu_idx: u8) void {
    _ = hal.stream_text(0, 4, .bag_title);
    hal.stream_sprite(0, 4, wrd.World.itemSprite(w.weapon.kind), false);
    hal.stream_sprite(0, 6, wrd.World.itemSprite(w.armor.kind), false);
    if (w.has_seal) hal.stream_sprite(0, 8, .seal, false);
    hal.stream_sprite(0, 10, wrd.World.itemSprite(w.ring.kind), false);
    _ = hal.stream_text_inv(0, 96, .back_btn, menu_idx == 6);

    _ = drawItemRows(w, &w.bag, menu_idx, 94, 100, true, true);

    const p1 = hal.stream_text(7, 2, .lv_lbl);
    hal.stream_num(7, p1, w.lvl, 2);
    const p2 = hal.stream_text(7, 36, .food_lbl);
    hal.stream_num(7, p2, w.hunger, 3);
    const p3 = hal.stream_text(7, 76, .gold_lbl);
    hal.stream_num(7, p3, w.gold, 3);
}

fn redrawBagSelection(w: *const wrd.World, previous: u8, current: u8) void {
    redrawItemSelection(w, &w.bag, previous, current, 94, 100, true, true);
    if (previous == 6 or current == 6) {
        _ = hal.stream_text_inv(0, 96, .back_btn, current == 6);
    }
}

noinline fn openBagScreen(nav: *hal.NavState, w: *const wrd.World, menu_idx: u8) void {
    // Do not carry a held direction from gameplay into the inventory list.
    nav.hold_ticks = 0x80;
    hal.clear_screen();
    drawBagScreen(w, menu_idx);
}

noinline fn drawItemMenu(w: *const wrd.World, slot_idx: usize, menu_idx: u8) void {
    const slot = w.bag[slot_idx];
    hal.stream_sprite(1, 2, wrd.World.itemSprite(slot.kind), false);
    _ = hal.stream_text(1, 28, w.itemNameId(slot.kind));

    _ = hal.stream_text_inv(3, 28, .use_btn, menu_idx == 0);
    _ = hal.stream_text_inv(4, 28, .throw_btn, menu_idx == 1);
    _ = hal.stream_text_inv(5, 28, .qs1_btn, menu_idx == 2);
    _ = hal.stream_text_inv(6, 28, .qs2_btn, menu_idx == 3);
    _ = hal.stream_text_inv(7, 28, .drop_btn, menu_idx == 4);
}

noinline fn drawGhostScreen(w: *const wrd.World, menu_idx: u8) void {
    hal.stream_sprite(0, 1, .sad_ghost, false);
    _ = hal.stream_text(0, 20, .ghost_title);

    if (!w.hasRose()) {
        _ = hal.stream_text(2, 8, .ghost_ask1);
        _ = hal.stream_text(3, 8, .ghost_ask2);
        _ = hal.stream_text_inv(6, 42, .close_btn, true);
    } else {
        _ = hal.stream_text(2, 8, .ghost_thx1);
        _ = hal.stream_text(3, 8, .ghost_thx2);
        _ = hal.stream_text_inv(5, 24, .ghost_wep, menu_idx == 0);
        _ = hal.stream_text_inv(6, 24, .ghost_arm, menu_idx == 1);
    }
}

noinline fn drawShopScreen(w: *const wrd.World, menu_idx: u8) void {
    _ = hal.stream_text(0, 4, .shop_title);
    const gold_end = hal.stream_text(0, 70, .shop_gold);
    hal.stream_num(0, gold_end, w.gold, 3);

    var i: usize = 0;
    while (i < wrd.SHOP_SIZE) : (i += 1) {
        const row: u8 = @intCast(i + 1);
        const stock = w.shop_stock[i];
        const kind = wrd.World.shopItemKind(stock);
        const for_sale = w.shopIsForSale(i);
        const selected = menu_idx == @as(u8, @intCast(i));
        hal.stream_sprite(row, 1, wrd.World.itemSprite(kind), selected and for_sale);
        _ = hal.stream_text_inv(row, 20, w.itemNameId(kind), selected and for_sale);
        if (!for_sale) {
            _ = hal.stream_text(row, 98, .shop_sold);
        } else {
            hal.stream_num(row, 106, wrd.World.shopPrice(stock, w.floor), 3);
        }
    }

    if (w.shop_notice == 1) {
        _ = hal.stream_text(6, 4, .shop_no_gold);
    } else if (w.shop_notice == 2) {
        _ = hal.stream_text(6, 4, .shop_no_space);
    }
    _ = hal.stream_text_inv(7, 92, .shop_close, menu_idx == @as(u8, @intCast(wrd.SHOP_SIZE)));
}

noinline fn drawWandmakerScreen(w: *const wrd.World, menu_idx: u8) void {
    hal.stream_sprite(0, 1, .wandmaker, false);
    _ = hal.stream_text(0, 20, .wand_title);
    if (w.wand_reward_claimed) {
        _ = hal.stream_text(3, 8, .wand_done);
        _ = hal.stream_text_inv(6, 42, .shop_close, true);
        return;
    }
    if (!w.hasCorpseDust()) {
        _ = hal.stream_text(2, 8, .wand_intro);
        _ = hal.stream_text(3, 8, .wand_search);
        _ = hal.stream_text_inv(6, 42, .shop_close, true);
        return;
    }

    _ = hal.stream_text(2, 8, .wand_choose);
    _ = hal.stream_text_inv(4, 24, .it_wnd_msl, menu_idx == 0);
    _ = hal.stream_text(4, 84, .wand_plus);
    _ = hal.stream_text_inv(5, 24, .it_wnd_grs, menu_idx == 1);
    _ = hal.stream_text(5, 84, .wand_plus);
    _ = hal.stream_text_inv(6, 42, .shop_close, menu_idx == 2);
    if (w.wand_notice != 0) _ = hal.stream_text(7, 8, .wand_full);
}

noinline fn drawContainerScreen(w: *const wrd.World, menu_idx: u8) void {
    _ = hal.stream_text(0, 4, .container_title);
    hal.stream_sprite(0, 76, wrd.World.itemSprite(w.container_kind), false);
    const any = drawItemRows(w, &w.container_items, menu_idx, 90, 98, false, false);
    if (!any) _ = hal.stream_text(4, 32, .container_empty);
    _ = hal.stream_text(7, 4, .container_take);
    _ = hal.stream_text_inv(7, 96, .shop_close, menu_idx == @as(u8, @intCast(wrd.INV_SIZE)));
}

fn redrawContainerSelection(w: *const wrd.World, previous: u8, current: u8) void {
    redrawItemSelection(w, &w.container_items, previous, current, 90, 98, false, false);
    if (previous == @as(u8, @intCast(wrd.INV_SIZE)) or current == @as(u8, @intCast(wrd.INV_SIZE))) {
        _ = hal.stream_text_inv(7, 96, .shop_close, current == @as(u8, @intCast(wrd.INV_SIZE)));
    }
}

fn openPendingDialog(w: *wrd.World, mode: *UiMode, menu_idx: *u8) bool {
    if (w.ghost_dialog) {
        menu_idx.* = 0;
        mode.* = .ghost_dialog;
        hal.clear_screen();
        drawGhostScreen(w, menu_idx.*);
        return true;
    }
    if (w.shop_dialog) {
        menu_idx.* = 0;
        mode.* = .shop;
        w.shop_notice = 0;
        hal.clear_screen();
        drawShopScreen(w, menu_idx.*);
        return true;
    }
    if (w.wand_dialog) {
        menu_idx.* = 0;
        mode.* = .wandmaker;
        w.wand_notice = 0;
        hal.clear_screen();
        drawWandmakerScreen(w, menu_idx.*);
        return true;
    }
    return false;
}

// Reuse the same dialog, end-screen, LED, and redraw path after every world action.
fn refreshAfterWorldTurn(w: *wrd.World, mode: *UiMode, menu_idx: *u8, foc: PlayFocus, inspecting: bool) void {
    updateLeds(w);
    if (openPendingDialog(w, mode, menu_idx)) return;
    if (w.game_over or w.victory) {
        mode.* = .end_screen;
        drawEndScreen(w.victory);
    } else {
        drawFullGame(w, foc, inspecting);
    }
}

// Menu indices wrap in both directions, including each screen's final button.
fn cycleMenu(index: *u8, dy: i8, last_index: u8) void {
    if (dy < 0) {
        index.* = if (index.* == 0) last_index else index.* - 1;
    } else if (dy > 0) {
        index.* = if (index.* >= last_index) 0 else index.* + 1;
    }
}

noinline fn drawInspectScreen(w: *const wrd.World, wx: i8, wy: i8) void {
    _ = hal.stream_text(0, 4, .inspect_title);
    _ = hal.stream_text_inv(0, 92, .close_btn, true);

    if (wx == w.px and wy == w.py) {
        const visuals = heroVisuals(w.hero);
        hal.stream_sprite(2, 1, visuals.sprite, false);
        _ = hal.stream_text(2, 20, visuals.name);
        const p_hp = hal.stream_text(4, 8, .hp_lbl);
        hal.stream_num(4, p_hp, w.hp, 2);
        hal.stream_char(4, p_hp + 12, '/');
        hal.stream_num(4, p_hp + 18, w.max_hp, 2);
        _ = hal.stream_text(5, 8, visuals.description);
        return;
    }

    if (w.enemies.enemyAt(wx, wy)) |idx| {
        const e = w.enemies.list[idx];
        hal.stream_sprite(2, 1, mob.EnemyPool.spriteOf(e.kind), false);
        const text_ids = enemyTextIds(e.kind);
        _ = hal.stream_text(2, 20, text_ids.title);
        const p_hp = hal.stream_text(4, 8, .hp_lbl);
        hal.stream_num(4, p_hp, e.hp, 2);
        hal.stream_char(4, p_hp + 12, '/');
        hal.stream_num(4, p_hp + 18, e.max_hp, 2);
        _ = hal.stream_text(5, 8, text_ids.description);
        return;
    }

    if (w.plant_kind != .none and wx == @as(i8, w.plant_x) and wy == @as(i8, w.plant_y)) {
        hal.stream_sprite(2, 1, .plant_sprout, false);
        _ = hal.stream_text(2, 20, .t_plant);
        _ = hal.stream_text(4, 8, .d_plant);
        return;
    }

    const sp = gen.tileAt(w.floor, wx, wy, w.seed, &w.floor_state);
    hal.stream_sprite(2, 1, sp, false);
    const t_id: gfx.TextId = switch (sp) {
        .wall => .t_wall,
        .floor => .t_floor,
        .door_closed => .t_door_c,
        .door_open => .t_door_o,
        .door_locked => .t_door_l,
        .stairs_down => .t_st_dn,
        .stairs_up => .t_st_up,
        .grass_high => .t_grass_h,
        .grass_trampled => .t_grass_t,
        .water => .t_water,
        .chest => .t_chest,
        .alchemy_pot => .t_pot,
        .trap_fire, .trap_poison => .t_trap,
        .key => .t_key,
        .rose => .t_rose,
        .gold => .t_gold,
        else => .t_floor,
    };
    const d_id: gfx.TextId = switch (sp) {
        .wall => .d_wall,
        .door_closed, .door_open => .d_door_c,
        .door_locked => .d_door_l,
        .grass_high => .d_grass_h,
        .water => .d_water,
        .chest => .d_chest,
        .alchemy_pot => .d_pot,
        .trap_fire, .trap_poison => .d_trap,
        else => .t_floor,
    };
    _ = hal.stream_text(2, 20, t_id);
    _ = hal.stream_text(4, 8, d_id);
}


fn hudBtnToGridX(btn: u8) u8 {
    return switch (btn) {
        0 => 5,
        1 => 7,
        2 => 9,
        else => 11,
    };
}

fn gridXToHudBtn(gx: u8) u8 {
    if (gx <= 6) return 0;
    if (gx <= 8) return 1;
    if (gx <= 10) return 2;
    return 3;
}

const StartConfig = struct {
    hero: wrd.HeroClass,
    seed: u16,
    nav: hal.NavState,
};

// Keep the title menu in a small stack frame. It returns before initRunState
// and first-floor generation so the large gameplay dispatcher is absent then.
noinline fn runTitleMenu(initial_hero: wrd.HeroClass, initial_seed: u16) StartConfig {
    var nav: hal.NavState = .{};
    var chosen_hero = initial_hero;
    var seed = initial_seed;
    var menu_idx: u8 = 0;

    hal.clear_screen();
    drawTitleScreen(chosen_hero, seed, menu_idx);

    while (true) {
        const ev = hal.poll_nav(&nav);

        if (ev.dy != 0) {
            cycleMenu(&menu_idx, ev.dy, 2);
            drawTitleScreen(chosen_hero, seed, menu_idx);
        }
        if (ev.dx != 0) {
            if (menu_idx == 0) {
                const cur_h = @intFromEnum(chosen_hero);
                const next_h: u8 = if (ev.dx < 0)
                    (if (cur_h == 0) 3 else cur_h - 1)
                else
                    (if (cur_h >= 3) 0 else cur_h + 1);
                chosen_hero = @enumFromInt(next_h);
                drawTitleScreen(chosen_hero, seed, menu_idx);
            } else if (menu_idx == 1) {
                if (ev.dx < 0) seed -%= 1 else seed +%= 1;
                drawTitleScreen(chosen_hero, seed, menu_idx);
            }
        }
        if (ev.click) {
            if (menu_idx == 0) {
                const next_h: u8 = (@intFromEnum(chosen_hero) + 1) & 3;
                chosen_hero = @enumFromInt(next_h);
                drawTitleScreen(chosen_hero, seed, menu_idx);
            } else if (menu_idx == 1) {
                seed +%= 1;
                drawTitleScreen(chosen_hero, seed, menu_idx);
            } else {
                return .{ .hero = chosen_hero, .seed = seed, .nav = nav };
            }
        }

        hal.delay_ms(25);
    }
}

// Game and dialog screens have their own frame, entered only after startup.
noinline fn runGame(initial_nav: hal.NavState) void {
    var nav = initial_nav;
    var mode: UiMode = .play;
    var menu_idx: u8 = 0;
    var selected_slot: usize = 0;
    var foc: PlayFocus = .{};
    var inspecting: bool = false;
    var insp_x: i8 = 3;
    var insp_y: i8 = 3;

    updateLeds(&world);
    redrawPlay(&world, foc, inspecting);

    while (true) {
        const ev = hal.poll_nav(&nav);

        if (mode == .play and (world.blast_timer > 0 or world.skeleton_blast_timer > 0)) {
            if (world.blast_timer > 0) world.blast_timer -= 1;
            if (world.skeleton_blast_timer > 0) world.skeleton_blast_timer -= 1;
            drawFullGame(&world, foc, inspecting);
            hal.delay_ms(140);
            continue;
        }

        if (mode == .play and world.auto_walking) {
            if (ev.click or ev.dx != 0 or ev.dy != 0) {
                world.auto_walking = false;
            } else {
                _ = world.stepAutoWalk();
                refreshAfterWorldTurn(&world, &mode, &menu_idx, foc, inspecting);
                hal.delay_ms(110);
                continue;
            }
        }

        switch (mode) {
            .title => return,

            .play => {
                if (ev.dx != 0 or ev.dy != 0) {
                    if (foc.gy < 7) {
                        if (ev.dx < 0 and foc.gx > 0) foc.gx -= 1;
                        if (ev.dx > 0 and foc.gx < 15) foc.gx += 1;
                        if (ev.dy < 0 and foc.gy > 0) foc.gy -= 1;
                        if (ev.dy > 0) {
                            if (foc.gy < 6) {
                                foc.gy += 1;
                            } else if (!world.aiming and !inspecting) {
                                foc.gy = 7;
                                foc.hud_btn = gridXToHudBtn(foc.gx);
                            }
                        }
                    } else {
                        if (ev.dx < 0 and foc.hud_btn > 0) foc.hud_btn -= 1;
                        if (ev.dx > 0 and foc.hud_btn < 3) foc.hud_btn += 1;
                        if (ev.dy < 0) {
                            foc.gy = 6;
                            foc.gx = hudBtnToGridX(foc.hud_btn);
                        }
                    }

                    if (world.aiming) {
                        world.aim_x = world.px - 8 + @as(i8, @intCast(foc.gx));
                        world.aim_y = world.py - 3 + @as(i8, @intCast(foc.gy));
                    } else if (inspecting) {
                        insp_x = world.px - 8 + @as(i8, @intCast(foc.gx));
                        insp_y = world.py - 3 + @as(i8, @intCast(foc.gy));
                        world.aim_x = insp_x;
                        world.aim_y = insp_y;
                    }

                    drawFullGame(&world, foc, inspecting);
                }


                if (ev.click) {
                    if (inspecting) {
                        insp_x = world.px - 8 + @as(i8, @intCast(foc.gx));
                        insp_y = world.py - 3 + @as(i8, @intCast(foc.gy));
                        inspecting = false;
                        if (insp_x == world.px and insp_y == world.py) {
                            world.searchAround();
                            updateLeds(&world);
                            drawFullGame(&world, foc, inspecting);
                        } else {
                            mode = .inspect_view;
                            hal.clear_screen();
                            drawInspectScreen(&world, insp_x, insp_y);
                        }
                    } else if (world.aiming) {
                        const tx: i8 = world.px - 8 + @as(i8, @intCast(foc.gx));
                        const ty: i8 = world.py - 3 + @as(i8, @intCast(foc.gy));
                        world.fireAtTarget(tx, ty);
                        foc = .{ .gx = 8, .gy = 3, .hud_btn = 0 };
                        refreshAfterWorldTurn(&world, &mode, &menu_idx, foc, inspecting);
                    } else if (foc.gy < 7) {
                        const wx: i8 = world.px - 8 + @as(i8, @intCast(foc.gx));
                        const wy: i8 = world.py - 3 + @as(i8, @intCast(foc.gy));
                        const dx = wx - world.px;
                        const dy = wy - world.py;

                        if (@abs(dx) <= 1 and @abs(dy) <= 1) {
                            _ = world.stepTurn(dx, dy, dx == 0 and dy == 0);
                            foc.gx = 8;
                            foc.gy = 3;
                        } else {
                            world.startAutoWalk(wx, wy);
                            foc.gx = 8;
                            foc.gy = 3;
                        }

                        refreshAfterWorldTurn(&world, &mode, &menu_idx, foc, inspecting);
                    } else {
                        if (foc.hud_btn == 0) {
                            inspecting = true;
                            foc.gx = 8;
                            foc.gy = 3;
                            insp_x = world.px;
                            insp_y = world.py;
                            world.aim_x = insp_x;
                            world.aim_y = insp_y;
                            drawFullGame(&world, foc, inspecting);
                        } else if (foc.hud_btn == 1 or foc.hud_btn == 2) {
                            const which: u8 = if (foc.hud_btn == 1) 1 else 2;
                            world.triggerQuickSlot(which);
                            foc.gx = 8;
                            foc.gy = 3;
                            updateLeds(&world);
                            drawFullGame(&world, foc, inspecting);
                        } else {
                            menu_idx = 0;
                            mode = .bag;
                            openBagScreen(&nav, &world, menu_idx);
                        }
                    }
                }
            },

            .ghost_dialog => {
                if (world.hasRose() and ev.dy != 0) {
                    menu_idx = if (menu_idx == 0) 1 else 0;
                    drawGhostScreen(&world, menu_idx);
                }
                if (ev.click) {
                    if (world.hasRose()) {
                        world.claimGhostReward(menu_idx);
                    } else {
                        world.ghost_dialog = false;
                    }
                    mode = .play;
                    updateLeds(&world);
                    redrawPlay(&world, foc, inspecting);
                }
            },

            .shop => {
                if (ev.dy != 0) {
                    cycleMenu(&menu_idx, ev.dy, @intCast(wrd.SHOP_SIZE));
                    drawShopScreen(&world, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx < @as(u8, @intCast(wrd.SHOP_SIZE))) {
                        _ = world.buyShopItem(@intCast(menu_idx));
                        drawShopScreen(&world, menu_idx);
                    } else {
                        world.shop_dialog = false;
                        mode = .play;
                        redrawPlay(&world, foc, inspecting);
                    }
                }
            },

            .wandmaker => {
                if (ev.dy != 0) {
                    cycleMenu(&menu_idx, ev.dy, 2);
                    drawWandmakerScreen(&world, menu_idx);
                }
                if (ev.click) {
                    if (world.hasCorpseDust() and menu_idx < 2) {
                        if (world.claimWandReward(menu_idx)) {
                            mode = .play;
                            updateLeds(&world);
                            redrawPlay(&world, foc, inspecting);
                        } else {
                            drawWandmakerScreen(&world, menu_idx);
                        }
                    } else {
                        world.wand_dialog = false;
                        mode = .play;
                        redrawPlay(&world, foc, inspecting);
                    }
                }
            },

            .container => {
                if (ev.dy != 0) {
                    const previous = menu_idx;
                    cycleMenu(&menu_idx, ev.dy, @intCast(wrd.INV_SIZE));
                    redrawContainerSelection(&world, previous, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx == @as(u8, @intCast(wrd.INV_SIZE))) {
                        mode = .bag;
                        menu_idx = @intCast(selected_slot);
                        openBagScreen(&nav, &world, menu_idx);
                    } else {
                        _ = world.takeContainerItem(@intCast(menu_idx));
                        drawContainerScreen(&world, menu_idx);
                    }
                }
            },

            .inspect_view => {
                if (ev.click) {
                    mode = .play;
                    redrawPlay(&world, foc, inspecting);
                }
            },

            .bag => {
                if (ev.dy != 0) {
                    const previous = menu_idx;
                    cycleMenu(&menu_idx, ev.dy, @intCast(wrd.INV_SIZE));
                    redrawBagSelection(&world, previous, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx == 6) {
                        mode = .play;
                        redrawPlay(&world, foc, inspecting);
                    } else if (world.bag[menu_idx].kind != .none) {
                        selected_slot = menu_idx;
                        if (wrd.World.isBagItem(world.bag[menu_idx].kind)) {
                            menu_idx = 0;
                            mode = .container;
                            nav.hold_ticks = 0x80;
                            hal.clear_screen();
                            drawContainerScreen(&world, menu_idx);
                        } else {
                            menu_idx = 0;
                            mode = .item_menu;
                            nav.hold_ticks = 0x80;
                            hal.clear_screen();
                            drawItemMenu(&world, selected_slot, menu_idx);
                        }
                    }
                }
            },

            .item_menu => {
                if (ev.dy != 0) {
                    cycleMenu(&menu_idx, ev.dy, 4);
                    drawItemMenu(&world, selected_slot, menu_idx);
                }
                if (ev.dx < 0) {
                    menu_idx = @intCast(selected_slot);
                    mode = .bag;
                    openBagScreen(&nav, &world, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx <= 1) {
                        world.useBagItem(selected_slot, menu_idx);
                        foc = .{ .gx = 8, .gy = 3, .hud_btn = 0 };
                        mode = .play;
                        updateLeds(&world);
                        redrawPlay(&world, foc, inspecting);
                    } else if (menu_idx == 2 or menu_idx == 3) {
                        world.setQuickSlot(if (menu_idx == 2) 1 else 2, selected_slot);
                        menu_idx = @intCast(selected_slot);
                        mode = .bag;
                        openBagScreen(&nav, &world, menu_idx);
                    } else {
                        world.useBagItem(selected_slot, 2);
                        menu_idx = 0;
                        mode = .bag;
                        openBagScreen(&nav, &world, menu_idx);
                    }
                }
            },

            .end_screen => {
                if (ev.click) {
                    hal.set_leds(false, false, false, false);
                    return;
                }
            },
        }

        hal.delay_ms(25);
    }
}



pub export fn main() noreturn {
    hal.init();

    var chosen_hero: wrd.HeroClass = .warrior;
    var seed: u16 = 0x1337;

    while (true) {
        const start = runTitleMenu(chosen_hero, seed);
        chosen_hero = start.hero;
        seed = start.seed;

        // The title-menu frame has returned. Keep run initialization, floor
        // preparation, and enemy spawning in separate call frames.
        hal.set_leds(false, false, false, true);
        world.initRunState(chosen_hero, seed);
        world.prepareFloor(1, false);
        world.spawnCurrentFloor();
        hal.set_leds(false, false, false, false);

        runGame(start.nav);
        chosen_hero = world.hero;
    }
}
