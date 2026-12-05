//! Keyword tooltips on GabKit's global tooltip (`gk_ui_controls`, U12). A game lists its keywords, stats and items in Zig, keeps
//! their titles and bodies in a loc table, and marks a keyword in any text with `<link=kw:burn>Burn</link>`. This module turns that
//! data into the three things the tooltip session needs: a subject for a link name, the links of a card, and the fill of a card.
//!
//! Everything is looked up in tables built once in `init`. A link name, a subject and a loc row are found with a binary search
//! or an id saved at `init`, so an event allocates nothing. The module reads no clock and holds no game state.
const std = @import("std");
const ui = @import("gk_ui");
const kit = @import("gk_ui_controls");
const loc = @import("gk_loc");
const tips = kit.controls.tooltips;
const Controls = kit.Controls;
const Id = ui.host.Id;

pub const Subject = tips.Subject;
pub const Strategy = tips.Strategy;
pub const Error = kit.controls.Error;

/// The built-in kinds of a subject. A game's own kinds start at `first_game`.
pub const kind = struct {
    pub const keyword: u16 = 1;
    pub const stat: u16 = 2;
    pub const item: u16 = 3;
    pub const first_game: u16 = 256;
};

/// One thing a card can explain.
pub const Entry = struct {
    /// The loc key stem (`burn` reads `Keywords.burn.title` and `Keywords.burn.body`) and the name in a text mark
    /// (`<link=kw:burn>`). Letters, digits, `_` and `-`; no `:`.
    name: []const u8,
    kind: u16 = kind.keyword,
    /// The subject id. Null takes a hash of `name`. Give a stat or item the id the game already uses (`@intFromEnum(Stat.crit)`).
    id: ?u32 = null,
    /// The name of a rich-text icon (from the game's `rich.Names`) shown before the title. Empty: none.
    icon: []const u8 = "",

    pub fn subject(e: Entry) Subject {
        return .{ .kind = e.kind, .id = e.id orelse std.hash.Fnv1a_32.hash(e.name) };
    }
};

/// Fills a card of a game's own kind. It gets the `Fill` of the session (write the card, name the rows, set `text` for links
/// in a body) and the entry. The default card is not touched.
pub const KindFill = *const fn (ctx: ?*anyopaque, c: *Controls, f: *tips.Fill, entry: *const Entry) Error!void;

/// A kind of subject: its text mark, its name in `Keywords.links.json`, and optionally its own fill.
pub const Kind = struct {
    kind: u16,
    /// The part of a mark before the colon: `<link=perk:lucky>` has the prefix `perk`.
    prefix: []const u8,
    /// The `type` of a source or target in `<Table>.links.json`.
    type_name: []const u8,
    /// Null: the default card (`Title`, `Body` and rows).
    fill: ?KindFill = null,
    /// A card of this kind may sit at most this deep in the chain (1 is a first card only). 0: the session's limit.
    max_depth: u8 = 0,
};

const builtin_kinds = [_]Kind{
    .{ .kind = kind.keyword, .prefix = "kw", .type_name = "keyword" },
    .{ .kind = kind.stat, .prefix = "stat", .type_name = "stat" },
    .{ .kind = kind.item, .prefix = "item", .type_name = "item" },
};

/// Sizes of the markup buffers behind a card's title and body. A text that does not fit shows as plain text.
pub const Limits = struct {
    /// Bytes of one title or body, with its icon mark.
    markup: usize = 768,
    /// Style runs, which every tag adds one of.
    runs: usize = 48,
    objects: usize = 8,
    links: usize = 8,
};

pub const InitError = error{ OutOfMemory, InvalidKind, UnknownKind, InvalidName, DuplicateEntry, MissingText };

pub const Options = struct {
    /// The game's entries. Borrowed: it must outlive the `Keywords`.
    table: []const Entry,
    /// The catalog that holds the loc table. Borrowed.
    catalog: *const loc.Catalog,
    loc_table: []const u8 = "Keywords",
    /// The game's own kinds, from `kind.first_game`.
    kinds: []const Kind = &.{},
    /// The game's rich-text names (icons, styles, palette), for parsing a title or body.
    names: ui.rich.Names = .{},
    /// Handed back to a `Kind.fill`.
    ctx: ?*anyopaque = null,
    /// Where a card goes from a source made by `text` and `source`.
    strategy: Strategy = .below,
    limits: Limits = .{},
};

pub const AttachOptions = struct {
    /// One hidden root child per depth, the last children of the screen root (`Controls.setTooltipCards`).
    cards: []const Id,
    session: tips.Options = .{},
};

const max_rows = 3;
const row_names = [max_rows][]const u8{ "Row1", "Row2", "Row3" };

