//! Tests of `Keywords` over a real `Controls`, text engine and loc catalog: the demo screen (`demo/ui/Demo.ui.zon`) with the
//! default card (`ui/KeywordCard.ui.zon`) and the loc table in `demo/loc`.
const std = @import("std");
const ui = @import("gk_ui");
const kit = @import("gk_ui_controls");
const text = @import("gk_ui_text");
const loc = @import("gk_loc");
const tips = @import("root.zig");
const t = std.testing;

const canvas: [2]f32 = .{ 480, 800 };
const Stat = enum(u32) { crit = 11 };
const perk: u16 = tips.kind.first_game;

const table = [_]tips.Entry{
    .{ .name = "burn" },
    .{ .name = "poison" },
    .{ .name = "shock" },
    .{ .name = "crit", .kind = tips.kind.stat, .id = @intFromEnum(Stat.crit) },
    .{ .name = "ember", .kind = tips.kind.item, .id = 5 },
    .{ .name = "lucky", .kind = perk, .id = 7 },
};
comptime {
    tips.check(&table);
}

const Game = struct { perk_fills: u32 = 0 };

fn fillPerk(ctx: ?*anyopaque, c: *kit.Controls, f: *kit.controls.tooltips.Fill, entry: *const tips.Entry) kit.controls.Error!void {
    const game: *Game = @ptrCast(@alignCast(ctx.?));
    game.perk_fills += 1;
    if (!std.mem.eql(u8, "lucky", entry.name)) return error.InvalidValue;
    const title = c.screen.runtime.findFrom(f.card, "Title").?;
    try c.screen.node(title).set(.text, .{ .literal = "Lucky!" });
}

const perk_kinds = [_]tips.Kind{.{ .kind = perk, .prefix = "perk", .type_name = "perk", .fill = fillPerk, .max_depth = 1 }};

const Rig = struct {
    engine: *text.Engine,
    project: ui.Project,
    screen: ui.Screen,
    c: kit.Controls,
    en: loc.Catalog,
    fr: loc.Catalog,
    kw: tips.Keywords,
    game: Game = .{},

    fn init(rig: *Rig, a: std.mem.Allocator, device: @FieldType(kit.controls.Config, "device")) !void {
        rig.game = .{};
        rig.engine = try a.create(text.Engine);
        errdefer a.destroy(rig.engine);
        rig.engine.* = try text.Engine.init(a, t.io, .{ .atlas = .{}, .assets = text.bundled_assets, .fallback = .none });
        errdefer rig.engine.deinit();
        _ = try rig.engine.addStyle(.{ .name = "tip_title", .fonts = text.bundled_fonts, .size = 22, .mode = .sdf });
        _ = try rig.engine.addStyle(.{ .name = "tip_body", .fonts = text.bundled_fonts, .size = 18, .mode = .sdf });
        _ = try rig.engine.addStyle(.{ .name = "ui", .fonts = text.bundled_fonts, .size = 20, .mode = .sdf });
        rig.project = try ui.Project.load(a, @embedFile("demo.uib"));
        errdefer rig.project.deinit();
        rig.screen = try rig.project.create(a, "Demo", .{ .pixels = canvas, .engine = rig.engine.apiEngine() });
        errdefer rig.screen.deinit();
        rig.en = try loc.Catalog.load(@embedFile("en.gkloc"));
        rig.fr = try loc.Catalog.load(@embedFile("fr.gkloc"));
        rig.kw = try tips.Keywords.init(a, .{ .table = &table, .catalog = &rig.en, .kinds = &perk_kinds, .ctx = &rig.game });
        errdefer rig.kw.deinit();
        rig.c = try kit.Controls.init(a, &rig.screen, .{ .device = device });
        errdefer rig.c.deinit();
        try rig.kw.attach(&rig.c, .{ .cards = &.{ rig.id("Card0"), rig.id("Card1"), rig.id("Card2") } });
        try rig.kw.text(&rig.c, rig.id("Prose"));
        try rig.kw.source(&rig.c, rig.id("Crit"), .{ .kind = tips.kind.stat, .id = @intFromEnum(Stat.crit) });
        try rig.kw.source(&rig.c, rig.id("Lucky"), .{ .kind = perk, .id = 7 });
    }

    fn deinit(rig: *Rig, a: std.mem.Allocator) void {
        rig.c.deinit();
        rig.kw.deinit();
        rig.screen.deinit();
        rig.project.deinit();
        rig.engine.deinit();
        a.destroy(rig.engine);
    }

    fn id(rig: *Rig, path: []const u8) ui.host.Id {
        return rig.screen.runtime.find(path).?;
    }

    fn shown(rig: *Rig, path: []const u8) bool {
        return rig.screen.runtime.readNode(rig.id(path)).?.p.visible;
    }

    /// The pointer position at the middle of link `link` in the node at `path`.
    fn linkPoint(rig: *Rig, path: []const u8, link: u16) ![2]f32 {
        const r = (try rig.screen.linkRect(rig.id(path), link)).?;
        return .{ r.x + r.w / 2, r.y + r.h / 2 };
    }

    /// Whether the rich text of the node holds `needle` (the wire carries the text bytes).
    fn wireHas(rig: *Rig, path: []const u8, needle: []const u8) bool {
        const str = rig.screen.runtime.readNode(rig.id(path)).?.p.text.?.str;
        return switch (str) {
            .baked_rich => |w| std.mem.indexOf(u8, w.wire, needle) != null,
            .literal => |s| std.mem.indexOf(u8, s, needle) != null,
            else => false,
        };
    }

    fn bodyLen(rig: *Rig, path: []const u8) usize {
        const str = rig.screen.runtime.readNode(rig.id(path)).?.p.text.?.str;
        return switch (str) {
            .baked_rich => |w| w.wire.len,
            .literal => |s| s.len,
            else => 0,
        };
    }

    fn hoverLink(rig: *Rig, path: []const u8, link: u16, seconds: f32) !void {
        const p = try rig.linkPoint(path, link);
        try rig.c.hover(p[0], p[1]);
        try rig.c.step(seconds);
    }
};

