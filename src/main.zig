// src/main.zig — Главный цикл порта Pixel Dungeon (4 класса, золото, Quickslots 1/2, поиск 3x3/5x5, квест Призрака)

const hal = @import("hal.zig");
const gfx = @import("graphics.zig");
const gen = @import("gen.zig");
const mob = @import("enemies.zig");
const wrd = @import("world.zig");

var world: wrd.World = .{};

const UiMode = enum(u8) {
    title = 0,
    play,
    bag,
    item_menu,
    inspect_view,
    ghost_dialog,
    end_screen,
};

const PlayFocus = struct {
    gx: u8 = 8,
    gy: u8 = 3,
    hud_btn: u8 = 0,
};

fn telegraphEdgeMask(w: *const wrd.World, wx: i16, wy: i16) u8 {
    const act = w.enemies.telegraph.active;
    if (act != 1 and act != 2) return 0;
    const rad: i16 = if (act == 1) 1 else 2;
    const cx: i16 = w.enemies.telegraph.cx;
    const cy: i16 = w.enemies.telegraph.cy;
    const dx = wx - cx;
    const dy = wy - cy;
    if (@abs(dx) > rad or @abs(dy) > rad) return 0;

    var mask: u8 = 0;
    if (dx == -rad) mask |= 1;
    if (dx == rad) mask |= 2;
    if (dy == -rad) mask |= 4;
    if (dy == rad) mask |= 8;
    return mask;
}

fn screenCellSprite(w: *const wrd.World, gx: u8, gy: u8, inspecting: bool) gfx.Sprite {
    const wx: i16 = w.px - 8 + @as(i16, gx);
    const wy: i16 = w.py - 3 + @as(i16, gy);

    if (w.enemies.telegraph.active == 3) {
        const dx = @abs(wx - @as(i16, w.enemies.telegraph.cx));
        const dy = @abs(wy - @as(i16, w.enemies.telegraph.cy));
        if (dx <= 2 and dy <= 2) return .blast;
    }

    if (w.blast_timer > 0 and wx == w.aim_x and wy == w.aim_y) {
        return .blast;
    }

    if ((w.aiming or inspecting) and wx == w.aim_x and wy == w.aim_y) {
        return .aim_cross;
    }

    if (gx == 8 and gy == 3) {
        return switch (w.hero) {
            .warrior => .warrior,
            .mage => .mage,
            .rogue => .rogue,
            .huntress => .huntress,
        };
    }

    if (w.enemies.enemyAt(wx, wy)) |idx| {
        const e = w.enemies.list[idx];
        if (e.isFrozen()) return .frost_cloud;
        return mob.EnemyPool.spriteOf(e.kind);
    }

    if (w.gas_turns > 0 and @abs(wx - @as(i16, w.gas_x)) <= 1 and @abs(wy - @as(i16, w.gas_y)) <= 1) {
        return .gas_cloud;
    }

    if (w.plant_kind != .none and wx == @as(i16, w.plant_x) and wy == @as(i16, w.plant_y)) {
        return .plant_sprout;
    }

    return gen.tileAt(w.floor, wx, wy, w.seed, &w.floor_state);
}

fn drawCell(w: *const wrd.World, gx: u8, gy: u8, foc: PlayFocus, inspecting: bool) void {
    const wx: i16 = w.px - 8 + @as(i16, gx);
    const wy: i16 = w.py - 3 + @as(i16, gy);
    const is_foc = (foc.gy == gy and foc.gx == gx);
    const edge = telegraphEdgeMask(w, wx, wy);
    hal.stream_sprite_ex(gy, gx, screenCellSprite(w, gx, gy, inspecting), is_foc, edge);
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
    var gy: u8 = 0;
    while (gy < 7) : (gy += 1) {
        var gx: u8 = 0;
        while (gx < 16) : (gx += 1) {
            drawCell(w, gx, gy, foc, inspecting);
        }
    }
    drawHud(w, foc, inspecting);
}

fn updateLeds(w: *const wrd.World) void {
    const low_hp = (w.hp <= 6);
    const hungry_or_acid = (w.hunger == 0 or w.caustic > 0);
    const shield_or_stealth = (w.seal_shield > 0 or w.isHeroHidden() or w.pure_turns > 0 or w.sun_regen > 0);
    const boss_charge = (w.enemies.telegraph.active == 1 or w.enemies.telegraph.active == 2);
    hal.set_leds(low_hp, hungry_or_acid, shield_or_stealth, boss_charge);
}

