//! Demo of `gk_tooltips`: a text with keyword marks, a stat chip, an item chip and a perk chip of the game's own kind, on GabKit's
//! global tooltip. A mouse opens a card by hover dwell, a finger by a tap or a long-press. A link in a card's body opens the next card.
//!
//!   zig build demo                          a window: hover the coloured words and the chips; Escape closes a card
//!   zig build demo -- --shot FILE.png       a frame offscreen, with the Burn card and the Poison card it opened
//!   zig build demo -- --check               headless run with asserts and an allocation check
//!
//! The game's part is the table at the top: its entries and the perk fill. The rest is `gk_tooltips`.
const std = @import("std");
const host = @import("gk_host");
const ui = @import("gk_ui");
const kit = @import("gk_ui_controls");
const loc = @import("gk_loc");
const tips = @import("gk_tooltips");
const gpu = host.gpu;
const sdl = host.sdl;

const canvas: [2]f32 = .{ 480, 800 };
const dt: f32 = 1.0 / 60.0;
const bg: ui.draw.Color = .{ .r = 20, .g = 22, .b = 28, .a = 255 };
const usage = "usage: zig build demo -- [--shot FILE.png] [--check]\n";

const Stat = enum(u32) { crit = 11 };
const perk: u16 = tips.kind.first_game;

// ── the game's data ──────────────────────────────────────────────────────────────────────────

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

/// A perk has its own card: the game writes it. Here it is a title only; the default card is left alone.
fn fillPerk(_: ?*anyopaque, c: *kit.Controls, f: *kit.controls.tooltips.Fill, _: *const tips.Entry) kit.controls.Error!void {
    const title = c.screen.runtime.findFrom(f.card, "Title").?;
    try c.screen.node(title).set(.text, .{ .literal = "Lucky: the game's own card" });
}

const kinds = [_]tips.Kind{.{ .kind = perk, .prefix = "perk", .type_name = "perk", .fill = fillPerk, .max_depth = 1 }};

// ── the demo ─────────────────────────────────────────────────────────────────────────────────

const Demo = struct {
    a: std.mem.Allocator,
    engine: *host.text.Engine,
    project: ui.Project,
    screen: ui.Screen,
    controls: kit.Controls,
    catalog: loc.Catalog,
    keywords: tips.Keywords,
    time: f64 = 0,

    fn create(a: std.mem.Allocator, controls_alloc: std.mem.Allocator, io: std.Io) !*Demo {
        const d = try a.create(Demo);
        errdefer a.destroy(d);
        d.a = a;
        d.time = 0;
        d.engine = try a.create(host.text.Engine);
        errdefer a.destroy(d.engine);
        d.engine.* = try host.text.Engine.init(a, io, .{ .atlas = .{}, .assets = host.text.bundled_assets, .fallback = .none });
        errdefer d.engine.deinit();
        for ([_]struct { []const u8, f32 }{ .{ "ui", 20 }, .{ "tip_title", 22 }, .{ "tip_body", 18 } }) |s| {
            _ = try d.engine.addStyle(.{ .name = s[0], .fonts = host.text.bundled_fonts, .size = s[1], .mode = .sdf });
        }
        d.project = try ui.Project.load(a, @embedFile("demo.uib"));
        errdefer d.project.deinit();
        d.screen = try d.project.create(a, "Demo", .{ .pixels = canvas, .engine = d.engine.apiEngine() });
        errdefer d.screen.deinit();
        d.catalog = try loc.Catalog.load(@embedFile("en.gkloc"));
        d.keywords = try tips.Keywords.init(a, .{ .table = &table, .catalog = &d.catalog, .kinds = &kinds });
        errdefer d.keywords.deinit();
        inline for (.{ .{ "Crit", "Crit" }, .{ "Ember", "Ember Ring" }, .{ "Lucky", "Lucky" } }) |pair| {
            try d.screen.node(d.find(pair[0] ++ "/Label")).set(.text, .{ .literal = pair[1] });
        }
        d.controls = try kit.Controls.init(controls_alloc, &d.screen, .{ .device = .mouse, .auto_device = true });
        errdefer d.controls.deinit();
        const k = &d.keywords;
        try k.attach(&d.controls, .{ .cards = &.{ d.find("Card0"), d.find("Card1"), d.find("Card2") } });
        try k.text(&d.controls, d.find("Prose"));
        try k.source(&d.controls, d.find("Crit"), .{ .kind = tips.kind.stat, .id = @intFromEnum(Stat.crit) });
        try k.source(&d.controls, d.find("Ember"), .{ .kind = tips.kind.item, .id = 5 });
        try k.source(&d.controls, d.find("Lucky"), .{ .kind = perk, .id = 7 });
        return d;
    }

    fn destroy(d: *Demo) void {
        const a = d.a;
        d.controls.deinit();
        d.keywords.deinit();
        d.screen.deinit();
        d.project.deinit();
        d.engine.deinit();
        a.destroy(d.engine);
        a.destroy(d);
    }

    fn find(d: *Demo, path: []const u8) ui.host.Id {
        return d.screen.runtime.find(path).?;
    }

    fn tick(d: *Demo) !void {
        try d.controls.step(dt);
        d.time += dt;
    }

    fn run(d: *Demo, seconds: f64) !void {
        const end = d.time + seconds;
        while (d.time + dt / 2 < end) try d.tick();
    }

    fn hoverLink(d: *Demo, path: []const u8, link: u16) !void {
        const r = (try d.screen.linkRect(d.find(path), link)).?;
        try d.controls.hover(r.x + r.w / 2, r.y + r.h / 2);
    }

    /// The scripted moment of the shot: Burn open from the text, and the Poison card drilled from Burn's body.
    fn showChain(d: *Demo) !void {
        try d.hoverLink("Prose", 1);
        try d.run(0.7);
        try d.hoverLink("Card0/Body", 1);
        try d.run(0.4);
    }
};

