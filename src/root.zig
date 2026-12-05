//! `gk_tooltips`: keyword, stat and item tooltips for GabKit games. See README.md.
const keywords = @import("keywords.zig");

pub const Keywords = keywords.Keywords;
pub const Entry = keywords.Entry;
pub const Kind = keywords.Kind;
pub const KindFill = keywords.KindFill;
pub const Limits = keywords.Limits;
pub const Options = keywords.Options;
pub const AttachOptions = keywords.AttachOptions;
pub const InitError = keywords.InitError;
pub const TextError = keywords.TextError;
pub const CatalogError = keywords.CatalogError;
pub const max_icon_name = keywords.max_icon_name;
pub const rowLine = keywords.rowLine;
pub const Error = keywords.Error;
pub const Subject = keywords.Subject;
pub const Strategy = keywords.Strategy;
pub const kind = keywords.kind;
pub const check = keywords.check;

test {
    _ = @import("keywords_test.zig");
}