fn drawEndScreen(victory: bool) void {
    hal.clear_screen();
    _ = hal.stream_text(3, 18, if (victory) .win_msg else .lose_msg);
    _ = hal.stream_text_inv(5, 42, .restart_btn, true);
}

fn drawTitleScreen(hero: wrd.HeroClass, seed: u16, menu_idx: u8) void {
    _ = hal.stream_text(0, 24, .title);

    const h_sp: gfx.Sprite = switch (hero) {
        .warrior => .warrior,
        .mage => .mage,
        .rogue => .rogue,
        .huntress => .huntress,
    };
    const h_id: gfx.TextId = switch (hero) {
        .warrior => .warrior,
        .mage => .mage,
        .rogue => .rogue,
        .huntress => .huntress,
    };
    const d_id: gfx.TextId = switch (hero) {
        .warrior => .desc_warrior,
        .mage => .desc_mage,
        .rogue => .desc_rogue,
        .huntress => .desc_huntress,
    };

    hal.stream_sprite(2, 1, h_sp, menu_idx == 0);
    hal.stream_char(2, 18, '<');
    const end_h = hal.stream_text_inv(2, 24, h_id, menu_idx == 0);
    var pad = end_h;
    while (pad < 78) : (pad += 6) hal.stream_char(2, pad, ' ');
    hal.stream_char(2, 80, '>');

    const end_d = hal.stream_text(3, 18, d_id);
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


fn drawBagScreen(w: *const wrd.World, menu_idx: u8) void {
    _ = hal.stream_text(0, 4, .bag_title);
    hal.stream_sprite(0, 4, wrd.World.itemSprite(w.weapon.kind), false);
    hal.stream_sprite(0, 6, wrd.World.itemSprite(w.armor.kind), false);
    if (w.has_seal) hal.stream_sprite(0, 8, .seal, false);
    hal.stream_sprite(0, 10, wrd.World.itemSprite(w.ring.kind), false);
    _ = hal.stream_text_inv(0, 96, .back_btn, menu_idx == 6);

    var i: usize = 0;
    while (i < wrd.INV_SIZE) : (i += 1) {
        const page: u8 = @intCast(1 + i);
        const sel = (menu_idx == i);
        const slot = w.bag[i];
        hal.stream_sprite(page, 1, wrd.World.itemSprite(slot.kind), sel);
        _ = hal.stream_text_inv(page, 20, w.itemNameId(slot.kind), sel);
        if (slot.kind == .dew_vial) {
            hal.stream_char(page, 82, 'X');
            hal.stream_num(page, 88, slot.count, 2);
        } else if (slot.kind != .none and slot.count > 0) {
            hal.stream_char(page, 82, 'X');
            hal.stream_num(page, 88, slot.count, 2);
        }
    }

    const p1 = hal.stream_text(7, 2, .lv_lbl);
    hal.stream_num(7, p1, w.lvl, 2);
    const p2 = hal.stream_text(7, 36, .food_lbl);
    hal.stream_num(7, p2, w.hunger, 3);
    const p3 = hal.stream_text(7, 76, .gold_lbl);
    hal.stream_num(7, p3, w.gold, 3);
}

fn drawItemMenu(w: *const wrd.World, slot_idx: usize, menu_idx: u8) void {
    const slot = w.bag[slot_idx];
    hal.stream_sprite(1, 2, wrd.World.itemSprite(slot.kind), false);
    _ = hal.stream_text(1, 28, w.itemNameId(slot.kind));

    _ = hal.stream_text_inv(3, 28, .use_btn, menu_idx == 0);
    _ = hal.stream_text_inv(4, 28, .throw_btn, menu_idx == 1);
    _ = hal.stream_text_inv(5, 28, .qs1_btn, menu_idx == 2);
    _ = hal.stream_text_inv(6, 28, .qs2_btn, menu_idx == 3);
    _ = hal.stream_text_inv(7, 28, .drop_btn, menu_idx == 4);
}

fn drawGhostScreen(w: *const wrd.World, menu_idx: u8) void {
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

fn drawInspectScreen(w: *const wrd.World, wx: i16, wy: i16) void {
    _ = hal.stream_text(0, 4, .inspect_title);
    _ = hal.stream_text_inv(0, 92, .close_btn, true);

    if (wx == w.px and wy == w.py) {
        const h_sp: gfx.Sprite = switch (w.hero) {
            .warrior => .warrior,
            .mage => .mage,
            .rogue => .rogue,
            .huntress => .huntress,
        };
        const h_id: gfx.TextId = switch (w.hero) {
            .warrior => .warrior,
            .mage => .mage,
            .rogue => .rogue,
            .huntress => .huntress,
        };
        const d_id: gfx.TextId = switch (w.hero) {
            .warrior => .desc_warrior,
            .mage => .desc_mage,
            .rogue => .desc_rogue,
            .huntress => .desc_huntress,
        };
        hal.stream_sprite(2, 1, h_sp, false);
        _ = hal.stream_text(2, 20, h_id);
        const p_hp = hal.stream_text(4, 8, .hp_lbl);
        hal.stream_num(4, p_hp, w.hp, 2);
        hal.stream_char(4, p_hp + 12, '/');
        hal.stream_num(4, p_hp + 18, w.max_hp, 2);
        _ = hal.stream_text(5, 8, d_id);
        return;
    }

    if (w.enemies.enemyAt(wx, wy)) |idx| {
        const e = w.enemies.list[idx];
        hal.stream_sprite(2, 1, mob.EnemyPool.spriteOf(e.kind), false);
        const title_id: gfx.TextId = switch (e.kind) {
            .rat => .mob_rat,
            .gnoll => .mob_gnoll,
            .crab => .mob_crab,
            .fly => .mob_fly,
            .slime => .mob_slime,
            .rat_king => .mob_king,
            .sad_ghost => .mob_ghost,
            .goo => .mob_goo,
            .none => .it_empty,
        };
        const desc_id: gfx.TextId = switch (e.kind) {
            .rat => .d_rat,
            .gnoll => .d_gnoll,
            .crab => .d_crab,
            .fly => .d_fly,
            .slime => .d_slime,
            .rat_king => .d_king,
            .sad_ghost => .d_ghost,
            .goo => .d_goo,
            .none => .it_empty,
        };
        _ = hal.stream_text(2, 20, title_id);
        const p_hp = hal.stream_text(4, 8, .hp_lbl);
        hal.stream_num(4, p_hp, e.hp, 2);
        hal.stream_char(4, p_hp + 12, '/');
        hal.stream_num(4, p_hp + 18, e.max_hp, 2);
        _ = hal.stream_text(5, 8, desc_id);
        return;
    }

    if (w.plant_kind != .none and wx == @as(i16, w.plant_x) and wy == @as(i16, w.plant_y)) {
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

pub export fn main() noreturn {
    hal.init();
    hal.clear_screen();

    var nav: hal.NavState = .{};
    var mode: UiMode = .title;
    var chosen_hero: wrd.HeroClass = .warrior;
    var seed: u16 = 0x1337;
    var menu_idx: u8 = 0;
    var selected_slot: usize = 0;

    var foc: PlayFocus = .{};
    var inspecting: bool = false;
    var insp_x: i16 = 3;
    var insp_y: i16 = 3;

    drawTitleScreen(chosen_hero, seed, menu_idx);

    while (true) {
        const ev = hal.poll_nav(&nav);

        if (mode == .play and world.blast_timer > 0) {
            world.blast_timer -= 1;
            drawFullGame(&world, foc, inspecting);
            hal.delay_ms(140);
            continue;
        }

        if (mode == .play and world.auto_walking) {
            if (ev.click or ev.dx != 0 or ev.dy != 0) {
                world.auto_walking = false;
            } else {
                _ = world.stepAutoWalk();
                updateLeds(&world);
                if (world.ghost_dialog) {
                    menu_idx = 0;
                    mode = .ghost_dialog;
                    hal.clear_screen();
                    drawGhostScreen(&world, menu_idx);
                } else if (world.game_over or world.victory) {
                    mode = .end_screen;
                    drawEndScreen(world.victory);
                } else {
                    drawFullGame(&world, foc, inspecting);
                }
                hal.delay_ms(110);
                continue;
            }
        }

        switch (mode) {
            .title => {
                if (ev.dy != 0) {
                    if (ev.dy < 0) {
                        menu_idx = if (menu_idx == 0) 2 else menu_idx - 1;
                    } else {
                        menu_idx = if (menu_idx >= 2) 0 else menu_idx + 1;
                    }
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
                        world.initRun(chosen_hero, seed);
                        foc = .{ .gx = 8, .gy = 3, .hud_btn = 0 };
                        inspecting = false;
                        mode = .play;
                        updateLeds(&world);
                        hal.clear_screen();
                        drawFullGame(&world, foc, inspecting);
                    }
                }
            },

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
                        world.aim_x = world.px - 8 + @as(i16, foc.gx);
                        world.aim_y = world.py - 3 + @as(i16, foc.gy);
                    } else if (inspecting) {
                        insp_x = world.px - 8 + @as(i16, foc.gx);
                        insp_y = world.py - 3 + @as(i16, foc.gy);
                        world.aim_x = insp_x;
                        world.aim_y = insp_y;
                    }

                    drawFullGame(&world, foc, inspecting);
                }


                if (ev.click) {
                    if (inspecting) {
                        insp_x = world.px - 8 + @as(i16, foc.gx);
                        insp_y = world.py - 3 + @as(i16, foc.gy);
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
                        const tx: i16 = world.px - 8 + @as(i16, foc.gx);
                        const ty: i16 = world.py - 3 + @as(i16, foc.gy);
                        world.fireAtTarget(tx, ty);
                        foc = .{ .gx = 8, .gy = 3, .hud_btn = 0 };
                        updateLeds(&world);
                        if (world.game_over or world.victory) {
                            mode = .end_screen;
                            drawEndScreen(world.victory);
                        } else {
                            drawFullGame(&world, foc, inspecting);
                        }
                    } else if (foc.gy < 7) {
                        const wx: i16 = world.px - 8 + @as(i16, foc.gx);
                        const wy: i16 = world.py - 3 + @as(i16, foc.gy);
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

                        updateLeds(&world);
                        if (world.ghost_dialog) {
                            menu_idx = 0;
                            mode = .ghost_dialog;
                            hal.clear_screen();
                            drawGhostScreen(&world, menu_idx);
                        } else if (world.game_over or world.victory) {
                            mode = .end_screen;
                            drawEndScreen(world.victory);
                        } else {
                            drawFullGame(&world, foc, inspecting);
                        }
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
                            hal.clear_screen();
                            drawBagScreen(&world, menu_idx);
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
                    hal.clear_screen();
                    drawFullGame(&world, foc, inspecting);
                }
            },

            .inspect_view => {
                if (ev.click) {
                    mode = .play;
                    hal.clear_screen();
                    drawFullGame(&world, foc, inspecting);
                }
            },

            .bag => {
                if (ev.dy != 0) {
                    if (ev.dy < 0) {
                        menu_idx = if (menu_idx == 0) 6 else menu_idx - 1;
                    } else {
                        menu_idx = if (menu_idx >= 6) 0 else menu_idx + 1;
                    }
                    drawBagScreen(&world, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx == 6) {
                        mode = .play;
                        hal.clear_screen();
                        drawFullGame(&world, foc, inspecting);
                    } else if (world.bag[menu_idx].kind != .none) {
                        selected_slot = menu_idx;
                        menu_idx = 0;
                        mode = .item_menu;
                        hal.clear_screen();
                        drawItemMenu(&world, selected_slot, menu_idx);
                    }
                }
            },

            .item_menu => {
                if (ev.dy != 0) {
                    if (ev.dy < 0) {
                        menu_idx = if (menu_idx == 0) 4 else menu_idx - 1;
                    } else {
                        menu_idx = if (menu_idx >= 4) 0 else menu_idx + 1;
                    }
                    drawItemMenu(&world, selected_slot, menu_idx);
                }
                if (ev.dx < 0) {
                    menu_idx = @intCast(selected_slot);
                    mode = .bag;
                    hal.clear_screen();
                    drawBagScreen(&world, menu_idx);
                }
                if (ev.click) {
                    if (menu_idx <= 1) {
                        world.useBagItem(selected_slot, menu_idx);
                        foc = .{ .gx = 8, .gy = 3, .hud_btn = 0 };
                        mode = .play;
                        updateLeds(&world);
                        hal.clear_screen();
                        drawFullGame(&world, foc, inspecting);
                    } else if (menu_idx == 2 or menu_idx == 3) {
                        world.setQuickSlot(if (menu_idx == 2) 1 else 2, selected_slot);
                        menu_idx = @intCast(selected_slot);
                        mode = .bag;
                        hal.clear_screen();
                        drawBagScreen(&world, menu_idx);
                    } else {
                        world.useBagItem(selected_slot, 2);
                        menu_idx = 0;
                        mode = .bag;
                        hal.clear_screen();
                        drawBagScreen(&world, menu_idx);
                    }
                }
            },

            .end_screen => {
                if (ev.click) {
                    menu_idx = 0;
                    mode = .title;
                    hal.set_leds(false, false, false, false);
                    hal.clear_screen();
                    drawTitleScreen(chosen_hero, seed, menu_idx);
                }
            },
        }

        hal.delay_ms(25);
    }
}