/// The drawer's texture table: every texture is the white square, tinted by the document.
const Gfx = struct {
    a: std.mem.Allocator,
    textures: []?gpu.Texture,
    layer: [1]gpu.Layer = undefined,
    revision: u64 = 0,

    fn init(a: std.mem.Allocator, d: *Demo) !Gfx {
        const textures = try a.alloc(?gpu.Texture, d.screen.runtime.textureTableLen());
        @memset(textures, null);
        return .{ .a = a, .textures = textures };
    }

    fn deinit(g: *Gfx, drawer: *gpu.Drawer) void {
        for (g.textures) |maybe| if (maybe) |texture| drawer.releaseTexture(texture);
        g.a.free(g.textures);
    }

    fn ensureTexture(g: *Gfx, drawer: *gpu.Drawer, id: ui.draw.TextureId) !bool {
        if (id >= g.textures.len) return error.BadTextureId;
        if (g.textures[id] != null) return false;
        g.textures[id] = try drawer.loadImage(@embedFile("white.png"), .{});
        g.revision +%= 1;
        return true;
    }

    fn frame(g: *Gfx, drawer: *gpu.Drawer, d: *Demo) !gpu.Frame {
        const display = try d.screen.collectPaint(true);
        if (display.changed) g.revision +%= 1;
        var patched = display.patched;
        for (display.list.commands) |*cmd| {
            const id = switch (cmd.*) {
                .quad => |q| q.texture,
                .nine_slice => |q| q.texture,
                else => continue,
            };
            if (try g.ensureTexture(drawer, id)) patched = null;
        }
        for (display.list.mask_table) |entry| {
            if (try g.ensureTexture(drawer, entry.texture orelse continue)) patched = null;
        }
        g.layer[0] = .{ .ui = .{
            .commands = display.list.commands,
            .paint_table = display.list.paint_table,
            .mask_table = display.list.mask_table,
            .textures = g.textures,
            .canvas_scale = display.canvas_scale,
            .revision = g.revision,
            .patched = patched,
        } };
        return .{ .layers = &g.layer, .text = .capture(d.engine.apiEngine()), .clear = bg };
    }
};

fn runShot(init: std.process.Init, path: []const u8) !void {
    _ = sdl.SDL_SetHint(sdl.SDL_HINT_VIDEO_DRIVER, sdl.GK_HEADLESS_VIDEO_DRIVER);
    if (!sdl.SDL_Init(sdl.SDL_INIT_VIDEO)) return error.SdlInit;
    defer sdl.SDL_Quit();
    var device = try gpu.Device.init();
    defer device.deinit();
    var drawer = try gpu.Drawer.init(init.gpa, device, .{});
    defer drawer.deinit();
    var target = try gpu.Offscreen.init(device, @intFromFloat(canvas[0]), @intFromFloat(canvas[1]));
    defer target.deinit();
    const d = try Demo.create(init.gpa, init.gpa, init.io);
    defer d.destroy();
    var gfx = try Gfx.init(init.gpa, d);
    defer gfx.deinit(&drawer);
    try d.showChain();
    const display = try gfx.frame(&drawer, d);
    _ = try drawer.render(target, display);
    try drawer.wait();
    if (std.fs.path.dirname(path)) |dir| if (dir.len != 0) try std.Io.Dir.cwd().createDirPath(init.io, dir);
    const path_z = try init.arena.allocator().allocSentinel(u8, path.len, 0);
    @memcpy(path_z, path);
    try target.writePng(init.gpa, path_z);
    std.debug.print("tooltips-demo: {d} cards open, wrote {s}\n", .{ d.controls.tooltipDepth(), path });
}