test "lookups: every entry is found by name and by subject; marks map to subjects" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const kw = &rig.kw;
    for (&table) |*e| {
        try t.expectEqual(e, kw.find(e.kind, e.name).?);
        try t.expectEqual(e, kw.entryOf(e.subject()).?);
    }
    try t.expectEqual(@as(?*const tips.Entry, null), kw.find(tips.kind.keyword, "crit")); // a stat is not a keyword
    try t.expectEqual(@as(?*const tips.Entry, null), kw.entryOf(.{ .kind = tips.kind.keyword, .id = 999 }));
    try t.expect(kw.subjectOfMark("kw:burn").?.id == table[0].subject().id);
    try t.expect(kw.subjectOfMark("stat:crit").?.id == 11);
    try t.expect(kw.subjectOfMark("perk:lucky").?.kind == perk);
    for ([_][]const u8{ "kw:nope", "kw:", ":burn", "burn", "help", "stat:burn", "other:burn", "" }) |mark| try t.expectEqual(@as(?tips.Subject, null), kw.subjectOfMark(mark));
}

test "init rejects bad tables with a named error" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const cat = &rig.en;
    const a = t.allocator;
    try t.expectError(error.MissingText, tips.Keywords.init(a, .{ .table = &.{.{ .name = "ghost" }}, .catalog = cat }));
    try t.expectError(error.DuplicateEntry, tips.Keywords.init(a, .{ .table = &.{ .{ .name = "burn" }, .{ .name = "burn" } }, .catalog = cat }));
    try t.expectError(error.DuplicateEntry, tips.Keywords.init(a, .{ .table = &.{ .{ .name = "burn", .id = 4 }, .{ .name = "poison", .id = 4 } }, .catalog = cat }));
    try t.expectError(error.UnknownKind, tips.Keywords.init(a, .{ .table = &.{.{ .name = "burn", .kind = 9 }}, .catalog = cat }));
    try t.expectError(error.InvalidName, tips.Keywords.init(a, .{ .table = &.{.{ .name = "bu:rn" }}, .catalog = cat }));
    try t.expectError(error.InvalidKind, tips.Keywords.init(a, .{ .table = &.{}, .catalog = cat, .kinds = &.{.{ .kind = 12, .prefix = "x", .type_name = "x" }} }));
    try t.expectError(error.InvalidKind, tips.Keywords.init(a, .{ .table = &.{}, .catalog = cat, .kinds = &.{.{ .kind = perk, .prefix = "kw", .type_name = "x" }} }));
    var ok = try tips.Keywords.init(a, .{ .table = &.{}, .catalog = cat });
    ok.deinit();
}

