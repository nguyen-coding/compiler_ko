# Class and Objects - Detail

Detailed companion to `SPECIFICATION.md` Section VIII (OOP), II.2.1 (`@private` regions) and XV (generics - functions only). This is the **target design** for `.ko` classes (not yet fully implemented): every rule below is the design standard for implementing and testing against, including points SPEC leaves open, which are decided explicitly in this file (**design decisions**). Related files: method-side call execution in `FUNC.md`; `$` references and memory cells in `MEMORY-ko.md`; instance types in `TYPE.md`.

## Overview: Class, Instance and Members

| Concept | What it is | Where it appears |
|---------|------------|------------------|
| Class | The blueprint: a set of fields with initial values and a set of methods, bound to a name | Global declaration in SECTION C, declared once |
| Instance (object) | A living copy of a class: its own field cells plus its own identity | Created with `~<Class>~<name>` **inside** main/a function body - see Declaration Scope |
| Field | A named memory cell belonging to the instance, initialized from the value declared in the class | Read/written via `$instance~field` or by bare name inside a method of the same instance |
| Method | A function declared inside the class, with no explicit instance parameter | Declared inside `@private [ ]` like an ordinary function; called via `$instance~method(...)` |

## Class Declaration Syntax

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage() [
            int(15)~damage
            <now>(hp - damage)>hp
            <return>(hp)
        ]
    ]
]
```

- Canonical form: `<Name> !class [ <class body> ]`. The class name is a case-sensitive identifier like every other identifier; `!class` is a mandatory suffix immediately after the name (**design decision**: the `class <Name> [ ... ]` form in grammar table XII is only shorthand notation in the syntax summary, not a second syntax).
- The class body consists of `@private [ ... ]` blocks (**design decision:** one or more `@private` blocks merge into a single member set; members declared directly under the class body, outside every `@private` block, are a syntax error). A class with no members, declared with an empty body `<Name> !class [ ]`, is valid - its instances carry only class identity.
- Duplicate member names within one class (two fields, two methods, or a field colliding with a method) are a syntax error (**design decision**).
- The `@private` region marks the class's encapsulated members; **design decision:** it does **not** block access via `$instance~member` from outside - the sample programs call `$p1~setup_player()` and read fields from main with members inside `@private`, so in this design `@private` is an organizational region marker, not an access barrier.

### Members

- **Field:** declared like an ordinary variable `<type>(<initial value>)~<name>` - the initial value is an expression evaluated at instance-creation time (see Instantiation). The field's type is established from the initial value under the cell type rules in NOW.md.
- **Method:** declared with exactly function syntax (`<name>(<parameters>) [ <body> ]`, see FUNC.md) - there is no `func`/`method` keyword, and no implicit instance parameter is declared in the signature (**design decision**: the running instance is passed through the call context, not as a parameter in the list).

## Declaration Scope

- A class declaration is a **global statement**: it belongs only in SECTION C of the file under the normalized layout in SPEC XVII.1 (imports, functions, classes, global catch, main). Declaring a class inside main, a function body or a branch body is a syntax error (**design decision**, following the global-scope axiom in SPEC II.5).
- Instance creation `~<Class>~<name>` is an **executing statement**: it belongs only inside main or a function/method body, never outside main at global scope. The sole exception for creating a name at global scope is the binding from `@import` (not an object) - creating an instance outside main is a syntax error even when the class has been declared.
- Class names and instance names live in separate namespaces distinguished by syntax: `Monster` alone is the class (declared, never read as a value), instances are always accessed through the variable holding them, by bare name or by `$<variable>~...` path.

## Instantiation

```ko
~Monster~m1
```

- Syntax `~<ClassName>~<variable name>`: the leading `~` is mandatory; the class name must be a registered declared class at the point this statement executes - undeclared is `NameError`, an existing name that is not a class (variable/function) is `TypeError`.
- Every execution of the statement creates a **completely new instance**: fresh field cells, with initial values evaluated at that moment (initialization expressions read the scope at the instantiation point) then installed into each field cell. Two instances of the same class share no field cell - mutating one instance's field does not affect the other.
- There is no constructor: no syntax for parameterized creation and no special initializer function. The pattern used instead is a setup method called by hand after creation (e.g. `setup_player()` in the SPEC sample program) or a `$`-parameterized setup function.
- Failed creation (a field's initialization expression raises an error) destroys all partially created field cells and the variable name is **not** created - reading that name afterwards is `NameError`.

## Member Access and Calls

### Via `$` paths (from any scope)

- Reading a field: `$<instance>~<field>` as a value expression - returns a clone of the field cell's content at read time (MEMORY-ko.md). Writing a field: `<now>(<value>)>$<instance>~<field>` writes straight into the real field cell, effective immediately and for every later access.
- Calling a method: `$<instance>~<method>(<arguments>)` - resolves the method by the instance's class, checks argument count, evaluates arguments at the call scope, then runs the body like a function call (FUNC.md).
- `$<instance>~<method>` without `()` yields the method value bound to that instance (printable as `<function <name>>`); the language has no syntax for calling a stored function value, so that value cannot be called later (**design decision**).
- An instance name that does not exist (undeclared/destroyed) is `NameError`; a member that does not exist on the instance's class is `MemberError`; calling a method on a non-instance value is `CallError`.

### Bare names inside a method body

- Inside a method body of the same instance, the bare field name (`hp`, `name`) reads/writes the **call-scope snapshot binding**: at the start of every call, all current fields of the instance are cloned into the call scope together with the parameters (FUNC.md). `<now>` on the bare name modifies that snapshot, and only becomes durable outside through `<return>` plus reassignment at the call site - the `take_damage()` pattern in SPEC VIII (`<now>(hp - damage)>hp` then `<return>(hp)`, call site `int($m1~take_damage())~remaining_hp`) follows exactly this route.
- To durably change the real field from inside a method, write the `$instance~field` path explicitly (instance name taken from a global/parameter binding holding it) instead of the bare name. The address distinguishes the two: `<memory>^hp` (bare name) is the snapshot cell, different from `<memory>^$instance~hp` (the real field cell) - see MEMORY-ko.md.

### Calling another method on the same instance and `<catch>` inside a method

- **There is no `self`:** a method body has no implicit binding to the running instance - bare names cover only the snapshot field cells and the parameters, and method names of the class are not in the function scope. Calling `other_method()` by bare name inside a method body is therefore `NameError` (no such bare function/method exists in scope), even when that method exists on the same class (**design decision**).
- To call another method on **this very instance**, the instance must be reachable from inside the body through a visible name - a global variable holding it or a `$...` parameter - and the call goes through the `$` path: `$<variable_holding_the_instance>~<other_method>(...)`, provided that variable name is visible from the method body:

```ko
Monster !class [
    @private [
        int(100)~hp

        heal() [
            $m1~restore()
            <return>($m1~hp)
        ]

        restore() [
            <now>(100)>$m1~hp
        ]
    ]
]
```

- The `$m1~restore()` call is its own independent method call: it takes a fresh field snapshot from the real instance at call time, so bare-name edits made by the currently running `heal` call (not yet written back to the real fields) are **not** visible inside `restore` - write them to the real field first with `<now>(...)>$m1~hp` if `restore` must see them.
- Design consequence: if the instance exists only as a caller local reached through `$local~method()` with no global/`$` parameter name keeping it within reach of the method body, the method body has no path back to that instance for further self-calls - passing the instance through a `$` parameter of an enclosing helper, or keeping the holding variable in global scope, are the two replacement patterns. No other construct creates a path to the instance.
- A `<catch>` placed inside a method body behaves exactly like a catch in a function body: collected into the method-call catch list at registration (even after a `<return>`) and scanned first when an error leaves the method body, before propagating to the call site (see `CATCH.md`).
## Identity, Copying and Passing Instances

- **Identity:** an instance is a unique object with its own field cells. Instance equality is **by identity** (**design decision**): equal only when it is the same instance, not two instances with equal fields; ordering comparisons on instances are `TypeError`; a living instance is truthy (TYPE.md).
- **Passing into functions:** through a `$<name>` (reference) parameter the parameter binds to the cell of the variable holding the instance at the call site - `$target~field` inside the function reaches the very same field cells, and edits/removals persist outside. Declaring the parameter by class name (`Monster~target`) is an ordinary parameter: the instance is **cloned** (object and fields) into the call's auxiliary variable - the copy's field cells have different addresses, and edits inside the function do not affect the original instance (auxiliary-variable rule in MEMORY-ko.md).
- **Reassigning an instance-holding variable:** `<now>(<other instance>)>x` installs a **clone** of the other object into `x`'s cell (the cell of `x` itself is kept, the new field cells differ from the source object's); `<expr>&=x` replaces the binding with the result cell, as with every other variable. Reading an instance as a value in an expression also produces a clone at read time.
- **No inheritance (design decision):** SPEC defines no `extends`/inheritance/interfaces/override - an instance belongs to exactly one declared class, and method resolution consults only that class. Class generics do not exist either (only functions have `@girc(T)` per SPEC XV).

## Lifetime and Destruction

- An instance is destroyed when the variable holding it leaves scope, is overwritten via `<now>`/`&=` with another value, or is `<memory>dete`'d - all child field cells are freed recursively under the lifetime rules in MEMORY-ko.md.
- `<memory>dete($instance~field)` destroys exactly that field in the instance from any scope: the field is gone (no `null` placeholder remains), reading that field afterwards is `MemberError`, and the instance's remaining fields and methods keep working. Getting the field back requires creating a new instance - no operation adds a field to a living instance.
- Destroyed instance: every `$instance~...` path through a destroyed variable is `NameError` at the root; through a surviving `$param` reference to a destroyed instance it is `MemberError`.

## Worked Example

```ko
Monster !class [
    @private [
        string("Dragon")~name
        int(100)~hp

        take_damage(int~dmg) [
            <now>(hp - dmg)>hp
            <return>(hp)
        ]
    ]
]