/// Headless: the chain opens, a swap between two links keeps the card, and the controls allocate nothing.
fn runCheck(init: std.process.Init) !void {
    var counter = std.testing.FailingAllocator.init(init.gpa, .{});
    const d = try Demo.create(init.gpa, counter.allocator(), init.io);
    defer d.destroy();
    const calls = counter.alloc_index;
    var failed: usize = 0;
    try d.showChain();
    if (d.controls.tooltipDepth() != 2) {
        failed += 1;
        std.debug.print("check FAILED: {d} cards open after the chain, wanted 2\n", .{d.controls.tooltipDepth()});
    }
    try d.controls.closeTooltips();
    try d.hoverLink("Prose", 1);
    try d.run(0.7);
    try d.hoverLink("Prose", 2);
    for (0..9) |_| {
        try d.tick();
        const open = d.controls.tooltipDepth() == 1 and d.screen.runtime.readNode(d.find("Card0")).?.p.visible;
        if (!open) {
            failed += 1;
            std.debug.print("check FAILED: the card flickered while swapping from Burn to Poison\n", .{});
            break;
        }
    }
    try d.run(0.3);
    if (d.controls.tooltipSubject(0).?.id != table[1].subject().id) {
        failed += 1;
        std.debug.print("check FAILED: the card did not swap to Poison\n", .{});
    }
    const allocs = counter.alloc_index - calls;
    if (allocs != 0) {
        failed += 1;
        std.debug.print("check FAILED: the controls made {d} allocations\n", .{allocs});
    }
    std.debug.print("tooltips-demo check: {d} failed, controls allocation {d} calls\n", .{ failed, allocs });
    if (failed != 0) return error.CheckFailed;
}

// ── window ───────────────────────────────────────────────────────────────────────────────────

var window_io: std.Io = undefined;

const Window = struct {
    pub const config: host.app.Config = .{ .title = "gk_tooltips", .width = 480, .height = 800, .hover_and_wheel = true };
    const a = std.heap.c_allocator;

    drawer: gpu.Drawer,
    demo: *Demo,
    gfx: Gfx,

    pub fn init(w: *Window, ctx: *host.app.Context, _: [][*c]u8) !void {
        w.drawer = try gpu.Drawer.init(a, ctx.device, .{});
        errdefer w.drawer.deinit();
        w.demo = try Demo.create(a, a, window_io);
        errdefer w.demo.destroy();
        w.gfx = try Gfx.init(a, w.demo);
    }

    fn view(w: *Window, ctx: *host.app.Context) void {
        w.demo.screen.view = ctx.metrics.apply(&w.demo.screen.runtime);
    }

    pub fn event(w: *Window, ctx: *host.app.Context, e: host.app.Event) !void {
        w.view(ctx);
        const c = &w.demo.controls;
        switch (e) {
            .back => ctx.stop = true,
            .pointer_down => |p| try c.pointerDownAs(if (ctx.pointer_device == .touch) .touch else .mouse, 1, p.x, p.y),
            .pointer_move => |s| try c.pointerMove(1, s.position.x, s.position.y),
            .pointer_up => |s| try c.pointerUp(1, s.position.x, s.position.y),
            .pointer_cancel => try c.pointerCancel(1),
            .hover => |p| try c.hover(p.x, p.y),
            .hover_leave => try c.hoverLeave(),
            .sdl => |raw| if (raw.type == sdl.SDL_EVENT_KEY_DOWN and !raw.key.repeat and raw.key.key == sdl.SDLK_ESCAPE) {
                _ = try c.key(.escape, .{});
            },
            else => {},
        }
    }

    pub fn tick(w: *Window, ctx: *host.app.Context, _: f32) !void {
        w.view(ctx);
        try w.demo.tick();
    }

    pub fn frame(w: *Window, ctx: *host.app.Context, _: f32) !void {
        w.view(ctx);
        const display = try w.gfx.frame(&w.drawer, w.demo);
        _ = w.drawer.present(ctx.window, display) catch |failure| switch (failure) {
            error.SwapchainUnavailable => return,
            else => return failure,
        };
    }

    pub fn quit(w: *Window, _: *host.app.Context) void {
        w.gfx.deinit(&w.drawer);
        w.demo.destroy();
        w.drawer.deinit();
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var shot: ?[]const u8 = null;
    var check = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.startsWith(u8, args[i], "--gk-")) break;
        if (std.mem.eql(u8, args[i], "--check")) {
            check = true;
        } else if (std.mem.eql(u8, args[i], "--shot") and i + 1 < args.len) {
            i += 1;
            shot = args[i];
        } else {
            std.debug.print("{s}", .{usage});
            return error.InvalidArguments;
        }
    }
    if (check) return runCheck(init);
    if (shot) |path| return runShot(init, path);
    window_io = init.io;
    const argv = try arena.allocSentinel([*c]u8, args.len, null);
    for (args, argv) |arg, *ptr| ptr.* = @constCast(arg.ptr);
    const rc = host.app.Callbacks(Window).run(@intCast(argv.len), argv.ptr);
    if (rc != 0) return error.WindowFailed;
}