test "init refuses a title or body that does not fit, instead of showing it cut or as plain text" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const cat = &rig.en;
    const a = t.allocator;
    // An icon the game's names do not have.
    try t.expectError(error.BadMarkup, tips.Keywords.init(a, .{ .table = &.{.{ .name = "shock", .icon = "nope" }}, .catalog = cat }));
    // An icon name that cannot be a name.
    const long_icon: [tips.max_icon_name + 1]u8 = @splat('x');
    try t.expectError(error.IconTooLong, tips.Keywords.init(a, .{ .table = &.{.{ .name = "shock", .icon = &long_icon }}, .catalog = cat }));
    // Burn's body is longer than the buffers; so is every tag over `runs` and every link over `links`.
    try t.expectError(error.TextTooLong, tips.Keywords.init(a, .{ .table = &.{.{ .name = "burn" }}, .catalog = cat, .limits = .{ .markup = 24 } }));
    try t.expectError(error.TextTooLong, tips.Keywords.init(a, .{ .table = &.{.{ .name = "burn" }}, .catalog = cat, .limits = .{ .links = 1 } }));
    // The same entry is fine with the default limits.
    var ok = try tips.Keywords.init(a, .{ .table = &.{.{ .name = "burn" }}, .catalog = cat });
    ok.deinit();
}

test "rowLine cuts a long title at a whole character" {
    var buf: [8]u8 = undefined;
    try t.expectEqualStrings("> ab", tips.rowLine(&buf, "ab"));
    try t.expectEqualStrings("> abcdef", tips.rowLine(&buf, "abcdefgh"));
    // Two-byte characters: 2 bytes of prefix and 6 of room make three of them; a fourth would cut one in half.
    try t.expectEqualStrings("> ééé", tips.rowLine(&buf, "éééé"));
    // Room for five bytes of a three-byte character's six: only one whole character fits.
    var small: [7]u8 = undefined;
    try t.expectEqualStrings("> 火", tips.rowLine(&small, "火火"));
    try t.expect(std.unicode.utf8ValidateSlice(tips.rowLine(&small, "火火")));
}

const big_table = blk: {
    @setEvalBranchQuota(100_000);
    var entries: [64]tips.Entry = undefined;
    for (&entries, 0..) |*e, i| e.* = .{ .name = std.fmt.comptimePrint("a_rather_long_keyword_name_for_the_stress_test_{d}", .{i}) };
    break :blk entries;
};

test "check accepts a table of 64 long names" {
    comptime tips.check(&big_table);
}

test "a link in text opens the keyword card: title, body, see-also rows and the links of its body" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const c = &rig.c;
    try rig.hoverLink("Prose", 1, 0.3); // Burn
    try t.expect(!rig.shown("Card0"));
    try c.step(0.3);
    try t.expect(rig.shown("Card0"));
    try t.expectEqual(table[0].subject().id, c.tooltipSubject(0).?.id);
    try t.expect(rig.wireHas("Card0/Title", "Burn"));
    try t.expect(rig.wireHas("Card0/Body", "Deals damage every turn"));
    // links.json gives Shock and the Ember Ring; the body adds Poison and Crit; its link to Burn itself is dropped.
    const card = c.gt.s.cards[0];
    try t.expectEqual(@as(usize, 4), card.linkSlice().len);
    try t.expect(card.links[0].id == table[2].subject().id and card.links[1].id == 5);
    try t.expect(card.links[2].id == table[1].subject().id and card.links[3].id == 11);
    // Only the two see-also rows show: the links of the body are in the text, not in rows.
    try t.expect(rig.shown("Card0/Row1") and rig.shown("Card0/Row2") and !rig.shown("Card0/Row3"));
    try t.expect(rig.wireHas("Card0/Row1/Label", "> Shock"));
    try t.expect(rig.wireHas("Card0/Row2/Label", "> Ember Ring"));
    // A link in the body drills into its card; Poison's own link back to Burn (an ancestor) is dropped.
    const poison = try rig.linkPoint("Card0/Body", 1);
    try c.hover(poison[0], poison[1]);
    try c.step(0.3);
    try t.expectEqual(@as(u8, 2), c.tooltipDepth());
    try t.expectEqual(table[1].subject().id, c.tooltipSubject(1).?.id);
    try t.expect(rig.wireHas("Card1/Title", "Poison"));
    for (c.gt.s.cards[1].linkSlice()) |l| try t.expect(l.id != table[0].subject().id);
    try c.closeTooltips();
    const shock = try rig.linkPoint("Prose", 3);
    try c.hover(shock[0], shock[1]);
    try c.step(0.6);
    try t.expect(rig.wireHas("Card0/Title", "Shock"));
    // A link that is no entry opens nothing.
    try c.closeTooltips();
    try rig.hoverLink("Prose", 4, 1);
    try t.expect(!rig.shown("Card0"));
}