const CardNodes = struct {
    title: Id = 0,
    body: Id = 0,
    rows: [max_rows]Id = @splat(0),
    labels: [max_rows]Id = @splat(0),
};

const LocIds = struct { title: u32, body: ?u32 };

/// Compile-time check of a table: no empty or `:` names, no two entries with the same kind and name or the same subject. Call it
/// as `comptime tooltips.check(&table)`. `init` checks the same at run time.
pub fn check(comptime table: []const Entry) void {
    comptime {
        for (table, 0..) |a, i| {
            if (!validName(a.name)) @compileError("tooltips: bad entry name '" ++ a.name ++ "'");
            for (table[0..i]) |b| {
                if (a.kind == b.kind and std.mem.eql(u8, a.name, b.name)) @compileError("tooltips: entry '" ++ a.name ++ "' is listed twice");
                if (a.subject().kind == b.subject().kind and a.subject().id == b.subject().id) @compileError("tooltips: entries '" ++ a.name ++ "' and '" ++ b.name ++ "' share a subject");
            }
        }
    }
}

fn validName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |ch| if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-')) return false;
    return true;
}

pub const Keywords = struct {
    arena: std.heap.ArenaAllocator,
    catalog: *const loc.Catalog,
    loc_table: []const u8,
    entries: []const Entry,
    kinds: []const Kind,
    /// Entry indexes sorted by (kind, name), and by subject.
    by_name: []const u16,
    by_subject: []const u16,
    loc_ids: []const LocIds,
    limits: []const tips.KindLimit,
    names: ui.rich.Names,
    ctx: ?*anyopaque,
    strategy: Strategy,
    buffers: ui.rich.Buffers,
    scratch: []u8,
    cap: ui.rich.Capacity,
    cards: [tips.max_cards]CardNodes = @splat(.{}),

    /// Builds the lookup tables and finds each entry's loc rows. Allocates here and never again. The `Keywords` must not move
    /// once `attach` has run: the tooltip callbacks hold its address.
    pub fn init(gpa: std.mem.Allocator, o: Options) InitError!Keywords {
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();

        const kinds = try a.alloc(Kind, builtin_kinds.len + o.kinds.len);
        @memcpy(kinds[0..builtin_kinds.len], &builtin_kinds);
        for (o.kinds, kinds[builtin_kinds.len..]) |game, *slot| {
            if (game.kind < kind.first_game) return error.InvalidKind;
            slot.* = game;
        }
        for (kinds, 0..) |k, i| for (kinds[0..i]) |p| {
            if (k.kind == p.kind or std.mem.eql(u8, k.prefix, p.prefix) or std.mem.eql(u8, k.type_name, p.type_name)) return error.InvalidKind;
        };
        var limit_n: usize = 0;
        for (kinds) |k| limit_n += @intFromBool(k.max_depth != 0);
        const limits = try a.alloc(tips.KindLimit, limit_n);
        limit_n = 0;
        for (kinds) |k| if (k.max_depth != 0) {
            limits[limit_n] = .{ .kind = k.kind, .max_depth = k.max_depth };
            limit_n += 1;
        };

        if (o.table.len > std.math.maxInt(u16)) return error.OutOfMemory;
        const loc_ids = try a.alloc(LocIds, o.table.len);
        for (o.table, 0..) |e, i| {
            if (!validName(e.name)) return error.InvalidName;
            _ = kindIn(kinds, e.kind) orelse return error.UnknownKind;
            for (o.table[0..i]) |p| {
                const same_subject = p.subject().kind == e.subject().kind and p.subject().id == e.subject().id;
                if (same_subject or (p.kind == e.kind and std.mem.eql(u8, p.name, e.name))) return error.DuplicateEntry;
            }
            loc_ids[i] = try findText(o.catalog, o.loc_table, e.name);
        }

        const by_name = try a.alloc(u16, o.table.len);
        const by_subject = try a.alloc(u16, o.table.len);
        for (by_name, by_subject, 0..) |*n, *s, i| {
            n.* = @intCast(i);
            s.* = @intCast(i);
        }
        std.mem.sort(u16, by_name, o.table, lessByName);
        std.mem.sort(u16, by_subject, o.table, lessBySubject);

        const cap: ui.rich.Capacity = .{ .text = o.limits.markup, .runs = o.limits.runs, .styles = o.limits.runs, .objects = o.limits.objects, .links = o.limits.links, .slots = 0, .depth = o.limits.runs };
        // Everything is allocated before `arena` is copied into the result.
        const buffers = try cap.alloc(a);
        const scratch = try a.alloc(u8, o.limits.markup);
        return .{
            .arena = arena,
            .catalog = o.catalog,
            .loc_table = o.loc_table,
            .entries = o.table,
            .kinds = kinds,
            .by_name = by_name,
            .by_subject = by_subject,
            .loc_ids = loc_ids,
            .limits = limits,
            .names = o.names,
            .ctx = o.ctx,
            .strategy = o.strategy,
            .buffers = buffers,
            .scratch = scratch,
            .cap = cap,
        };
    }

    pub fn deinit(kw: *Keywords) void {
        kw.arena.deinit();
        kw.* = undefined;
    }

    /// The next language of the same bake: its loc ids are the ones `init` found. Call it before the next card opens.
    pub fn setCatalog(kw: *Keywords, catalog: *const loc.Catalog) void {
        kw.catalog = catalog;
    }

    // ── lookups ──────────────────────────────────────────────────────────────────────────────

    /// The entry of a kind and name, or null.
    pub fn find(kw: *const Keywords, k: u16, name: []const u8) ?*const Entry {
        const i = kw.indexOfName(k, name) orelse return null;
        return &kw.entries[i];
    }

    /// The entry a subject shows, or null.
    pub fn entryOf(kw: *const Keywords, s: Subject) ?*const Entry {
        const i = kw.indexOfSubject(s) orelse return null;
        return &kw.entries[i];
    }

    /// The subject a text mark names (`kw:burn`), or null for a mark that is no entry.
    pub fn subjectOfMark(kw: *const Keywords, mark: []const u8) ?Subject {
        const colon = std.mem.indexOfScalar(u8, mark, ':') orelse return null;
        for (kw.kinds) |k| if (std.mem.eql(u8, k.prefix, mark[0..colon])) {
            const e = kw.find(k.kind, mark[colon + 1 ..]) orelse return null;
            return e.subject();
        };
        return null;
    }

    fn indexOfName(kw: *const Keywords, k: u16, name: []const u8) ?usize {
        var lo: usize = 0;
        var hi: usize = kw.by_name.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const e = &kw.entries[kw.by_name[mid]];
            const order = if (e.kind != k) std.math.order(e.kind, k) else std.mem.order(u8, e.name, name);
            switch (order) {
                .lt => lo = mid + 1,
                .gt => hi = mid,
                .eq => return kw.by_name[mid],
            }
        }
        return null;
    }

    fn indexOfSubject(kw: *const Keywords, s: Subject) ?usize {
        var lo: usize = 0;
        var hi: usize = kw.by_subject.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const e = kw.entries[kw.by_subject[mid]].subject();
            const order = if (e.kind != s.kind) std.math.order(e.kind, s.kind) else std.math.order(e.id, s.id);
            switch (order) {
                .lt => lo = mid + 1,
                .gt => hi = mid,
                .eq => return kw.by_subject[mid],
            }
        }
        return null;
    }

    fn kindInfo(kw: *const Keywords, k: u16) *const Kind {
        return kindIn(kw.kinds, k).?;
    }

    // ── setup ────────────────────────────────────────────────────────────────────────────────

    /// Gives the controls their cards, with this module's fill, links and link-name callbacks. The cards are instances of the default
    /// card (`ui/KeywordCard.ui.zon`) or a reskin of it: each needs `Title`, may have `Body` and `Row1` to `Row3`. Call it again
    /// after a hot reload.
    pub fn attach(kw: *Keywords, c: *Controls, o: AttachOptions) Error!void {
        if (o.cards.len == 0 or o.cards.len > tips.max_cards) return error.InvalidValue;
        const rt = &c.screen.runtime;
        var nodes: [tips.max_cards]CardNodes = @splat(.{});
        for (o.cards, 0..) |card, i| {
            const n = &nodes[i];
            n.title = rt.findFrom(card, "Title") orelse return error.UnknownNode;
            n.body = rt.findFrom(card, "Body") orelse 0;
            for (row_names, &n.rows, &n.labels) |name, *row, *label| {
                row.* = rt.findFrom(card, name) orelse continue;
                label.* = rt.findFrom(row.*, "Label") orelse row.*;
                try c.screen.node(label.*).reserveText(96, null);
            }
        }
        try c.screen.reserveRichText(kw.cap.text * 4, kw.cap);
        try c.setTooltipCards(o.cards, .{ .ctx = kw, .fill = fillCard, .links = cardLinks, .link = markSubject, .limits = kw.limits }, o.session);
        kw.cards = nodes;
    }

    /// Makes every `<link=...>` in the text node a source: a mark that names an entry opens its card on hover, tap or long-press.
    pub fn text(kw: *Keywords, c: *Controls, node: Id) Error!void {
        try c.setTooltipSource(node, .{ .text_links = true, .strategy = kw.strategy });
    }

    /// Makes the node a source of the entry the subject names (a stat chip, an item slot).
    pub fn source(kw: *Keywords, c: *Controls, node: Id, subject: Subject) Error!void {
        if (kw.entryOf(subject) == null) return error.InvalidValue;
        try c.setTooltipSource(node, .{ .subject = subject, .strategy = kw.strategy });
    }

    // ── callbacks ────────────────────────────────────────────────────────────────────────────

    fn self(ctx: ?*anyopaque) *Keywords {
        return @ptrCast(@alignCast(ctx.?));
    }

    fn markSubject(ctx: ?*anyopaque, name: []const u8) ?Subject {
        return self(ctx).subjectOfMark(name);
    }

    /// The "See also" links of an entry: its targets in `<Table>.links.json` that are entries.
    fn cardLinks(ctx: ?*anyopaque, subject: Subject, out: *tips.LinkList) void {
        const kw = self(ctx);
        const e = kw.entryOf(subject) orelse return;
        const targets = kw.catalog.linkTargets(kw.loc_table, kw.kindInfo(e.kind).type_name, e.name) orelse return;
        for (0..targets.len) |i| {
            const t = targets.at(i);
            for (kw.kinds) |k| if (std.mem.eql(u8, k.type_name, t.type)) {
                if (kw.find(k.kind, t.id)) |target| out.add(target.subject());
            };
        }
    }

    fn fillCard(ctx: ?*anyopaque, c: *Controls, f: *tips.Fill) Error!void {
        const kw = self(ctx);
        const i = kw.indexOfSubject(f.subject) orelse return error.InvalidValue;
        const e = &kw.entries[i];
        if (kw.kindInfo(e.kind).fill) |custom| return custom(kw.ctx, c, f, e);
        const n = &kw.cards[f.depth];
        const ids = kw.loc_ids[i];
        try kw.setRich(c, n.title, e.icon, ids.title);
        if (n.body != 0) {
            if (ids.body) |body| try kw.setRich(c, n.body, "", body) else try c.screen.node(n.body).set(.text, .{ .literal = "" });
            f.text = n.body;
        }
        for (n.rows, n.labels, 0..) |row, label, r| {
            if (row == 0) continue;
            const has = r < f.links.len;
            try c.screen.node(row).set(.visible, has);
            if (!has) continue;
            f.rows[r] = row;
            var buf: [96]u8 = undefined;
            const target = kw.entryOf(f.links[r]);
            const title = if (target) |t| kw.catalog.plain(kw.loc_ids[kw.indexOfSubject(t.subject()).?].title) else "";
            const line = std.fmt.bufPrint(&buf, "> {s}", .{title}) catch buf[0..];
            try c.screen.node(label).set(.text, .{ .literal = line });
        }
    }

    /// Writes loc row `id` into a rich-text node. A markup that does not fit the buffers or names an unknown icon or style shows
    /// as plain text.
    fn setRich(kw: *Keywords, c: *Controls, node: Id, icon: []const u8, id: u32) Error!void {
        const markup = kw.catalog.markupOf(id);
        const src = if (icon.len == 0) markup else std.fmt.bufPrint(kw.scratch, "<icon={s}/> {s}", .{ icon, markup }) catch markup;
        var diag: ui.rich.Diagnostic = undefined;
        const args: ui.rich.Arguments = @splat(null);
        const handle = c.screen.node(node);
        if (ui.rich.parse(src, kw.names, args, kw.buffers, &diag)) |attrs| {
            try handle.setRich(attrs);
        } else |_| try handle.set(.text, .{ .literal = kw.catalog.plain(id) });
    }
};

