# Standalone Executable - Detail

Detailed companion to `SPECIFICATION.md` Section XVI (execution model, native linking) and XVII.2 (the `standalone.zig` file in the target tree), expanding the `ko build` section of `CLI.md`. This is the **target design** for the self-contained `.ko` artifact: the program is compiled ahead-of-time into a native binary linked together with the runtime library, with a footer at end of file carrying the full source text for diagnostics. The rules below are the implementation/testing standard; where the current packaging (copying the compiler binary and appending the source) differs from the target, that is stated openly under Responsible Functions. Related files: the `build` command and exit codes in `CLI.md`; diagnostic blocks with source locations in `STDERR.md`; native linking in `IR.md`/`ABI.md`; input limits in `INPUT.md`.

## Overview

A standalone artifact is **one single native executable file** containing the already-compiled program (machine code emitted by the backend and linked with the runtime library) - running it directly runs the program, with no `ko` binary and no accompanying `.ko` file required. Appended at the end of the file sits a **16-byte footer** (payload length + magic) after the entire embedded source, serving two roles: recognizing the artifact at startup, and supplying the source text again for diagnostic blocks (source line + span underline) when the program fails. `ko build` is the only command that creates artifacts; the original `ko` binary never carries a footer.

| Concept | What it is |
|---------|------------|
| Artifact | The native executable at `build/<stem>` - running it directly runs the compiled-in program |
| Payload | The full packed `.ko` source text, sitting right before the footer, read back only for diagnostics/provenance - never recompiled at run time |
| Footer | The last 16 bytes of the file: little-endian `u64` payload length + little-endian `u64` magic `0x4B4F5F5341414E44` (`KO_SSTAND`) |

## Syntax

- Packaging command: `ko build <file.ko>` - exactly one source-path operand; a missing operand is `UsageError [E2001]` exiting 1 like every CLI command (see `CLI.md`).
- Fixed output path `build/<file-name-without-.ko>` in the current directory (`ko build hello.ko` produces `build/hello`); the `build/` directory is created when absent. There is no output-path option in v1 (**settled design decision**) - rename the source file before building, or rename the artifact afterwards, for a different name.
- Artifact file layout in order: `<linked program machine code + runtime> <embedded source payload> <16-byte footer>`. The operating system loader ignores the tail appended after the executable image; only the artifact own self-reading code touches payload/footer.

### Examples

```bash
ko build hello.ko        # compile check + AOT compile + link + append footer
./build/hello            # runs the compiled-in program, ignoring all argv
./build/hello --help     # still runs the program on that stdin; --help does nothing
```

## Packaging and Startup Logic

Packaging (`ko build <file.ko>`) runs in exactly this order:

1. **Read the source:** read the whole source file from the operand; a read failure is `FileError [E2002]` with the path, exit 1, and no artifact is created. A source exceeding the CLI layer current read limit (10 MB) also stops at this step under the same `FileError` family with a shrink-the-file hint.
2. **Compile check:** run lex/parse and the target static checks over the whole source; a failure prints the `E0001` diagnostic block to stderr and exits 2. This step **never trial-runs the program** (no build-time side effects) per the decision in `CLI.md` - the current trial-run-before-packaging behavior is a point to fix.
3. **AOT compile and link:** the backend emits machine code for the program and links it with the runtime library into a complete executable image in memory; a link-step failure is `BuildFailed [E2007]`, exit 1.
4. **Append payload and footer:** append the full source text and then the 16-byte footer (little-endian payload length + magic) to the image tail; write the file to `build/<stem>` (creating or overwriting a same-named artifact) and set the executable permission through Zig file APIs where the platform supports it. Nothing reaches disk until every step above succeeded - a failed build creates no new artifact and leaves any previous artifact intact.
5. **Report:** print exactly one line `Built standalone: build/<stem>` to stdout and exit 0. Any other message (child processes, link details) appears only inside the explanation line of the `E2007` block on failure, never dumped raw to stdout/stderr (see `STDERR.md`).

Startup of every `ko` binary/artifact proceeds in exactly this order:

1. **Read the running file tail:** read the last 16 bytes of the currently running executable looking for the magic; no magic found means run as the ordinary `ko` compiler (every CLI command takes effect).
2. **A corrupt footer is a hard error (settled decision):** magic present at end of file but payload length zero or beyond the file size prints the `BuildFailed [E2007]` diagnostic block (explanation naming the executable file and footer condition) to stderr and exits 1 - never silently falls back to compiler mode as the current code does.
3. **A valid standalone:** a well-formed footer enters standalone mode and **ignores all argv** (see the next section) before any other command-line handling.
4. **Run the compiled-in program** of the artifact under the source name `<standalone>`; the program exit code passes straight through as the process exit code per the `CLI.md` table (including process-level code 5). The source payload stays in memory only so diagnostic blocks can quote source lines when needed.

## Passing Data to a Standalone Program

- **argv is completely ignored in v1 (settled decision):** a standalone program reads no command-line arguments through any mechanism - passing argv to it is not an error but has no effect, including compiler flags like `--help`/`--version` (they still run the embedded program).
- The `.ko` v1 language has no argv-reading mechanism: data enters a program (whether run via `ko` or standalone) through `<input>`/stdin per `INPUT.md`, through files the program opens itself via modules, or baked into the source at build time. An `<argv>` mechanism for later versions is its own future detail file (for example `ARGS.md`) when designed, and is out of scope here.
- **A standalone binary cannot act as a compiler (settled decision):** because it ignores argv and always runs its embedded program, it cannot invoke compile commands from inside itself (`build` producing nested artifacts, `run`, `module install`...). Every compile/packaging command must go through the original `ko` binary (the binary carrying no footer); consequently the "strip an old footer from the packaging base" problem does not exist in this AOT model - the linked image is always freshly produced by the backend, with no old payload to strip or append onto.