test "stat and game-kind sources: the stat uses the default card, the perk its own fill" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const c = &rig.c;
    try c.hover(100, 622);
    try c.step(0.6);
    try t.expectEqual(@as(u16, tips.kind.stat), c.tooltipSubject(0).?.kind);
    try t.expect(rig.wireHas("Card0/Title", "Crit Chance"));
    try t.expectEqual(@as(u32, 0), rig.game.perk_fills);
    try c.closeTooltips();
    try c.hover(380, 622);
    try c.step(0.6);
    try t.expectEqual(@as(u32, 1), rig.game.perk_fills);
    try t.expect(rig.wireHas("Card0/Title", "Lucky!"));
    // The card that showed Crit is blank before the game's own fill: no body, no rows left over.
    try t.expect(!rig.wireHas("Card0/Body", "double"));
    try t.expectEqual(@as(usize, 0), rig.bodyLen("Card0/Body"));
    try t.expect(!rig.shown("Card0/Row1") and !rig.shown("Card0/Row2") and !rig.shown("Card0/Row3"));
    // A subject that is not in the table is refused when the source is made.
    try t.expectError(error.InvalidValue, rig.kw.source(c, rig.id("Crit"), .{ .kind = tips.kind.stat, .id = 99 }));
}

test "another language of the same bake: the next card reads its rows" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .mouse);
    defer rig.deinit(t.allocator);
    const c = &rig.c;
    try rig.hoverLink("Prose", 1, 0.6);
    try t.expect(rig.wireHas("Card0/Title", "Burn"));
    // The open card closes, so it opens again in the new language.
    try rig.kw.setCatalog(c, &rig.fr);
    try t.expect(!rig.shown("Card0"));
    try rig.hoverLink("Prose", 1, 0.6);
    try t.expect(rig.wireHas("Card0/Title", "Brûlure"));
    try t.expect(rig.wireHas("Card0/Row1/Label", "> Choc"));
    try c.closeTooltips();
    // A catalog of another bake is refused and the language stays.
    const other = try loc.Catalog.load(@embedFile("other.gkloc"));
    try t.expectError(error.SchemaMismatch, rig.kw.setCatalog(c, &other));
    try rig.hoverLink("Prose", 2, 0.6);
    try t.expect(rig.wireHas("Card0/Title", "Poison"));
    try t.expect(rig.wireHas("Card0/Body", "Ignore l'armure"));
}

test "touch: a tap on a link opens its card and the next tap swaps it in place" {
    var rig: Rig = undefined;
    try rig.init(t.allocator, .touch);
    defer rig.deinit(t.allocator);
    const c = &rig.c;
    const a = try rig.linkPoint("Prose", 1);
    const b = try rig.linkPoint("Prose", 2);
    try c.pointerDown(1, a[0], a[1]);
    try c.pointerUp(1, a[0], a[1]);
    try t.expectEqual(table[0].subject().id, c.tooltipSubject(0).?.id);
    try c.pointerDown(1, b[0], b[1]);
    try c.pointerUp(1, b[0], b[1]);
    try t.expectEqual(@as(u8, 1), c.tooltipDepth());
    try t.expectEqual(table[1].subject().id, c.tooltipSubject(0).?.id);
    try t.expect(rig.shown("Card0"));
}

fn churn(rig: *Rig) !void {
    const c = &rig.c;
    try rig.hoverLink("Prose", 1, 0.6);
    try rig.hoverLink("Prose", 2, 0.3);
    const p = try rig.linkPoint("Card0/Body", 1);
    try c.hover(p[0], p[1]);
    try c.step(0.4);
    try c.hover(100, 622);
    try c.step(1);
    try c.hover(5, 5);
    try c.step(1);
    try t.expect(!rig.shown("Card0"));
}

test "no allocation once warm, the screen and the loc lookups included" {
    var counter = std.testing.FailingAllocator.init(t.allocator, .{});
    var rig: Rig = undefined;
    try rig.init(counter.allocator(), .mouse);
    defer rig.deinit(counter.allocator());
    try churn(&rig);
    try churn(&rig);
    const before = counter.alloc_index;
    try churn(&rig);
    try t.expectEqual(before, counter.alloc_index);
}
