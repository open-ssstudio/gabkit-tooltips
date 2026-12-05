const std = @import("std");
const gabkit_build = @import("gabkit");
const host_build = @import("gabkit_host");

/// Module `gk_tooltips`: keyword, stat and item tooltips on GabKit's global tooltip (`gk_ui_controls`). It imports GabKit's `gk_ui`,
/// `gk_ui_controls` and `gk_loc` only, so it compiles for every target GabKit does. The default card lives in `ui/KeywordCard.ui.zon`:
/// copy it into the game's UI project (README.md). `zig build test` runs the unit tests (needs the host package for a text engine),
/// `zig build demo` the window, `zig build demo -- --shot FILE.png` renders a frame offscreen.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const gabkit = b.dependency("gabkit", .{ .target = target, .optimize = optimize });
    // `gk_ui`, `gk_ui_controls` and the text engine come from the same `gabkit_ui` instance the host package builds from, so the host,
    // the controls and this module share one of each, whatever options the host package uses. (`gk_host` imports `gk_ui_controls`
    // only when agent control is on, so its import table is no place to look in a release build.)
    const host = b.dependency("gabkit_host", .{ .target = target, .optimize = optimize });
    const host_module = host.module("gk_host");
    const ui = host_build.uiDependency(host, target, optimize);
    const gk_ui = ui.module("gk_ui");
    const gk_ui_controls = ui.module("gk_ui_controls");
    const gk_ui_text = ui.module("gk_ui_text");
    const tips = b.addModule("gk_tooltips", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "gk_ui", .module = gk_ui },
            .{ .name = "gk_ui_controls", .module = gk_ui_controls },
            .{ .name = "gk_loc", .module = gabkit.module("gk_loc") },
        },
    });

    // The fixtures: the keyword loc table (Lokate's GabKit output) and the UI project (the default card beside the demo screen).
    const strings = gabkit_build.addLocCatalog(b, gabkit, .{ .source = b.path("demo/loc"), .fallback = .source, .missing = .err, .quiet = true });
    // A catalog of another bake (another table), which `setCatalog` must refuse.
    const other = gabkit_build.addLocCatalog(b, gabkit, .{ .source = b.path("test/loc"), .fallback = .source, .missing = .err, .quiet = true });
    const project = b.addWriteFiles();
    _ = project.addCopyDirectory(b.path("ui"), ".", .{});
    _ = project.addCopyDirectory(b.path("demo/ui"), ".", .{});
    const bake = host_build.gabkit_ui_build.addUiBake(b, ui, .{ .project = project.getDirectory(), .out_name = "demo.uib" });

    const demo_imports: []const std.Build.Module.Import = &.{
        .{ .name = "gk_host", .module = host_module },
        .{ .name = "gk_ui", .module = gk_ui },
        .{ .name = "gk_ui_controls", .module = gk_ui_controls },
        .{ .name = "gk_loc", .module = gabkit.module("gk_loc") },
        .{ .name = "gk_tooltips", .module = tips },
    };

    const test_step = b.step("test", "Run the gk_tooltips tests");
    const test_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "gk_ui", .module = gk_ui },
            .{ .name = "gk_ui_controls", .module = gk_ui_controls },
            .{ .name = "gk_ui_text", .module = gk_ui_text },
            .{ .name = "gk_loc", .module = gabkit.module("gk_loc") },
        },
    });
    test_module.addAnonymousImport("demo.uib", .{ .root_source_file = bake.uib });
    test_module.addAnonymousImport("en.gkloc", .{ .root_source_file = strings.directory.path(b, "en.gkloc") });
    test_module.addAnonymousImport("fr.gkloc", .{ .root_source_file = strings.directory.path(b, "fr.gkloc") });
    test_module.addAnonymousImport("other.gkloc", .{ .root_source_file = other.directory.path(b, "en.gkloc") });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = test_module })).step);

    const demo = b.addExecutable(.{ .name = "tooltips-demo", .root_module = b.createModule(.{
        .root_source_file = b.path("demo/demo.zig"),
        .target = target,
        .optimize = optimize,
        .imports = demo_imports,
    }) });
    demo.root_module.addAnonymousImport("demo.uib", .{ .root_source_file = bake.uib });
    demo.root_module.addAnonymousImport("en.gkloc", .{ .root_source_file = strings.directory.path(b, "en.gkloc") });
    demo.root_module.addAnonymousImport("white.png", .{ .root_source_file = b.path("demo/ui/white.png") });
    b.installArtifact(demo);
    const run = b.addRunArtifact(demo);
    run.addPassthruArgs();
    run.setCwd(b.path("."));
    b.step("demo", "Run the keyword tooltip demo: demo -- [--shot FILE.png] [--check]").dependOn(&run.step);
}
