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

/// Sizes of the markup buffers behind a card's title and body. `init` and `setCatalog` parse every title and body into them and
/// refuse one that does not fit (`error.TextTooLong`), so no card ever shows a text that was cut or changed.
pub const Limits = struct {
    /// Bytes of one title or body, with its icon mark.
    markup: usize = 768,
    /// Style runs, which every tag adds one of.
    runs: usize = 48,
    objects: usize = 8,
    links: usize = 8,
};

/// What is wrong with a title or body. Each is logged with the entry it is about.
pub const TextError = error{
    /// The text, with its icon mark, does not fit `Limits` (bytes, runs, objects or links).
    TextTooLong,
    /// The markup does not parse, or names an icon or style that `Options.names` does not have.
    BadMarkup,
    /// An entry's icon name is longer than `max_icon_name` bytes.
    IconTooLong,
};

pub const InitError = error{ OutOfMemory, InvalidKind, UnknownKind, InvalidName, DuplicateEntry, MissingText, TooManyEntries } || TextError;

/// What `Keywords.setCatalog` refuses: a catalog from another bake, or a text that does not fit.
pub const CatalogError = error{SchemaMismatch} || TextError || Error;

/// The longest icon name an entry may have, in bytes.
pub const max_icon_name = 64;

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
        // Each pair costs a name comparison, each entry a hash and a scan of its name.
        var longest: usize = 0;
        for (table) |e| longest = @max(longest, e.name.len);
        @setEvalBranchQuota(10_000 + table.len * (longest + 8) * 64 + table.len * table.len * (longest + 8) * 4);
        var subjects: [table.len]Subject = undefined;
        for (table, &subjects) |e, *slot| slot.* = e.subject();
        for (table, 0..) |a, i| {
            if (!validName(a.name)) @compileError("tooltips: bad entry name '" ++ a.name ++ "'");
            for (table[0..i], subjects[0..i]) |b, other| {
                if (a.kind == b.kind and std.mem.eql(u8, a.name, b.name)) @compileError("tooltips: entry '" ++ a.name ++ "' is listed twice");
                if (subjects[i].kind == other.kind and subjects[i].id == other.id) @compileError("tooltips: entries '" ++ a.name ++ "' and '" ++ b.name ++ "' share a subject");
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
    /// The subject of each entry, saved so a lookup never hashes a name.
    subjects: []const Subject,
    /// Entry indexes sorted by (kind, name), and by subject.
    by_name: []const u16,
    by_subject: []const u16,
    /// The loc schema of the catalog `init` got; `setCatalog` takes only catalogs of the same one.
    schema: u64,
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

        if (o.table.len > std.math.maxInt(u16)) return error.TooManyEntries;
        const loc_ids = try a.alloc(LocIds, o.table.len);
        const subjects = try a.alloc(Subject, o.table.len);
        for (o.table, subjects, loc_ids) |e, *subject, *ids| {
            if (!validName(e.name)) return error.InvalidName;
            _ = kindIn(kinds, e.kind) orelse return error.UnknownKind;
            subject.* = e.subject();
            ids.* = try findText(o.catalog, o.loc_table, e.name);
        }

        const by_name = try a.alloc(u16, o.table.len);
        const by_subject = try a.alloc(u16, o.table.len);
        for (by_name, by_subject, 0..) |*n, *s, i| {
            n.* = @intCast(i);
            s.* = @intCast(i);
        }
        std.mem.sort(u16, by_name, o.table, lessByName);
        std.mem.sort(u16, by_subject, subjects, lessBySubject);
        // Sorted, a duplicate is next to its twin.
        for (by_name[0..by_name.len -| 1], by_name[@min(1, by_name.len)..]) |x, y| {
            if (o.table[x].kind == o.table[y].kind and std.mem.eql(u8, o.table[x].name, o.table[y].name)) return error.DuplicateEntry;
        }
        for (by_subject[0..by_subject.len -| 1], by_subject[@min(1, by_subject.len)..]) |x, y| {
            if (subjects[x].kind == subjects[y].kind and subjects[x].id == subjects[y].id) return error.DuplicateEntry;
        }

        const cap: ui.rich.Capacity = .{ .text = o.limits.markup, .runs = o.limits.runs, .styles = o.limits.runs, .objects = o.limits.objects, .links = o.limits.links, .slots = 0, .depth = o.limits.runs };
        // Everything is allocated before `arena` is copied into the result.
        const buffers = try cap.alloc(a);
        const scratch = try a.alloc(u8, o.limits.markup);
        try checkTexts(o.catalog, o.table, loc_ids, o.names, buffers, scratch);
        return .{
            .arena = arena,
            .catalog = o.catalog,
            .loc_table = o.loc_table,
            .entries = o.table,
            .kinds = kinds,
            .subjects = subjects,
            .by_name = by_name,
            .by_subject = by_subject,
            .schema = o.catalog.schemaHash(),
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

    /// Switches to the next language of the same bake, whose loc ids are the ones `init` found. A catalog of another bake is
    /// refused (`error.SchemaMismatch`), and so is one with a title or body that does not fit `Limits`; the old language stays
    /// then. The open cards close, so they open again in the new language.
    pub fn setCatalog(kw: *Keywords, c: *Controls, catalog: *const loc.Catalog) CatalogError!void {
        if (catalog.schemaHash() != kw.schema) {
            std.log.warn("gk_tooltips: the catalog is from another loc bake", .{});
            return error.SchemaMismatch;
        }
        try checkTexts(catalog, kw.entries, kw.loc_ids, kw.names, kw.buffers, kw.scratch);
        kw.catalog = catalog;
        try c.closeTooltips();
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
            const e = kw.subjects[kw.by_subject[mid]];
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
        try c.setTooltipSource(node, .{ .subject = tips.no_subject, .text_links = true, .strategy = kw.strategy });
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
        const n = &kw.cards[f.depth];
        if (kw.kindInfo(e.kind).fill) |custom| {
            // The card may still show the last subject: its own fill starts from a blank default card.
            try c.screen.node(n.title).set(.text, .{ .literal = "" });
            if (n.body != 0) try c.screen.node(n.body).set(.text, .{ .literal = "" });
            for (n.rows) |row| if (row != 0) try c.screen.node(row).set(.visible, false);
            return custom(kw.ctx, c, f, e);
        }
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
            var buf: [row_label_bytes]u8 = undefined;
            const target = kw.entryOf(f.links[r]);
            const title = if (target) |t| kw.catalog.plain(kw.loc_ids[kw.indexOfSubject(t.subject()).?].title) else "";
            try c.screen.node(label).set(.text, .{ .literal = rowLine(&buf, title) });
        }
    }

    /// Writes loc row `id` into a rich-text node, after the icon when there is one. `init` and `setCatalog` parsed it already, so an
    /// error here means the names or buffers changed under them.
    fn setRich(kw: *Keywords, c: *Controls, node: Id, icon: []const u8, id: u32) Error!void {
        const attrs = richOf(kw.catalog.markupOf(id), icon, "card", kw.names, kw.buffers, kw.scratch) catch return error.InvalidValue;
        try c.screen.node(node).setRich(attrs);
    }
};

/// Bytes of a card row's label: "> " and the target's title.
const row_label_bytes = 96;

/// "> " and `title`, cut at the last whole character that fits `buf`.
pub fn rowLine(buf: []u8, title: []const u8) []const u8 {
    const prefix = "> ";
    @memcpy(buf[0..prefix.len], prefix);
    const room = buf.len - prefix.len;
    var n = @min(title.len, room);
    // A byte that starts no character (10xxxxxx) belongs to the one before it: cut before that character.
    while (n > 0 and n < title.len and title[n] & 0xC0 == 0x80) n -= 1;
    @memcpy(buf[prefix.len..][0..n], title[0..n]);
    return buf[0 .. prefix.len + n];
}

/// Parses `markup`, behind an icon mark when `icon` is not empty.
fn richOf(markup: []const u8, icon: []const u8, what: []const u8, names: ui.rich.Names, buffers: ui.rich.Buffers, scratch: []u8) TextError!ui.rich.Attributed {
    if (icon.len > max_icon_name) return error.IconTooLong;
    const src = if (icon.len == 0) markup else std.fmt.bufPrint(scratch, "<icon={s}/> {s}", .{ icon, markup }) catch {
        std.log.warn("gk_tooltips: the {s} '{s}' with its icon is longer than Limits.markup", .{ what, markup });
        return error.TextTooLong;
    };
    var diag: ui.rich.Diagnostic = undefined;
    const args: ui.rich.Arguments = @splat(null);
    return ui.rich.parse(src, names, args, buffers, &diag) catch |err| switch (err) {
        error.NoSpace => {
            std.log.warn("gk_tooltips: the {s} '{s}' does not fit Limits (text, runs, objects or links)", .{ what, markup });
            return error.TextTooLong;
        },
        error.InvalidMarkup => {
            std.log.warn("gk_tooltips: the {s} '{s}' is not valid markup (offset {d}: {s})", .{ what, markup, diag.offset, @tagName(diag.reason) });
            return error.BadMarkup;
        },
    };
}

/// Parses every title (behind its icon) and body once, so a card never meets a text that does not fit.
fn checkTexts(catalog: *const loc.Catalog, entries: []const Entry, loc_ids: []const LocIds, names: ui.rich.Names, buffers: ui.rich.Buffers, scratch: []u8) TextError!void {
    for (entries, loc_ids) |e, ids| {
        _ = try richOf(catalog.markupOf(ids.title), e.icon, e.name, names, buffers, scratch);
        if (ids.body) |body| _ = try richOf(catalog.markupOf(body), "", e.name, names, buffers, scratch);
    }
}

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

fn lessBySubject(subjects: []const Subject, a: u16, b: u16) bool {
    const x = subjects[a];
    const y = subjects[b];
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