## Size Limits and Integrity

- The source payload is bounded by the packaging-step file-read limit (the current CLI layer 10 MB) and by backward tail reading at startup (the footer sits exactly in the last 16 bytes regardless of artifact size); apart from the footer matching the remaining file tail, the artifact itself imposes no total-size check.
- The source sits in the artifact as plain text right before the footer: **standalone is not source protection** - anyone holding the artifact file can extract and read the whole program. This is a distribution convenience design, not anti-reverse-engineering packaging.
- Appending payload/footer after the executable image invalidates any whole-file digital signature (where present); distribution channels requiring a whole-image signature must re-sign after packaging if they want to keep that route.

## Responsible Functions in src

- `src/main.zig` (current): the `STANDALONE_FOOTER_MAGIC` constant (467, `0x4B4F5F5341414E44`); `buildStandalone` (472, creates `build/`, copies the current compiler binary as the base (512 MB read limit), appends source + the 16-byte little-endian footer (516-520), shells out to `chmod +x` best-effort, then prints `Built standalone: {s}` to stdout (529)); `readStandaloneSource` (537, reads the whole running executable then checks >= 16 bytes, magic in the last 8 bytes, payload length non-zero and within the file - otherwise treated as the ordinary compiler); standalone entry before all argv handling (197-202, runs `executeCode` under the source name `<standalone>`); the current `ko build` route trial-runs the program before packaging (around 355-372). `readSourceFile` applies the 10 MB source read limit.
- Target: `src/cli.zig` (the `build` dispatch and the startup entry), `src/backend/standalone.zig` (footer write/read per the SPEC XVII.2 layout), `src/backend/codegen.zig` (the AOT link step producing the base image instead of copying the compiler binary).
- **Known sync notes:** the current packaging copies the compiler binary and re-executes the embedded source at run time, while this file target is an AOT-linked binary (payload retained only for diagnostics) with a corrupt footer as a hard exit-1 error - both differences are target implementation work, not a description of today's behavior.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| `FileError [E2002]` | The `ko build` source file cannot be read (missing, no permission, a directory) or exceeds the read size limit | CLI, exit 1, no artifact created |
| `SyntaxError [E0001]` | The packaging step-2 compile check fails; the diagnostic block prints exactly as for a file run | Compile time, exit 2, no new artifact, previous artifact intact |
| `BuildFailed [E2007]` | The AOT link step fails; writing the `build/<stem>` file fails (unwritable output directory...) | CLI, exit 1 |
| `BuildFailed [E2007]` at startup | The artifact carries valid magic at end of file but payload length zero, beyond the file size, or truncated | Startup, exit 1, neither the program nor the CLI runs |
| Embedded program errors | The compiled-in program fails at run time / process level exactly as when run via `ko` | Per the `CLI.md` exit-code table (3/4/5), diagnostics under the `<standalone>` source name |

## Worked Example

```bash
ko build hello.ko
# Built standalone: build/hello

./build/hello
# Hello

./build/hello --help < in.txt
# Hello        (argv ignored; in.txt is stdin for <input> if the program reads)

cp build/hello /tmp/x && printf 'tampered' >> /tmp/x && /tmp/x
# BuildFailed [E2007]
#     = corrupt standalone footer in '/tmp/x': payload length does not match file size
#     = hint: rebuild the artifact with 'ko build hello.ko' using the original ko binary
```

Expected result: the build prints exactly one line on stdout and exits 0; the artifact runs directly with no `ko` needed; extra argv is simply ignored; an artifact with extra bytes appended so the magic no longer sits in the last 16 bytes starts as the ordinary compiler, while magic still at the end but with a payload length mismatching the file size exits 1 with the `E2007` block above.

## Known Limitations

- One artifact carries exactly one program; there is no run-time program selection (no subcommands inside a standalone), and no way for an artifact to call the compiler back or package another artifact.
- No optional output path, no payload compression, and no source protection per the Size Limits and Integrity section; a different artifact name than `build/<stem>` is applied manually after building.
- The footer checks only length/magic agreement and carries no checksum: editing the payload while keeping its length lets the artifact start anyway (in the AOT target the payload affects only diagnostic source lines).

## Test Checklist

1. Packaging: `ko build <file.ko>` produces exactly `build/<stem>` with a valid footer (magic + length in the last 16 bytes), prints `Built standalone: build/<stem>` to stdout exiting 0; building never trial-runs the program (no side effects) and a failed build neither creates nor modifies the artifact.
2. Startup: a footer-less binary runs every CLI command; a valid artifact ignores all argv (including `--help`) and runs the compiled-in program with the `CLI.md` table exit code; diagnostic source name is `<standalone>` with source lines quoted correctly from the payload.
3. Corrupt footer: an artifact with magic present but payload length zero/beyond size/truncated prints the `E2007` block to stderr and exits 1, running neither the program nor the CLI.
4. Data passing: a program reading stdin via `<input>` receives data identically under `ko` and standalone runs; passing argv changes no behavior and raises no error.
5. No self-hosting: invoking `build` through a standalone artifact has no compile effect at all (argv ignored); every new packaging starts from the original footer-less `ko` binary.