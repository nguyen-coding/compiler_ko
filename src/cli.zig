//! CLI argument parsing and static texts (detail CLI.md).
const std = @import("std");

pub const version_str = "0.1.0";

pub const Command = union(enum) {
    run_file: []const u8,
    run_inline: []const u8,
    repl,
    build: []const u8,
    module_install: []const u8,
    module_list,
    module_search: []const u8,
    module_plugins,
    help,
    version,
    completion: []const u8,
    none,
    usage_error: []const u8,
};

pub fn parseArgs(args: []const []const u8) Command {
    if (args.len == 0) return .none;
    const first = args[0];
    if (std.mem.eql(u8, first, "--version")) return .version;
    if (std.mem.eql(u8, first, "--help") or std.mem.eql(u8, first, "-h")) return .help;
    if (std.mem.eql(u8, first, "--generate-completion")) {
        if (args.len < 2) return .{ .usage_error = "missing shell for --generate-completion" };
        return .{ .completion = args[1] };
    }
    if (std.mem.eql(u8, first, "module")) {
        if (args.len < 2) return .{ .usage_error = "missing module subcommand" };
        const sub = args[1];
        if (std.mem.eql(u8, sub, "install")) {
            if (args.len < 3) return .{ .usage_error = "missing library name for module install" };
            return .{ .module_install = args[2] };
        }
        if (std.mem.eql(u8, sub, "list")) return .module_list;
        if (std.mem.eql(u8, sub, "search")) {
            if (args.len < 3) return .{ .usage_error = "missing query for module search" };
            return .{ .module_search = args[2] };
        }
        if (std.mem.eql(u8, sub, "plugins")) return .module_plugins;
        return .{ .usage_error = "unknown module subcommand" };
    }
    if (std.mem.eql(u8, first, "run")) {
        if (args.len < 2) return .{ .usage_error = "missing file or code for run" };
        return .{ .run_inline = args[1] };
    }
    if (std.mem.eql(u8, first, "repl")) return .repl;
    if (std.mem.eql(u8, first, "build")) {
        if (args.len < 2) return .{ .usage_error = "missing file for build" };
        return .{ .build = args[1] };
    }
    if (std.mem.startsWith(u8, first, "-")) return .{ .usage_error = "unknown option" };
    return .{ .run_file = first };
}

pub fn printHelp(writer: *std.Io.Writer) !void {
    try writer.writeAll(
        "ko - the .ko language compiler\n" ++
        "\n" ++
        "Usage:\n" ++
        "  ko <file.ko>                Compile and run a .ko file\n" ++
        "  ko run <file.ko|code>       Run a file, or inline source code\n" ++
        "  ko repl                     Interactive session\n" ++
        "  ko build <file.ko>          Build a standalone executable in build/\n" ++
        "  ko module install <name>    Install a library from the Module Store\n" ++
        "  ko module list              List locally installed modules\n" ++
        "  ko module search <query>    Search the Module Store (JSON output)\n" ++
        "  ko module plugins           List plugin directories\n" ++
        "  ko --generate-completion <bash|zsh|fish>\n" ++
        "  ko --version                Print version\n" ++
        "  ko --help                   Print this help\n");
}

pub fn printUsage(writer: *std.Io.Writer) !void {
    try writer.writeAll("Usage: ko <file.ko> | ko run <file|code> | ko repl | ko build <file.ko> | ko module <install|list|search|plugins> | ko --help | ko --version\n");
}

pub fn printVersion(writer: *std.Io.Writer) !void {
    try writer.print("ko {s}\n", .{version_str});
}

pub fn completionScript(shell: []const u8, writer: *std.Io.Writer) !bool {
    if (std.mem.eql(u8, shell, "bash")) {
        try writer.writeAll("_ko() { cur=${COMP_WORDS[COMP_CWORD]}; COMPREPLY=( $(compgen -W 'run repl build module install list search plugins --help --version --generate-completion' -- $cur) ); }; complete -F _ko ko\n");
        return true;
    }
    if (std.mem.eql(u8, shell, "zsh")) {
        try writer.writeAll("#compdef ko\n_ko() { local -a cmds; cmds=(run repl build module); _describe 'command' cmds; }\ncompdef _ko ko\n");
        return true;
    }
    if (std.mem.eql(u8, shell, "fish")) {
        try writer.writeAll("complete -c ko -n '__fish_use_subcommand' -a 'run repl build module'\n" ++
            "complete -c ko -n '__fish_seen_subcommand_from module' -a 'install list search plugins'\n" ++
            "complete -c ko -l help -l version\n");
        return true;
    }
    return false;
}
