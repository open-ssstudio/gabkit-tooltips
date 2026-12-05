# gabkit-tooltips

Keyword, stat and item tooltips for games built on [GabKit](https://github.com/gabins123). It is game-side code beside GabKit, not
inside it. Module `gk_tooltips`. It sits on GabKit's global tooltip (U12 in `docs/ui-stack.md`): it adds no input, placement or card
logic, only the data side. Titles and bodies come from a loc table, links between keywords from the loc link file, and a mark in any
text opens a card.

**Status:** built for GabKit 0.2.0 (needs `Hooks.link`, `SourceInfo.text_links`, `Fill.text`, `Screen.linkRect` and `Screen.linkRects`, `gabkit_host.uiDependency`, GKIT-115.14).
Zig 0.17.1.

## What a game writes

1. A table of entries in Zig, read when the game compiles:

```zig
const tips = @import("gk_tooltips");

const Stat = enum(u32) { crit = 11 };
const table = [_]tips.Entry{
    .{ .name = "burn", .icon = "fire" },                                  // kind keyword (1), id a hash of the name
    .{ .name = "poison" },
    .{ .name = "crit", .kind = tips.kind.stat, .id = @intFromEnum(Stat.crit) },
    .{ .name = "ember", .kind = tips.kind.item, .id = 5 },
};
comptime { tips.check(&table); } // no empty name, no duplicate, no shared subject
```

2. Rows in a loc table (Lokate's GabKit output), `Keywords` by default. The key is `<name>.title` and `<name>.body`; the body is optional:

```
Key,en
burn.title,Burn
burn.body,"Deals damage every turn. Stacks with <link=kw:poison>Poison</link>."
```

3. Links between entries in the existing `Keywords.links.json`. They become the "See also" rows of a card. The `type` is the kind name:
`keyword`, `stat`, `item`, or the game's own.

```json
{ "version": 1, "entries": [ { "source": { "type": "keyword", "id": "burn" }, "targets": [ { "type": "stat", "id": "crit" } ] } ] }
```

4. A mark in any text, `<link=kw:burn>Burn</link>`. The part before the colon is the kind's prefix: `kw`, `stat`, `item`. The loc bake
already checks that a translation keeps every link of its source. A link whose name is not an entry (`<link=help>`) opens nothing.

5. The card. Copy `ui/KeywordCard.ui.zon` into the game's UI project and reskin it (layout, tints, styles, sprite). It must keep `Title`
and `Body` (rich text) and may have `Row1` to `Row3` (each with a `Label`) as direct children. Instance it once per card depth as the
last children of the screen root, hidden. The default card uses the styles `tip_title` and `tip_body` and the texture `white.png`.

## What a game calls

```zig
var kw = try tips.Keywords.init(gpa, .{ .table = &table, .catalog = &catalog, .names = rich_names });
defer kw.deinit();
try kw.attach(&controls, .{ .cards = &.{ card0, card1, card2 } }); // setTooltipCards with this module's fill, links and link names
try kw.text(&controls, body_node);                                 // every <link=kw:..> in it opens a card
try kw.source(&controls, chip_node, .{ .kind = tips.kind.stat, .id = @intFromEnum(Stat.crit) });
```

- `Keywords` must stay where it is once `attach` has run: the callbacks hold its address.
- A card's body is a text too: its links open the next card (depth 3 by default), with GabKit's rules (no card twice in a chain).
- A language switch of the same loc bake: `try kw.setCatalog(&controls, &other)`. The loc ids are shared by the catalogs of one bake, so
  a catalog of another one is refused (`error.SchemaMismatch`). The open cards close and open again in the new language.
- Icons: `.icon = "fire"` writes `<icon=fire/>` before the title, so the game's `rich.Names` must have it (at most `max_icon_name`
  bytes). `init` and `setCatalog` parse every title and body once, and a text the buffers cannot hold (`error.TextTooLong`), that
  names an unknown icon or style or is no valid markup (`error.BadMarkup`), or an icon name that is too long (`error.IconTooLong`) is
  an error with the entry named in the log. A card never shows a text that was cut or turned into plain text. Tune the buffers with
  `Options.limits`. A table of more than 65535 entries is `error.TooManyEntries`.
- A row's "See also" label is cut at a whole character when its title is longer than the label (96 bytes).
- Placement: `Options.strategy` (default `.below`) is used by `text` and `source`. Everything else is `AttachOptions.session`
  (`tooltips.Options`: gap, margin, dwell times).
- Text with `{0}` arguments is not supported in a keyword body.

### Kinds of the game's own

Built-in kinds are `kind.keyword` 1, `kind.stat` 2 and `kind.item` 3. A game's own kinds start at `kind.first_game` (256) and come
with a prefix, a link-file type name and optionally their own fill:

```zig
fn fillPerk(ctx: ?*anyopaque, c: *kit.Controls, f: *tips.Fill, entry: *const tips.Entry) kit.controls.Error!void { ... }
.kinds = &.{.{ .kind = 256, .prefix = "perk", .type_name = "perk", .fill = fillPerk, .max_depth = 1 }},
```

The fill gets the session's `Fill`: write the card, name the link rows in `f.rows`, and set `f.text` to a body text whose links should drill.
The default card is blank when the fill is called (empty title and body, rows hidden), so a fill sets only what it uses.

## Cost

`init` allocates its tables and parse buffers once. A link name, a subject and a loc row are a binary search or an id saved at `init`:
an event or a card fill allocates nothing once the screen's text storage is warm (`test "no allocation once warm"`). No clock, no `Rng`.

## Build and check

GabKit is a path dependency for now (`build.zig.zon`: `../gabkit-w3-tips` and its `/host`). These paths will move to a GabKit tag (or the
release branch checkout) once the core changes are released; a game pins GabKit the way its own `build.zig.zon` does, then adds this repo with `zig fetch --save <url>` (or a path) and in its `build.zig`:

```zig
const tooltips = b.dependency("gabkit_tooltips", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("gk_tooltips", tooltips.module("gk_tooltips"));
```

The extension takes `gk_ui`, `gk_ui_controls` and `gk_ui_text` from the host package (`host.module("gk_host").import_table`), and the UI
bake dependency from `gabkit_host`'s `uiDependency`, so the game, the host and this module share one of each and no option is repeated
here. Pin both GabKit packages (`gabkit`, `gabkit_host`) to one tag.

```bash
zig build test                          # lookups, init errors, cards, drilling, touch, languages, zero allocation
zig build demo                          # window
zig build demo -- --shot FILE.png       # offscreen frame
zig build demo -- --check               # headless
```
