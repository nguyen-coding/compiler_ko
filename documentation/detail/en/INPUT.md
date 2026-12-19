# Data Input - Detail

Detailed companion to `SPECIFICATION.md` Section IV.4 (data input structure). This is the **target design** for `.ko` input (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: overall file organization in `file-organization.md`; the output system in `PRINT.md`; the type system in `TYPE.md`.

## Overview

The input system reads **one line** from stdin per call and always attaches the result to an explicit target. There are three syntax forms:

| Form | Syntax | Prompt before reading | Data target |
|------|--------|----------------------|-------------|
| 1. Prompt only | `<input>("<prompt>")` | Yes | Nothing stored (read and discarded) |
| 2. Read into a declared variable | `<input>(<variable name>)` | No | An existing variable, overwritten |
| 3. Prompt + read into a new variable | `<input>("<prompt>")&=<type>(<init>)~<name>` | Yes | A new variable declared right at the statement |

- **Design decision:** `<input>` is a **statement**, not an expression. There is no `int(<input>(...))~x` form and no assigning `<input>`'s return value - to read into a different type than `string`, declare the target with exactly that type in form 2 or 3.
- Each `<input>` reads exactly **one line**: data ends at the LF newline; a trailing CRLF pair counts as a single terminator and is removed. The line content (including leading/trailing spaces) is preserved verbatim for a `string` target.
- Target state after a successful read: the variable holds the newly read value (parsed per the target type), overwriting any previous value. A failed read (`EndOfInput`/`ParseError`) leaves a form-2 target at its **previous value**, and creates no variable for form 3.

### Minimal Example

```ko
<input>("Enter info: \n")
string("")~x
<input>(x)
<input>("Enter name: \n")&=string("")~name
<printf>^("Hello, {name}\n")
```

With sample input of three lines `abc`, `second line`, `Phong`, the output is `Hello, Phong` (the first line is read and discarded by form 1, the second line goes into `x`, the third into `name`).

## Form 1: Prompt Only - `<input>("<prompt>")`

### Syntax

- The prompt is a string literal inside the parentheses after `<input>`, placed right before the statement's closing parenthesis; there is no second argument.

### Execution Logic

- Prints the prompt to stdout (escapes processed like `<printf>`, see Prompt), flushes output, then reads one line from stdin and **discards the result**.
- Used when only a prompt display plus one confirmation line is needed (e.g. a "press Enter" screen), or to synchronize an interactive input stream.
- EOF before reading any character raises `EndOfInput` like every other read (EOF section).

### Example

```ko
<input>("Press Enter to continue...\n")
<printf>^("Continue\n")
```

## Form 2: Read Into a Declared Variable - `<input>(<variable name>)`

### Syntax

- The argument is a **variable name** (identifier) declared earlier, without quotation marks: `<input>(x)` differs from `<input>("x")` (the latter is a prompt reading the letter x, form 1).
- The variable target's type decides how the read data is parsed (Reading by Target Type section).

### Example

```ko
string("")~line
<input>(line)
<printf>^("You typed: {line}\n")
int(0)~age
<input>(age)
```

### Execution Logic

- Reads one line, parses it per the target variable's current type, then overwrites that variable. Overwriting needs no `<now>` because `<input>(...)` is itself a conditional assignment.
- A variable that was never declared (the argument name does not exist in scope): a name error `NameError`, like reading an undeclared variable; no implicit new variable is created.
- A variable currently `null`/`none`: **design decision:** the target must hold a **concrete type** for the data to be parsed against - reading into a `null` variable is `TypeError`, reading into a `none` variable is `TypeError` (immutable, see TYPE.md). To read into a not-yet-typed variable, declare it first with a placeholder value of exactly the target type: `int(0)~age` then `<input>(age)`, or use form 3.

### Errors That Can Occur

- `NameError`: the target variable name does not exist.
- `TypeError`: the target is `null`/`none`, or the target is a type that cannot be read directly (tuple/dict/class instance - see Reading by Target Type).
- `EndOfInput` / `ParseError`: see the EOF section and error table.

## Form 3: Prompt + Read Into a New Variable - `<input>("<prompt>")&=<type>(<init>)~<name>`

### Syntax

- The prompt sits inside `<input>(...)`; immediately after the closing `)` comes the `&=` operator followed by a complete variable declaration `<type>(<init>)~<name>` - this is a complete declaration statement, and the variable is created right at this point.
- The `<init>` part inside the declaration's parentheses is a **placeholder value** (the `string("")` pattern in SPEC IV.4): this value is not used as data, it only carries the declared type. **Design decision:** the placeholder must still be a syntactically valid expression of that type (`string("")`, `int(0)`, `freal(0.0)`, `booling(\False\)`), but the variable's final result is always the read data.
- Omitting `&=` when a new variable plus prompt is wanted is a syntax error; placing `&=` after form 2 (`<input>(x)&=...`) is also a syntax error.

### Example

```ko
<input>("Enter name: \n")&=string("")~name
<input>("Age: ")&=int(0)~age
<input>("Score: ")&=freal(0.0)~score
<printf>^("{name} - {age} - {score}\n")
```

With sample input `Phong` / `42` / `9.5`, the final printed line is `Phong - 42 - 9.5`.

### Execution Logic

1. Print the prompt and flush (Prompt section).
2. Read one line; on `EndOfInput`/`ParseError` stop here - the target variable is **not created**.
3. Parse the line per the declared `<type>`; on success create the `<name>` variable in the current scope with that value (exactly the lifetime of an ordinary variable declaration in TYPE.md).

### Errors That Can Occur

- Syntax error: missing `&=` or a target declaration not matching the `<type>(<init>)~<name>` pattern.
- `EndOfInput` / `ParseError`: the variable is not created; following statements in the same block do not run unless the error is handled by an enclosing `<catch>`.

## Reading by Target Type

Parsing uses the target variable's type. The read line is always raw text; turning the raw line into a value of the target type works as follows:

### `string` Target

- Receives the whole line verbatim (terminating LF/CRLF removed), with no trimming of leading/trailing spaces and no escape processing: the line `a\nb` typed at the terminal is those six characters exactly as typed. An empty line (LF only) yields the valid empty string `""`.

### `int` Target

- **Design decision:** strip surrounding whitespace; the remainder must be a decimal integer with optional sign (`-`/`+`), containing no other characters; the result must lie in the `int` range (see TYPE.md), otherwise `ParseError`. Examples: ` 42 ` -> `42`; `4.5`, `abc`, an empty line -> `ParseError`.

### `freal` Target

- **Design decision:** strip surrounding whitespace; parse with the lexer's real-number syntax (decimal with/without fractional part, `e` exponent); lowercase `inf`/`-inf`/`nan` are also accepted. Unparseable or empty -> `ParseError`.

### `booling` Target

- **Design decision:** accepts `True`/`False` (case-insensitive), `1`/`0`, `yes`/`no` (case-insensitive); anything else -> `ParseError`. Surrounding whitespace is stripped.

### `byte` / `bytes` Targets

- **Design decision:** reads the whole line; `bytes` receives the line's raw UTF-8 bytes as its buffer (content kept entirely), `byte` accepts only a line of exactly one character and takes that character's first byte - a longer line is `ParseError` for `byte`. For genuinely binary input, read as `string`/`bytes` and process with `<encode>`/`<len>` (see PRINT.md); a normal terminal line cannot carry a NUL byte.

### Targets That Cannot Be Read Directly

- Tuple/list, dict, class instance, function: `<input>` into these targets is `TypeError` in all cases. Read element by element with repeated `<input>` calls into separate variables and assemble them yourself, e.g. read a count first, then loop reading each element into a temporary variable.

### Example

```ko
<input>("Age: ")&=int(0)~age
<input>("Score: ")&=freal(0.0)~score
<input>("Member (yes/no): ")&=booling(\False\)~member
<printf>^("age={age} score={score} member={member}\n")
```

With input `42` / `9.5` / `yes`, the printed line is `age=42 score=9.5 member=True`.

## Prompt and Flush

- The form-1 and form-3 prompt processes escapes like `<printf>` (`\n`, `\t`, `\\`, `\"`...) and is flushed to stdout **before** reading starts, so the user always sees the prompt before the program waits for input.
- **Design decision:** the prompt does **not** interpolate `{...}`. To embed a value in the prompt text, print it with a separate `<printf>` right before calling `<input>` - e.g. `<printf>^("Current HP: {hp}. Enter score: ")` then `<input>(score)`.
- The prompt does not add a trailing newline by itself; to end the prompt with a newline, write `\n` in the prompt string yourself.
- Even form 2 (no prompt) flushes all buffered stdout before reading, so the order between already-printed log text and the user's typed line is never inverted when stdout is buffered (see the Output Buffering section in PRINT.md).
- Every `<input>` statement writes its prompt under `<printf>`'s atomicity rule: the prompt is fully built before being written out in one go.

## EOF and a Final Line Without LF

- Each read accumulates bytes until LF: the LF is removed from the returned data (along with a CR immediately before it, a CRLF terminator). 
- EOF **right at the start of a line** (no character read yet): raises `EndOfInput`. Catchable with `<catch>(`EndOfInput`)`; a form-2 target keeps its previous value, a form-3 target is not created.
- EOF **after at least one character** (a final line without LF): that line is still valid and returned as an ordinary line (even if it is only whitespace). A CR at the end in this case is kept, since it does not accompany an LF.
- An empty line ending in LF is valid data: a `string` target receives `""`; numeric/booling targets treat an empty line as `ParseError`.
- Once EOF has occurred, every subsequent read raises `EndOfInput` again (stdin does not recover). An input error not handled by `<catch>` stops the program with exit code 4 (the input-error group).

### Example Catching `EndOfInput`

```ko
[
    <input>("Name: ")&=string("")~name
    <printf>^("Hello, {name}\n")

    <catch>(`EndOfInput`) [
        <printf>^("No input data left\n")
    ]
]
```

## Multiple Reads in One Program

- **Design decision:** a program may read stdin **an unlimited number of times**, each `<input>` taking the next line in order. This is a target-design requirement: SPEC Section XI records that the current version does not yet support a second `<input>` in one program - that limitation is not part of the target design in this file.
- The whole process uses **one shared reader** over stdin (`runtime/input.zig` proposed in the Responsibilities section): each read consumes exactly one line and never reads ahead into the next line; any remainder (from OS/library block buffering) is kept intact for the next read. Wrapping stdin in a fresh buffer per call is forbidden because it would lose already-read-ahead data.
- Reads interleaved with prints/reads inside loops, functions and methods take the next line in exact execution order; flushing before reading ensures the prompt always appears before the typed line.

### Example Reading Many Lines in a Loop

```ko
<for>(~i=1&=3) [
    string("")~line
    <input>(line)
    <printf>^("{i}: {line}\n")
]
```

The three typed lines are printed in turn with their sequence numbers. Note `line` is declared anew on every loop iteration (each iteration is a fresh body scope).

## Errors That Can Occur on Input

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Prompt is not a string literal; `&=` misplaced; a form-3 target not matching the `<type>(<init>)~<name>` pattern | Compile time (no code runs) |
| `EndOfInput` | EOF right at the start of the line being read | Runtime, catchable with `<catch>(`EndOfInput`)` |
| `ParseError` (**error newly defined in this document**) | The read line cannot be parsed into the target type (`int`/`freal`/`booling`/`byte`), including integers outside the `int` range | Runtime, catchable with `<catch>(`ParseError`)` |
| `TypeError` | Target is `null`/`none`; target is a type that cannot be read directly (tuple/dict/class/function) | Runtime |
| `NameError` | Form 2 with a variable name that was never declared | Runtime |
| `IOError` | Reading from stdin fails at the system layer | Runtime |
| `OutOfMemory` | The input line is too long to allocate | Runtime |

Recognizing the form by argument: an argument **without quotation marks** is a target variable (form 2); argument as a **string literal** is a prompt (forms 1 or 3). There is no indirect-through-a-string-name mechanism for reading into a variable - the target is always the variable identifier written directly in the code.

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed entry points |
|-------------|----------------|-----------------------|
| `src/runtime/input.zig` (**new proposed file**) | The single shared stdin reader for the whole process; reads one line under the LF/CRLF/EOF rules above; parses the line per target type | `readLine`, `parseIntText`, `parseFrealText`, `parseBoolText` |
| `src/runtime/builtins.zig` | The `<input>` handler connecting the three syntax forms to `input.zig`; coordinates flushing with `output.zig` before reading | `builtinInput` |
| `src/runtime/output.zig` | Flushes stdout before every read (see PRINT.md) | `flushOutput` |
| `src/frontend/parser.zig` | Parses the three `<input>` forms: prompt literal, target variable, and the `&=<type>(<init>)~<name>` pattern with syntax checks | `parseInputStmt` |
| `src/core/value.zig` | Builds the result `Value` from the parsed data and checks the `int` range when parsing `int` | `Value.parseInt`-style constructors |
| `src/backend/codegen.zig` | Emits the read-handler call and routes errors (`EndOfInput`/`ParseError`...) into the scope-based `<catch>` mechanism | `emitInput` |

Current-state note (not the target standard): the current repository parses `<input>` with `parseInputStmt` (`src/parser.zig:884`) and reads with `evaluateInput` (`src/vm_value_ops.zig:1122`), plus the private integer-parsing helper `parseSignedInt` (`src/vm_value_ops.zig:137`) used for interpolation - this file's design replaces that route with one shared reader and per-type parsers in `runtime/input.zig`, and removes the current one-read limitation.

## Worked Example

```ko
read_age() [
    <input>("Age: ")&=int(0)~age
    <return>(age)
]

safe_age() [
    int(0)~age
    <input>(age)

    <catch>(`ParseError`) [
        <printf>^("Invalid age\n")
        <return>(-1)
    ]
    <return>(age)
]

[
    <input>("Name: ")&=string("")~name
    int(~read_age())~age
    int(~safe_age())~checked_age
    freal(0.0)~total
    <for>(~i=1&=2) [
        <input>("Score: ")&=freal(0.0)~score
        <now>(total + score)>total
    ]
    <printf>^("{name}: age={age} checked={checked_age} total={total}\n")
]
```

With sample input in order `Phong`, `42`, `abc`, `9.5`, `8.0`: `name=Phong`, `age=42` from `read_age` (reading line `42` in prompt+new-target form), `checked_age=-1` because `safe_age` reads line `abc` into an `int` and catches `ParseError` in the function body, then the two scores `9.5` and `8.0` accumulate into `total`. The final printed line is `Phong: age=42 checked=-1 total=17.5`.

## Input System Test Checklist

1. All three syntax forms: prompt-as-literal vs target-variable-without-quotes are distinguished correctly; a misplaced `&=` is a syntax error.
2. Every target type (`string`/`int`/`freal`/`booling`/`byte`/`bytes`): valid lines, empty lines, surrounding whitespace, junk content causing `ParseError`, out-of-range integers as `ParseError`.
3. EOF right at the line start -> `EndOfInput` (a form-2 target keeps its previous value, a form-3 target is not created); a final line without LF still reads successfully; CRLF is handled, a lone CR mid-line is kept.
4. Repeated consecutive reads (including interleaved printf/function/loop reads) lose no line; the prompt always appears before waiting for input even when stdout is buffered.
5. Wrong-kind targets (`null`/`none`/tuple/dict/class) are `TypeError`; an undeclared target in form 2 is `NameError`; a program not catching `EndOfInput` exits with code 4.