fn kindIn(kinds: []const Kind, k: u16) ?*const Kind {
    for (kinds) |*p| if (p.kind == k) return p;
    return null;
}

fn lessByName(table: []const Entry, a: u16, b: u16) bool {
    const x = &table[a];
    const y = &table[b];
    if (x.kind != y.kind) return x.kind < y.kind;
    return std.mem.lessThan(u8, x.name, y.name);
}

fn lessBySubject(table: []const Entry, a: u16, b: u16) bool {
    const x = table[a].subject();
    const y = table[b].subject();
    if (x.kind != y.kind) return x.kind < y.kind;
    return x.id < y.id;
}

/// The loc ids of `<table>.<name>.title` and `.body`. A title is required, a body is not.
fn findText(catalog: *const loc.Catalog, table: []const u8, name: []const u8) InitError!LocIds {
    var buf: [192]u8 = undefined;
    const title_key = std.fmt.bufPrint(&buf, "{s}.{s}.title", .{ table, name }) catch return error.InvalidName;
    const title = catalog.find(title_key) orelse {
        std.log.warn("gk_tooltips: no loc row '{s}'", .{title_key});
        return error.MissingText;
    };
    const body_key = std.fmt.bufPrint(&buf, "{s}.{s}.body", .{ table, name }) catch return error.InvalidName;
    return .{ .title = title, .body = catalog.find(body_key) };
}