heal($target, int~amount) [
    <now>($target~hp + amount)>$target~hp
    <return>($target~hp)
]

[
    ~Monster~m1
    int($m1~take_damage(15))~remaining_hp
    int($m1~hp)~field_hp
    <now>(remaining_hp)>$m1~hp
    int(~heal($m1, 20))~healed_hp
    <printf>^("name={$m1~name} remaining={remaining_hp} field_before_heal={field_hp} healed={healed_hp}\n")
    <memory>dete($m1~hp)
]
```

Expected output: `name=Dragon remaining=85 field_before_heal=100 healed=105` - `take_damage` only modified the call snapshot and returned 85, so the real field was still 100 until main wrote `remaining_hp` into `$m1~hp` with `<now>`; `heal` then wrote the real field through `$target`, adding 20 to reach 105. The final `<memory>dete($m1~hp)` destroys the real `hp` field in `m1` - reading `$m1~hp` afterwards is `MemberError`.

## Errors That Can Occur

| Error | Triggered by | Kind |
|-------|--------------|------|
| Syntax error | Missing `!class`; member outside an `@private` block; duplicate member name; class declaration inside main/a function body; instance creation at global scope | Compile time (no code runs) |
| `NameError` | Instantiating from an undeclared class name; `$` path root undeclared or its instance-holding variable destroyed | Runtime |
| `TypeError` | Instantiating from a name that is not a class; writing a field with a type incompatible with the field cell's established type; ordering comparison on an instance | Runtime |
| `MemberError` | Field/method does not exist on the instance's class; field already `dete`'d; instance through a reference already destroyed | Runtime |
| `CallError` | Calling `$value~name(...)` when the value is not an instance, or calling a member that is not a method | Runtime |
| `ArgumentError` | Wrong argument count when calling a method | Runtime (checked before arguments are evaluated) |
| Propagated errors from initialization/methods | A field initialization expression fails at creation time; an error inside a method body is not caught by a matching `<catch>` | Runtime under the surrounding scope |

## Responsible Functions/Files (Target Design)

| Target file | Responsibility | Designed entry points |
|-------------|----------------|-----------------------|
| `src/frontend/parser.zig` | Parses class/member declarations and instantiation statements | `parseClassDecl`, `parseClassInstantiation` |
| `src/frontend/ast.zig` | Class node (name, fields, methods) and instantiation node | `ClassDef` AST, instantiation node |
| `src/semantic/resolver.zig` | Registers classes and members in the global class table; checks duplicate members and the class name at instantiation | `registerClass` |
| `src/semantic/type_checker.zig` | Checks parameters declared by class name, field-write types, and rejects class declarations in wrong positions | `checkClassDecl` |
| `src/backend/codegen.zig` | Emits instantiation (field-cell allocation), method resolution and calls, field snapshotting on method entry | `emitInstantiate`, `emitMethodCall` |
| `src/core/value.zig` | Class/instance representation and lifetime (deep clone on copy, recursive free on destruction/overwrite) | `ClassDef.deinit`, `ClassInstance.deinit`, `Value.clone` |
| `src/runtime/dispatch.zig` | Routes `$instance~member` to the real field/method cell in generated code | `resolveMember` |

Current-state note (not the target standard): the parser already has `parseClassDecl` (`src/parser.zig:729`) and `parseClassInstantiation` (375); the execution layer creates instances via `instantiateClassByName` (`src/vm_value_ops.zig:519`), calls methods through `evaluateCall` (691) with fields cloned into the call scope inside `callUserFunction` (543), and accesses members without calls via `evaluateMemberAccess` (935); representation lives in `ClassInstance`/`ClassDef` in `src/value.zig` (deinit at 449/522, clone inside `Value.clone` 350). This design additionally locks down, at the semantic layer, members outside `@private`, duplicate members, misplaced class declarations, and instance creation only inside executing blocks.

## Test Checklist

1. Declaration: missing `!class`, members outside `@private`, duplicate member names, and class declarations inside main are syntax errors; two `@private` blocks merge into one non-duplicated member set.
2. Instantiation: only inside main/function bodies; each instance has its own field cells (`<memory>^$obj~field` addresses differ between two instances of the same class); failed instantiation leaves no variable behind; editing one instance's field never changes another.
3. Access: reading via `$` yields the current value; `<now>` through `$obj~field` durably edits the real field; the bare field name inside a method edits the call snapshot and becomes durable only via `<return>` plus reassignment at the call site (the `take_damage` pattern).
4. Passing/copying: a `$` parameter keeps identity and edits the original fields; a class-name parameter and `<now>` copying from another instance both produce clones with different field-cell addresses; equality is by identity, not by field values.
5. Lifetime: `dete($obj~field)` destroys exactly that field (`MemberError` on later access, remaining members intact); destroying the instance-holding variable makes every `$` path through it a `NameError`; leaving scope frees all fields with no leaks.
6. Errors: instantiating from an undeclared/non-class name, calling a nonexistent member, calling a method on a non-instance, and wrong argument counts all raise the errors in the table above and are catchable by the matching `<catch>`.