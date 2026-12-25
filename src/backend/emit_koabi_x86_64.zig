//! x86_64 KO-ABI native emitter (vertical slice).
//! Lowers a supported subset of the SSA instruction stream directly
//! to x86_64 assembly (Intel syntax) that calls the embedded C runtime
//! shim through the KO-ABI C calling convention: KoValueC is a 24-byte
//! struct passed by pointer, integer arguments follow the MS x64 ABI
//! with 32-byte shadow space and 16-byte stack alignment at calls.
//! Unsupported constructs fail loudly so the caller can fall back (or
//! report in forced mode) instead of silently miscompiling.
const std = @import("std");
const builtin = @import("builtin");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const ssa = @import("../ir/ssa.zig");
const diag_mod = @import("../diagnostics.zig");
const env_mod = @import("../core/env.zig");

pub const BuildResult = struct {
    exe_path: []const u8,
    cache_dir: []const u8,
};

pub const shim_src =
    "#include <stdio.h>\n" ++
    "#include <stdint.h>\n" ++
    "#include <stdlib.h>\n" ++
    "#include <string.h>\n" ++
    "#include <math.h>\n" ++
    "#ifdef _WIN32\n" ++
    "#include <io.h>\n" ++
    "#include <fcntl.h>\n" ++
    "#endif\n" ++
    "static void __attribute__((ms_abi)) ko_rt_binary_stdout(void) { static int done = 0; if (done) return; done = 1;\n" ++
    "#ifdef _WIN32\n" ++
    " _setmode(_fileno(stdout), _O_BINARY); _setmode(_fileno(stderr), _O_BINARY);\n" ++
    "#endif\n" ++
    "}\n" ++
    "typedef struct { uint32_t tag; uint32_t _pad; union { int64_t i64; double f64; const unsigned char* ptr; } as; uint64_t len; } KoValueC;\n" ++
    "int __attribute__((ms_abi)) ko_abi_version(void) { return 1; }\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_str(const char* p, size_t n) { ko_rt_binary_stdout(); if (n) fwrite(p, 1, n, stdout); }\n" ++
    "static void __attribute__((ms_abi)) ko_rt_format_freal(char* buf, size_t cap, double x) {\n" ++
    "    if (isnan(x)) { snprintf(buf, cap, \"nan\"); return; }\n" ++
    "    if (isinf(x)) { snprintf(buf, cap, x < 0 ? \"-inf\" : \"inf\"); return; }\n" ++
    "    if (x == 0.0) { snprintf(buf, cap, signbit(x) ? \"-0\" : \"0\"); return; }\n" ++
    "    char tmp[64];\n" ++
    "    int p;\n" ++
    "    for (p = 1; p <= 17; p++) {\n" ++
    "        snprintf(tmp, sizeof tmp, \"%.*g\", p, x);\n" ++
    "        if (strtod(tmp, NULL) == x) break;\n" ++
    "    }\n" ++
    "    const char* epos = strchr(tmp, \"e\"[0]);\n" ++
    "    if (!epos) { snprintf(buf, cap, \"%s\", tmp); return; }\n" ++
    "    int neg = (tmp[0] == \"-\"[0]);\n" ++
    "    const char* s = tmp + (neg ? 1 : 0);\n" ++
    "    char digits[64]; int nd = 0; int frac_digits = 0; int after_point = 0;\n" ++
    "    for (const char* q = s; q < epos; q++) {\n" ++
    "        if (*q == \".\"[0]) { after_point = 1; continue; }\n" ++
    "        digits[nd++] = *q;\n" ++
    "        if (after_point) frac_digits++;\n" ++
    "    }\n" ++
    "    digits[nd] = \"\\0\"[0];\n" ++
    "    int exp10 = atoi(epos + 1) - frac_digits;\n" ++
    "    char out[128]; int oi = 0;\n" ++
    "    if (neg) out[oi++] = \"-\"[0];\n" ++
    "    int point_pos = nd + exp10;\n" ++
    "    if (point_pos <= 0) {\n" ++
    "        out[oi++] = \"0\"[0]; out[oi++] = \".\"[0];\n" ++
    "        for (int i = 0; i < -point_pos; i++) out[oi++] = \"0\"[0];\n" ++
    "        for (int i = 0; i < nd; i++) out[oi++] = digits[i];\n" ++
    "    } else if (point_pos >= nd) {\n" ++
    "        for (int i = 0; i < nd; i++) out[oi++] = digits[i];\n" ++
    "        for (int i = nd; i < point_pos; i++) out[oi++] = \"0\"[0];\n" ++
    "    } else {\n" ++
    "        for (int i = 0; i < point_pos; i++) out[oi++] = digits[i];\n" ++
    "        out[oi++] = \".\"[0];\n" ++
    "        for (int i = point_pos; i < nd; i++) out[oi++] = digits[i];\n" ++
    "    }\n" ++
    "    out[oi] = \"\\0\"[0];\n" ++
    "    snprintf(buf, cap, \"%s\", out);\n" ++
    "}\n" ++
    "typedef struct { const unsigned char* ptr; uint64_t len; } KoStrPair;\n" ++
    "void __attribute__((ms_abi)) ko_rt_str_concat(const KoStrPair* a, const KoStrPair* b, KoStrPair* out) { uint64_t n = a->len + b->len; unsigned char* buf = (unsigned char*)malloc(n ? n : 1); if (a->len) memcpy(buf, a->ptr, (size_t)a->len); if (b->len) memcpy(buf + a->len, b->ptr, (size_t)b->len); out->ptr = buf; out->len = n; }\n" ++
    "int __attribute__((ms_abi)) ko_rt_str_cmp(const KoStrPair* a, const KoStrPair* b) { uint64_t n = a->len < b->len ? a->len : b->len; int c = n ? memcmp(a->ptr, b->ptr, (size_t)n) : 0; if (c) return c; if (a->len == b->len) return 0; return a->len < b->len ? -1 : 1; }\n" ++
    "void __attribute__((ms_abi)) ko_rt_bytes_zero(uint64_t n, KoStrPair* out) { unsigned char* buf = (unsigned char*)calloc(n ? n : 1, 1); out->ptr = buf; out->len = n; }\n" ++
    "void* __attribute__((ms_abi)) ko_rt_new_instance(uint64_t nslots, const char* class_name) { unsigned char* buf = (unsigned char*)calloc(nslots, 8); *(const char**)buf = class_name; return buf; }\n" ++
    "void* __attribute__((ms_abi)) ko_rt_clone_instance(const void* src, uint64_t nslots) { unsigned char* buf = (unsigned char*)malloc((size_t)nslots * 8); memcpy(buf, src, (size_t)nslots * 8); return buf; }\n" ++
        "void __attribute__((ms_abi)) ko_rt_fail_msg(const char* msg, int code) { ko_rt_binary_stdout(); fflush(stdout); fprintf(stderr, \"%s\\n\", msg); exit(code); }\n" ++
        "static void __attribute__((ms_abi)) ko_rt_trim(const unsigned char* s, uint64_t len, uint64_t* a_out, uint64_t* b_out);\n" ++
"int __attribute__((ms_abi)) ko_rt_parse_booling(const unsigned char* s, uint64_t len, int64_t* out) {\n" ++
    "    uint64_t a, b; ko_rt_trim(s, len, &a, &b);\n" ++
    "    uint64_t n = b - a;\n" ++
    "    if (n > 64) return 2;\n" ++
    "    char lower[65];\n" ++
    "    for (uint64_t i = 0; i < n; i++) { unsigned char ch = s[a + i]; if (ch >= 'A' && ch <= 'Z') ch = (unsigned char)(ch + 32); lower[i] = (char)ch; }\n" ++
    "    lower[n] = 0;\n" ++
    "    if (strcmp(lower, \"true\") == 0 || strcmp(lower, \"1\") == 0 || strcmp(lower, \"yes\") == 0) { *out = 1; return 0; }\n" ++
    "    if (strcmp(lower, \"false\") == 0 || strcmp(lower, \"0\") == 0 || strcmp(lower, \"no\") == 0) { *out = 0; return 0; }\n" ++
    "    return 2;\n" ++
    "}\n" ++
    "int __attribute__((ms_abi)) ko_rt_parse_freal(const unsigned char* s, uint64_t len, double* out) {\n" ++
    "    uint64_t a, b; ko_rt_trim(s, len, &a, &b);\n" ++
    "    if (a == b) return 1;\n" ++
    "    uint64_t n = b - a;\n" ++
    "    char* tmp = (char*)malloc((size_t)n + 1);\n" ++
    "    memcpy(tmp, s + a, (size_t)n); tmp[n] = 0;\n" ++
    "    if (strcmp(tmp, \"inf\") == 0) { *out = INFINITY; free(tmp); return 0; }\n" ++
    "    if (strcmp(tmp, \"-inf\") == 0) { *out = -INFINITY; free(tmp); return 0; }\n" ++
    "    if (strcmp(tmp, \"nan\") == 0) { *out = NAN; free(tmp); return 0; }\n" ++
    "    for (uint64_t i = 0; i < n; i++) { if (tmp[i] == 'x' || tmp[i] == 'X') { free(tmp); return 2; } }\n" ++
    "    char* end = NULL;\n" ++
    "    double v = strtod(tmp, &end);\n" ++
    "    int bad = (end != tmp + n);\n" ++
    "    free(tmp);\n" ++
    "    if (bad) return 2;\n" ++
    "    *out = v;\n" ++
    "    return 0;\n" ++
    "}\n" ++
        "static void __attribute__((ms_abi)) ko_rt_trim(const unsigned char* s, uint64_t len, uint64_t* a_out, uint64_t* b_out);\n" ++
"int __attribute__((ms_abi)) ko_rt_parse_int(const unsigned char* s, uint64_t len, int64_t* out) {\n" ++
    "    uint64_t a, b; ko_rt_trim(s, len, &a, &b);\n" ++
    "    if (a == b) return 1;\n" ++
    "    int neg = 0; uint64_t i = a;\n" ++
    "    if (s[i] == '-' || s[i] == '+') { neg = (s[i] == '-'); i++; }\n" ++
    "    if (i == b) return 2;\n" ++
    "    unsigned __int128 limit = neg ? (unsigned __int128)9223372036854775808ULL : (unsigned __int128)9223372036854775807ULL;\n" ++
    "    unsigned __int128 acc = 0;\n" ++
    "    for (; i < b; i++) {\n" ++
    "        if (s[i] < '0' || s[i] > '9') return 2;\n" ++
    "        acc = acc * 10 + (uint64_t)(s[i] - '0');\n" ++
    "        if (acc > limit) return 2;\n" ++
    "    }\n" ++
    "    if (neg) { if (acc == (unsigned __int128)9223372036854775808ULL) *out = INT64_MIN; else *out = -(int64_t)acc; } else *out = (int64_t)acc;\n" ++
    "    return 0;\n" ++
    "}\n" ++
    "int __attribute__((ms_abi)) ko_rt_read_line(unsigned char** out_ptr, uint64_t* out_len) {\n" ++
    "    fflush(stdout);\n" ++
    "    size_t cap = 64; size_t len = 0; int any = 0; int ended_nl = 0;\n" ++
    "    unsigned char* buf = (unsigned char*)malloc(cap);\n" ++
    "    int c;\n" ++
    "    while ((c = getchar()) != EOF) {\n" ++
    "        any = 1;\n" ++
    "        if (c == '\\n') { ended_nl = 1; break; }\n" ++
    "        if (len + 1 >= cap) { cap *= 2; buf = (unsigned char*)realloc(buf, cap); }\n" ++
    "        buf[len++] = (unsigned char)c;\n" ++
    "    }\n" ++
    "    if (!any) { free(buf); return 0; }\n" ++
    "    if (ended_nl && len > 0 && buf[len - 1] == '\\r') len--;\n" ++
    "    buf[len] = 0;\n" ++
    "    *out_ptr = buf; *out_len = len;\n" ++
    "    return 1;\n" ++
    "}\n" ++
    "static void __attribute__((ms_abi)) ko_rt_trim(const unsigned char* s, uint64_t len, uint64_t* a_out, uint64_t* b_out) {\n" ++
    "    uint64_t a = 0, b = len;\n" ++
    "    while (a < b && (s[a] == ' ' || s[a] == '\\t' || s[a] == '\\r')) a++;\n" ++
    "    while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\\t' || s[b - 1] == '\\r')) b--;\n" ++
    "    *a_out = a; *b_out = b;\n" ++
    "}\n" ++
    "void* __attribute__((ms_abi)) ko_rt_new_int_list(uint64_t n) { int64_t* buf = (int64_t*)malloc((size_t)(n + 2) * 8); buf[0] = 1; buf[1] = (int64_t)n; return buf; }\n" ++
        "static const int64_t* __attribute__((ms_abi)) ko_rt_list_resolve(const int64_t* lst, uint64_t* start_out, uint64_t* step_out, uint64_t* len_out) {\n" ++
    "    if (lst[0] == 2) { *start_out = (uint64_t)lst[2]; *step_out = (uint64_t)lst[3]; *len_out = (uint64_t)lst[4]; return (const int64_t*)lst[1]; }\n" ++
    "    *start_out = 0; *step_out = 1; *len_out = (uint64_t)lst[1]; return lst;\n" ++
    "}\n" ++
    "uint64_t __attribute__((ms_abi)) ko_rt_list_len(const void* lst) { const int64_t* l = (const int64_t*)lst; return l[0] == 2 ? (uint64_t)l[4] : (uint64_t)l[1]; }\n" ++
    "void* __attribute__((ms_abi)) ko_rt_new_list(uint64_t n, uint64_t esz) { int64_t* buf = (int64_t*)malloc((size_t)(2 + n * esz) * 8); buf[0] = 1; buf[1] = (int64_t)n; return buf; }\n" ++
    "void* __attribute__((ms_abi)) ko_rt_make_slice(void* list, int64_t start, int64_t step, int64_t len) {\n" ++
    "    const int64_t* l = (const int64_t*)list; const int64_t* base; int64_t bstart, bstep;\n" ++
    "    if (l[0] == 2) { base = (const int64_t*)l[1]; bstart = l[2]; bstep = l[3]; } else { base = l; bstart = 0; bstep = 1; }\n" ++
    "    int64_t* buf = (int64_t*)malloc(5 * 8); buf[0] = 2; buf[1] = (int64_t)base; buf[2] = bstart + start * bstep; buf[3] = bstep * step; buf[4] = len; return buf;\n" ++
    "}\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_freal_list(const double* lst) {\n" ++
    "    uint64_t st, sp, n; const int64_t* bs = ko_rt_list_resolve((const int64_t*)lst, &st, &sp, &n); char buf[64];\n" ++
    "    putchar('(');\n" ++
    "    for (uint64_t i = 0; i < n; i++) { if (i) printf(\", \"); ko_rt_format_freal(buf, sizeof buf, ((const double*)bs)[2 + (st + i * sp)]); fputs(buf, stdout); }\n" ++
    "    putchar(')');\n" ++
    "}\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_booling_list(const int64_t* lst) {\n" ++
    "    uint64_t st, sp, n; const int64_t* bs = ko_rt_list_resolve(lst, &st, &sp, &n);\n" ++
    "    putchar('(');\n" ++
    "    for (uint64_t i = 0; i < n; i++) { if (i) printf(\", \"); fputs(bs[2 + (st + i * sp)] ? \"True\" : \"False\", stdout); }\n" ++
    "    putchar(')');\n" ++
    "}\n" ++
    "static void __attribute__((ms_abi)) ko_rt_print_quoted(const unsigned char* p, uint64_t n) {\n" ++
    "    putchar(34);\n" ++
    "    for (uint64_t j = 0; j < n; j++) {\n" ++
    "        unsigned char ch = p[j];\n" ++
    "        if (ch == 10) { putchar(92); putchar(110); }\n" ++
    "        else if (ch == 9) { putchar(92); putchar(116); }\n" ++
    "        else if (ch == 13) { putchar(92); putchar(114); }\n" ++
    "        else if (ch == 34) { putchar(92); putchar(34); }\n" ++
    "        else if (ch == 92) { putchar(92); putchar(92); }\n" ++
    "        else if ((ch >= 0x20 && ch <= 0x21) || (ch >= 0x23 && ch <= 0x5B) || (ch >= 0x5D && ch <= 0x7E)) putchar(ch);\n" ++
    "        else printf(\"\\\\x%02x\", ch);\n" ++
    "    }\n" ++
    "    putchar(34);\n" ++
    "}\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_string_list(const KoStrPair* lst) {\n" ++
    "    uint64_t st, sp, n; const int64_t* bs = ko_rt_list_resolve((const int64_t*)lst, &st, &sp, &n);\n" ++
    "    putchar('(');\n" ++
    "    for (uint64_t i = 0; i < n; i++) { if (i) printf(\", \"); const KoStrPair* e = (const KoStrPair*)(bs + 2 + (st + i * sp) * 2); ko_rt_print_quoted(e->ptr, e->len); }\n" ++
    "    putchar(')');\n" ++
    "}\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_bytes_list(const KoStrPair* lst) {\n" ++
    "    uint64_t st, sp, n; const int64_t* bs = ko_rt_list_resolve((const int64_t*)lst, &st, &sp, &n);\n" ++
    "    putchar('(');\n" ++
    "    for (uint64_t i = 0; i < n; i++) { if (i) printf(\", \"); const KoStrPair* e = (const KoStrPair*)(bs + 2 + (st + i * sp) * 2); for (uint64_t j = 0; j < e->len; j++) printf(\"%02x\", e->ptr[j]); }\n" ++
    "    putchar(')');\n" ++
    "}\n" ++
"void __attribute__((ms_abi)) ko_rt_print_int_list(const int64_t* lst) { uint64_t st, sp, n; const int64_t* bs = ko_rt_list_resolve(lst, &st, &sp, &n); putchar('('); for (uint64_t i = 0; i < n; i++) printf(\"%lld%s\", (long long)bs[2 + (st + i * sp)], i + 1 < n ? \", \" : \"\"); putchar(')'); }\n" ++
    "void* __attribute__((ms_abi)) ko_rt_list_concat(const void* a, const void* b, uint64_t esz) {\n" ++
    "    uint64_t ast, asp, an, bst, bsp, bn;\n" ++
    "    const int64_t* ab = ko_rt_list_resolve((const int64_t*)a, &ast, &asp, &an);\n" ++
    "    const int64_t* bb = ko_rt_list_resolve((const int64_t*)b, &bst, &bsp, &bn);\n" ++
    "    int64_t* buf = (int64_t*)malloc((size_t)(2 + (an + bn) * esz) * 8);\n" ++
    "    buf[0] = 1; buf[1] = (int64_t)(an + bn);\n" ++
    "    for (uint64_t i = 0; i < an; i++) for (uint64_t j = 0; j < esz; j++) buf[2 + i * esz + j] = ab[2 + (ast + i * asp) * esz + j];\n" ++
    "    for (uint64_t i = 0; i < bn; i++) for (uint64_t j = 0; j < esz; j++) buf[2 + (an + i) * esz + j] = bb[2 + (bst + i * bsp) * esz + j];\n" ++
    "    return buf;\n" ++
    "}\n" ++
    "int __attribute__((ms_abi)) ko_rt_list_equal(const void* a, const void* b, uint64_t esz, uint64_t kind) {\n" ++
    "    uint64_t ast, asp, an, bst, bsp, bn;\n" ++
    "    const int64_t* ab = ko_rt_list_resolve((const int64_t*)a, &ast, &asp, &an);\n" ++
    "    const int64_t* bb = ko_rt_list_resolve((const int64_t*)b, &bst, &bsp, &bn);\n" ++
    "    if (an != bn) return 0;\n" ++
    "    for (uint64_t i = 0; i < an; i++) {\n" ++
    "        const int64_t* ea = ab + 2 + (ast + i * asp) * esz;\n" ++
    "        const int64_t* eb = bb + 2 + (bst + i * bsp) * esz;\n" ++
    "        if (kind == 1) { if (!(((const double*)ea)[0] == ((const double*)eb)[0])) return 0; }\n" ++
    "        else if (kind == 2) { if (ea[1] != eb[1]) return 0; if (ea[1] && memcmp((const void*)ea[0], (const void*)eb[0], (size_t)ea[1]) != 0) return 0; }\n" ++
    "        else if (ea[0] != eb[0]) return 0;\n" ++
    "    }\n" ++
    "    return 1;\n" ++
    "}\n" ++
    "void* __attribute__((ms_abi)) ko_rt_new_dict(uint64_t cap, uint64_t packed) {\n" ++
    "    uint64_t ksz = packed & 0xff, vsz = (packed >> 8) & 0xff;\n" ++
    "    int64_t* buf = (int64_t*)calloc((size_t)(3 + cap * (ksz + vsz)), 8);\n" ++
    "    buf[0] = 3; buf[1] = 0; buf[2] = (int64_t)cap;\n" ++
    "    return buf;\n" ++
    "}\n" ++
    "static int __attribute__((ms_abi)) ko_rt_dict_key_eq(const int64_t* a, const int64_t* b, uint64_t kkind) {\n" ++
    "    if (kkind == 3) { if (a[1] != b[1]) return 0; if (a[1] == 0) return 1; return memcmp((const void*)a[0], (const void*)b[0], (size_t)a[1]) == 0; }\n" ++
    "    return a[0] == b[0];\n" ++
    "}\n" ++
    "const int64_t* __attribute__((ms_abi)) ko_rt_dict_find(const int64_t* d, uint64_t packed, const void* key) {\n" ++
    "    uint64_t ksz = packed & 0xff, vsz = (packed >> 8) & 0xff, kkind = (packed >> 16) & 0xff;\n" ++
    "    for (uint64_t i = 0; i < (uint64_t)d[1]; i++) {\n" ++
    "        const int64_t* k = d + 3 + i * ksz;\n" ++
    "        if (ko_rt_dict_key_eq(k, (const int64_t*)key, kkind)) return d + 3 + (uint64_t)d[2] * ksz + i * vsz;\n" ++
    "    }\n" ++
    "    return NULL;\n" ++
    "}\n" ++
    "void* __attribute__((ms_abi)) ko_rt_dict_set(void* dict, uint64_t packed, const void* key, const void* val) {\n" ++
    "    uint64_t ksz = packed & 0xff, vsz = (packed >> 8) & 0xff, kkind = (packed >> 16) & 0xff;\n" ++
    "    int64_t* d = (int64_t*)dict;\n" ++
    "    for (uint64_t i = 0; i < (uint64_t)d[1]; i++) {\n" ++
    "        const int64_t* k = d + 3 + i * ksz;\n" ++
    "        if (ko_rt_dict_key_eq(k, (const int64_t*)key, kkind)) {\n" ++
    "            int64_t* v = d + 3 + (uint64_t)d[2] * ksz + i * vsz;\n" ++
    "            for (uint64_t j = 0; j < vsz; j++) v[j] = ((const int64_t*)val)[j];\n" ++
    "            return d;\n" ++
    "        }\n" ++
    "    }\n" ++
    "    if ((uint64_t)d[1] == (uint64_t)d[2]) {\n" ++
    "        uint64_t ncap = d[2] ? (uint64_t)d[2] * 2 : 4;\n" ++
    "        int64_t* nb = (int64_t*)calloc((size_t)(3 + ncap * (ksz + vsz)), 8);\n" ++
    "        nb[0] = 3; nb[1] = d[1]; nb[2] = (int64_t)ncap;\n" ++
    "        if (d[1]) memcpy(nb + 3, d + 3, (size_t)((uint64_t)d[1] * ksz) * 8);\n" ++
    "        if (d[1]) memcpy(nb + 3 + ncap * ksz, d + 3 + (uint64_t)d[2] * ksz, (size_t)((uint64_t)d[1] * vsz) * 8);\n" ++
    "        free(d); d = nb;\n" ++
    "    }\n" ++
    "    uint64_t pos = (uint64_t)d[1];\n" ++
    "    int64_t* kdst = d + 3 + pos * ksz;\n" ++
    "    int64_t* vdst = d + 3 + (uint64_t)d[2] * ksz + pos * vsz;\n" ++
    "    for (uint64_t j = 0; j < ksz; j++) kdst[j] = ((const int64_t*)key)[j];\n" ++
    "    for (uint64_t j = 0; j < vsz; j++) vdst[j] = ((const int64_t*)val)[j];\n" ++
    "    d[1]++;\n" ++
    "    return d;\n" ++
    "}\n" ++
    "static void __attribute__((ms_abi)) ko_rt_print_dict_key(const int64_t* k, uint64_t kkind) {\n" ++
    "    if (kkind == 3) ko_rt_print_quoted((const unsigned char*)k[0], (uint64_t)k[1]);\n" ++
    "    else printf(\"%lld\", (long long)k[0]);\n" ++
    "}\n" ++
    "static void __attribute__((ms_abi)) ko_rt_print_dict_val(const int64_t* v, uint64_t vkind) {\n" ++
    "    if (vkind == 1) { char buf[64]; ko_rt_format_freal(buf, sizeof buf, ((const double*)v)[0]); fputs(buf, stdout); }\n" ++
    "    else if (vkind == 2) fputs(v[0] ? \"True\" : \"False\", stdout);\n" ++
    "    else if (vkind == 3) ko_rt_print_quoted((const unsigned char*)v[0], (uint64_t)v[1]);\n" ++
    "    else if (vkind == 4) { for (uint64_t j = 0; j < (uint64_t)v[1]; j++) printf(\"%02x\", ((const unsigned char*)v[0])[j]); }\n" ++
    "    else printf(\"%lld\", (long long)v[0]);\n" ++
    "}\n" ++
    "void __attribute__((ms_abi)) ko_rt_print_dict(const int64_t* d, uint64_t packed) {\n" ++
    "    uint64_t ksz = packed & 0xff, vsz = (packed >> 8) & 0xff, kkind = (packed >> 16) & 0xff, vkind = (packed >> 24) & 0xff;\n" ++
    "    putchar(123);\n" ++
    "    for (uint64_t i = 0; i < (uint64_t)d[1]; i++) {\n" ++
    "        if (i) printf(\", \");\n" ++
    "        ko_rt_print_dict_key(d + 3 + i * ksz, kkind);\n" ++
    "        printf(\": \");\n" ++
    "        ko_rt_print_dict_val(d + 3 + (uint64_t)d[2] * ksz + i * vsz, vkind);\n" ++
    "    }\n" ++
    "    putchar(125);\n" ++
    "}\n" ++
    "static int __attribute__((ms_abi)) ko_rt_dict_val_eq(const int64_t* a, const int64_t* b, uint64_t vkind) {\n" ++
    "    if (vkind == 1) return ((const double*)a)[0] == ((const double*)b)[0];\n" ++
    "    if (vkind == 3 || vkind == 4) { if (a[1] != b[1]) return 0; if (a[1] == 0) return 1; return memcmp((const void*)a[0], (const void*)b[0], (size_t)a[1]) == 0; }\n" ++
    "    return a[0] == b[0];\n" ++
    "}\n" ++
    "int __attribute__((ms_abi)) ko_rt_dict_equal(const int64_t* a, const int64_t* b, uint64_t packed) {\n" ++
    "    uint64_t ksz = packed & 0xff, vsz = (packed >> 8) & 0xff, kkind = (packed >> 16) & 0xff, vkind = (packed >> 24) & 0xff;\n" ++
    "    if (a[1] != b[1]) return 0;\n" ++
    "    for (uint64_t i = 0; i < (uint64_t)a[1]; i++) {\n" ++
    "        const int64_t* ak = a + 3 + i * ksz;\n" ++
    "        const int64_t* av = a + 3 + (uint64_t)a[2] * ksz + i * vsz;\n" ++
    "        int64_t* bv = NULL;\n" ++
    "        for (uint64_t j = 0; j < (uint64_t)b[1]; j++) {\n" ++
    "            const int64_t* bk = b + 3 + j * ksz;\n" ++
    "            if (ko_rt_dict_key_eq(ak, bk, kkind)) { bv = b + 3 + (uint64_t)b[2] * ksz + j * vsz; break; }\n" ++
    "        }\n" ++
    "        if (!bv) return 0;\n" ++
    "        if (!ko_rt_dict_val_eq(av, bv, vkind)) return 0;\n" ++
    "    }\n" ++
    "    return 1;\n" ++
    "}\n" ++
"int __attribute__((ms_abi)) ko_rt_print_value(const KoValueC* v) { ko_rt_binary_stdout(); if (!v) return 18; if (v->tag == 2) { printf(\"%lld\", (long long)v->as.i64); return 0; } if (v->tag == 3) { char buf[64]; ko_rt_format_freal(buf, sizeof buf, v->as.f64); fputs(buf, stdout); return 0; } if (v->tag == 4) { printf(v->as.i64 ? \"True\" : \"False\"); return 0; } if (v->tag == 10) { printf(\"<%s instance>\", *(const char* const*)v->as.ptr); return 0; } if (v->tag == 6) { if (v->len) fwrite(v->as.ptr, 1, (size_t)v->len, stdout); return 0; } if (v->tag == 7) { for (uint64_t i2 = 0; i2 < v->len; i2++) printf(\"%02x\", v->as.ptr[i2]); return 0; } return 1; }\n" ++
    "int __attribute__((ms_abi)) ko_rt_add(KoValueC* out, const KoValueC* a, const KoValueC* b) { if (!out || !a || !b) return 18; if (a->tag != 2 || b->tag != 2) return 1; __int128 r = (__int128)a->as.i64 + (__int128)b->as.i64; if (r > INT64_MAX || r < INT64_MIN) return 8; out->tag = 2; out->_pad = 0; out->as.i64 = (int64_t)r; out->len = 0; return 0; }\n" ++
    "void __attribute__((ms_abi)) ko_rt_fail_loopzero(void) { ko_rt_binary_stdout(); fflush(stdout); fprintf(stderr, \"LoopError: for loop step is zero\\n\"); exit(3); }\n" ++
    "void __attribute__((ms_abi)) ko_rt_fail_divzero(void) { ko_rt_binary_stdout(); fflush(stdout); fprintf(stderr, \"DivideByZeroError: division by zero\\n\"); exit(3); }\n";

const RefKey = struct { owner: *ast.Stmt, idx: u32 };

const Emitter = struct {
    alloc: std.mem.Allocator,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    seqs: *ssa.SeqMap,
    vars: std.StringHashMap(usize),
    var_types: std.StringHashMap([]const u8),
    loop_slots: std.AutoHashMap(*ast.Stmt, [2]usize),
    funcs: std.StringHashMap(*ast.Stmt),
    func_ret: std.StringHashMap(ValType),
    classes: std.StringHashMap(*ast.Stmt),
    method_ret: std.AutoHashMap(*ast.Stmt, ValType),
    ref_params: std.StringHashMap(void),
    ref_types: std.AutoHashMap(RefKey, ValType),
    cur_class: ?*ast.Stmt = null,
    self_slot: usize = 0,
    cur_kov_off: usize = 0,
    temp_bias: usize = 0,
    validate_depth: usize = 0,
    max_temp_extent: usize = 0,
    call_staging: std.AutoHashMap(*ast.Expr, usize),
    staging_count: usize = 0,
    exit_label: []const u8 = "Lexit",
    cur_ret_type: ?ValType = null,
    label_counter: usize = 0,
    var_count: usize = 0,
    max_dst: u32 = 0,
    frame: usize = 0,
    str_counter: usize = 0,

    fn unsupported(self: *Emitter, reason: []const u8, line: u32) diag_mod.CompileError {
        const msg = std.fmt.allocPrint(self.alloc, "unsupported construct for KO-ABI x86_64 emitter: {s}", .{reason}) catch "unsupported construct for KO-ABI x86_64 emitter";
        return self.holder.set("BuildFailed", "E2007", msg, line, 1, self.source_name);
    }

    fn slotOff(self: *Emitter, index: usize) usize {
        return self.frame - 32 - index * 8;
    }

    fn tempSlot(self: *Emitter, dst: u32) usize {
        return self.var_count + self.staging_count + (self.temp_bias + @as(usize, dst) - 1) * 2;
    }

    fn instanceClassOfVar(self: *Emitter, var_name: []const u8) ?*ast.Stmt {
        const tn = self.var_types.get(var_name) orelse return null;
        return self.classes.get(tn);
    }

    fn appendFmt(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) diag_mod.CompileError!void {
        const text = std.fmt.allocPrint(alloc, fmt, args) catch return error.KoCompile;
        buf.appendSlice(alloc, text) catch return error.KoCompile;
    }
};

fn collectVars(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                const init0 = stmt.init orelse return em.unsupported("missing initializer", stmt.line);
                const list_init: ?*ast.Expr = if (init0.kind == .list_lit) init0 else if (init0.kind == .convert and init0.lhs != null and init0.lhs.?.kind == .list_lit) init0.lhs.? else null;
                const inner0 = if (init0.kind == .convert and init0.lhs != null) init0.lhs.? else init0;
                var is_list_concat = false;
                var concat_ty: ValType = .int_t;
                if (inner0.kind == .binary and std.mem.eql(u8, inner0.name, "+")) {
                    const bseq = try validateExprSeq(em, inner0);
                    concat_ty = (try inferSeqTypes(em, bseq)).get(bseq.result).?;
                    is_list_concat = isListType(concat_ty);
                }
                if (inner0.kind == .slice) {
                    const sseq = try validateExprSeq(em, inner0);
                    const sty = (try inferSeqTypes(em, sseq)).get(sseq.result).?;
                    if (!isListType(sty)) return em.unsupported("slice of non-list in the KO-ABI subset", stmt.line);
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                    em.var_types.put(stmt.name, listTypeName(sty)) catch return error.KoCompile;
                    em.var_count += 1;
                } else if (inner0.kind == .dict_lit) {
                    if (inner0.args.len == 0) return em.unsupported("empty dict literal is outside the KO-ABI subset", stmt.line);
                    const dseq = try validateExprSeq(em, inner0);
                    const dty = (try inferSeqTypes(em, dseq)).get(dseq.result).?;
                    if (!isDictType(dty)) return em.unsupported("unsupported dict literal in the KO-ABI subset", stmt.line);
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                    em.var_types.put(stmt.name, dictTypeName(dty)) catch return error.KoCompile;
                    em.var_count += 1;
                } else if (is_list_concat) {
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                    em.var_types.put(stmt.name, listTypeName(concat_ty)) catch return error.KoCompile;
                    em.var_count += 1;
                } else if (list_init) |lit| {
                    if (lit.args.len == 0) return em.unsupported("empty list literal is null in the runtime, outside the KO-ABI subset", stmt.line);
                    var elem_ty: ?ValType = null;
                    for (lit.args) |el| {
                        const eseq = try validateExprSeq(em, el);
                        const et = (try inferSeqTypes(em, eseq)).get(eseq.result).?;
                        if (listTypeForElem(et) == null) return em.unsupported("only homogeneous scalar lists are in the KO-ABI subset", el.line);
                        if (elem_ty) |prev| {
                            if (prev != et) return em.unsupported("only homogeneous lists are in the KO-ABI subset", el.line);
                        } else elem_ty = et;
                    }
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                    em.var_types.put(stmt.name, listTypeName(listTypeForElem(elem_ty.?).?)) catch return error.KoCompile;
                    em.var_count += 1;
                } else {
                    if (!stmt.ir_needs_convert or !(std.mem.eql(u8, stmt.ir_declared_type, "int") or std.mem.eql(u8, stmt.ir_declared_type, "booling") or std.mem.eql(u8, stmt.ir_declared_type, "freal") or std.mem.eql(u8, stmt.ir_declared_type, "string") or std.mem.eql(u8, stmt.ir_declared_type, "bytes"))) return em.unsupported("only int(...)/booling(...) declarations are in the KO-ABI subset", stmt.line);
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    const slot = em.var_count;
                    em.vars.put(stmt.name, slot) catch return error.KoCompile;
                    em.var_types.put(stmt.name, stmt.ir_declared_type) catch return error.KoCompile;
                    em.var_count += if (std.mem.eql(u8, stmt.ir_declared_type, "string") or std.mem.eql(u8, stmt.ir_declared_type, "bytes")) @as(usize, 2) else 1;
                }
            },
            .instance_decl => {
                if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                if (!em.classes.contains(stmt.type_name)) return em.unsupported("unknown class", stmt.line);
                em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                em.var_types.put(stmt.name, stmt.type_name) catch return error.KoCompile;
                em.var_count += 1;
            },
            .input_stmt => {
                if (stmt.input_form == 3) {
                    if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                    const ty = typeOfName(stmt.type_name) orelse return em.unsupported("unsupported input target type", stmt.line);
                    em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                    em.var_types.put(stmt.name, stmt.type_name) catch return error.KoCompile;
                    em.var_count += fieldSlotCount(ty);
                }
            },
            .if_stmt => {
                for (stmt.branches) |branch| try collectVars(em, branch.body);
            },
            .for_stmt => {
                if (em.vars.contains(stmt.loop_var)) return em.unsupported("loop variable shadows an existing variable, outside the KO-ABI subset", stmt.line);
                const vslot = em.var_count;
                em.vars.put(stmt.loop_var, vslot) catch return error.KoCompile;
                em.var_types.put(stmt.loop_var, "int") catch return error.KoCompile;
                em.var_count += 1;
                const step_slot = em.var_count;
                em.var_count += 1;
                const end_slot = em.var_count;
                em.var_count += 1;
                em.loop_slots.put(stmt, .{ step_slot, end_slot }) catch return error.KoCompile;
                try collectVars(em, stmt.body);
            },
            .while_stmt => {
                try collectVars(em, stmt.body);
            },
            else => {},
        }
    }
}

fn validateStmtsKO(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init orelse return em.unsupported("missing initializer", stmt.line);
                const inner = if (init.kind == .convert) (init.lhs orelse return em.unsupported("missing initializer", stmt.line)) else init;
                _ = try validateExprSeq(em, inner);
            },
            .now_stmt => {
                const target = stmt.target orelse return em.unsupported("now without target", stmt.line);
                if (target.kind == .ident) {
                    if (!em.vars.contains(target.name)) {
                        const is_field = if (em.cur_class) |cs| fieldTypeOf(cs, target.name) != null else false;
                        if (!is_field) return em.unsupported("now target is not a declared variable", stmt.line);
                    }
                } else if (target.kind == .member) {
                    const lhs = target.lhs orelse return em.unsupported("member assignment without instance", stmt.line);
                    if (lhs.kind != .ident) return em.unsupported("member assignment requires an instance variable", stmt.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member assignment on non-instance variable", stmt.line);
                    if (fieldTypeOf(class_stmt, target.name) == null) return em.unsupported("unknown field", stmt.line);
                } else if (target.kind == .index) {
                    const lhs = target.lhs orelse return em.unsupported("index assignment without base", stmt.line);
                    if (lhs.kind != .ident) return em.unsupported("index assignment requires a list variable", stmt.line);
                    const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("index assignment on non-list variable", stmt.line)) orelse return em.unsupported("index assignment on non-list variable", stmt.line);
                    if (!isListType(ltgt)) return em.unsupported("index assignment is only supported on lists in the KO-ABI subset", stmt.line);
                    _ = try validateExprSeq(em, target.rhs orelse return em.unsupported("index without key", stmt.line));
                } else if (target.kind == .dict_index) {
                    const lhs = target.lhs orelse return em.unsupported("dict assignment without base", stmt.line);
                    if (lhs.kind != .ident) return em.unsupported("dict assignment requires a dict variable", stmt.line);
                    const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("dict assignment on non-dict variable", stmt.line)) orelse return em.unsupported("dict assignment on non-dict variable", stmt.line);
                    if (!isDictType(ltgt)) return em.unsupported("dict assignment is only supported on dicts in the KO-ABI subset", stmt.line);
                    _ = try validateExprSeq(em, target.rhs orelse return em.unsupported("dict index without key", stmt.line));
                } else return em.unsupported("now target is not a declared variable", stmt.line);
                _ = try validateExprSeq(em, stmt.init.?);
            },
            .printf_stmt => {
                const init = stmt.init orelse return em.unsupported("printf without argument", stmt.line);
                if (init.kind != .string_lit) return em.unsupported("printf requires a string literal template in the KO-ABI subset", stmt.line);
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        if (se.kind == .ident) {
                            if (!em.vars.contains(se.name)) {
                                const is_field = if (em.cur_class) |cs| fieldTypeOf(cs, se.name) != null else false;
                                if (!is_field) return em.unsupported("printf interpolation must be a declared variable or field in the KO-ABI subset", se.line);
                            }
                        } else if (se.kind == .member) {
                            const lhs = se.lhs orelse return em.unsupported("member interpolation without instance", se.line);
                            if (lhs.kind != .ident) return em.unsupported("member interpolation requires an instance variable", se.line);
                            const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member interpolation on non-instance variable", se.line);
                            if (fieldTypeOf(class_stmt, se.name) == null) return em.unsupported("unknown field", se.line);
                        } else if (se.kind == .index) {
                            const lhs = se.lhs orelse return em.unsupported("index interpolation without base", se.line);
                            if (lhs.kind != .ident) return em.unsupported("index interpolation requires a list variable", se.line);
                            const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("index interpolation on non-list variable", se.line)) orelse return em.unsupported("index interpolation on non-list variable", se.line);
                            if (!isListType(ltgt)) return em.unsupported("index interpolation is only supported on lists in the KO-ABI subset", se.line);
                            _ = try validateExprSeq(em, se.rhs orelse return em.unsupported("index without key", se.line));
                        } else if (se.kind == .dict_index) {
                            const lhs = se.lhs orelse return em.unsupported("dict interpolation without base", se.line);
                            if (lhs.kind != .ident) return em.unsupported("dict interpolation requires a dict variable", se.line);
                            const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("dict interpolation on non-dict variable", se.line)) orelse return em.unsupported("dict interpolation on non-dict variable", se.line);
                            if (!isDictType(ltgt)) return em.unsupported("dict interpolation is only supported on dicts in the KO-ABI subset", se.line);
                            _ = try validateExprSeq(em, se.rhs orelse return em.unsupported("dict index without key", se.line));
                        } else return em.unsupported("printf interpolation must be a declared variable, field, or member in the KO-ABI subset", se.line);
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| {
                    const rseq = try validateExprSeq(em, e);
                    const rt2 = (try inferSeqTypes(em, rseq)).get(rseq.result).?;
                    if (em.cur_ret_type) |expected| {
                        if (rt2 != expected) return em.unsupported("return value type does not match the enclosing function return type", stmt.line);
                    }
                }
            },
            .if_stmt => {
                for (stmt.branches) |branch| {
                    if (branch.cond) |cond| _ = try validateExprSeq(em, cond);
                    try validateStmtsKO(em, branch.body);
                }
            },
            .for_stmt => {
                const start_seq = try validateExprSeq(em, stmt.start_expr orelse return em.unsupported("for loop without start", stmt.line));
                if ((try inferSeqTypes(em, start_seq)).get(start_seq.result).? != .int_t) return em.unsupported("for loop start must be int in the KO-ABI subset", stmt.line);
                if (stmt.step_expr) |se| {
                    const step_seq = try validateExprSeq(em, se);
                    if ((try inferSeqTypes(em, step_seq)).get(step_seq.result).? != .int_t) return em.unsupported("for loop step must be int in the KO-ABI subset", stmt.line);
                }
                const end_seq = try validateExprSeq(em, stmt.end_expr orelse return em.unsupported("for loop without end", stmt.line));
                if ((try inferSeqTypes(em, end_seq)).get(end_seq.result).? != .int_t) return em.unsupported("for loop end must be int in the KO-ABI subset", stmt.line);
                try validateStmtsKO(em, stmt.body);
            },
            .while_stmt => {
                _ = try validateExprSeq(em, stmt.init orelse return em.unsupported("while loop without condition", stmt.line));
                try validateStmtsKO(em, stmt.body);
            },
            .instance_decl => {
                const class_stmt = em.classes.get(stmt.type_name) orelse return em.unsupported("unknown class", stmt.line);
                for (class_stmt.fields) |field| {
                    const init = field.init orelse return em.unsupported("field without initializer", field.line);
                    const inner = if (init.kind == .convert) (init.lhs orelse return em.unsupported("field without initializer", field.line)) else init;
                    _ = try validateExprSeq(em, inner);
                }
            },
            .input_stmt => {
                switch (stmt.input_form) {
                    1 => {},
                    2, 4 => {
                        const is_var = em.vars.contains(stmt.name);
                        const is_field = if (em.cur_class) |cs| fieldTypeOf(cs, stmt.name) != null else false;
                        if (!is_var and !is_field) return em.unsupported("input target is not a declared variable", stmt.line);
                    },
                    3 => {
                        if (typeOfName(stmt.type_name) == null) return em.unsupported("unsupported input target type", stmt.line);
                    },
                    else => return em.unsupported("invalid input statement", stmt.line),
                }
            },
            else => return em.unsupported("statement kind outside KO-ABI subset", stmt.line),
        }
    }
}

fn emitStmtsKO(em: *Emitter, stmts: []*ast.Stmt, code: *std.ArrayList(u8), data: *std.ArrayList(u8), kov_off: usize, stopped: *bool) diag_mod.CompileError!void {
    const alloc = em.alloc;
    em.cur_kov_off = kov_off;
    for (stmts) |stmt| {
        if (stopped.*) return;
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init.?;
                const inner = if (init.kind == .convert) init.lhs.? else init;
                try emitExpr(em, code, data, inner);
                const slot = em.vars.get(stmt.name).?;
                const seq = try validateExprSeq(em, inner);
                const src_off = em.slotOff(em.tempSlot(seq.result));
                const declared = em.var_types.get(stmt.name).?;
                const inner_t = (try inferSeqTypes(em, seq)).get(seq.result).?;
                const decl_t: ValType = typeOfName(declared) orelse .int_t;
                if (inner_t != decl_t) {
                    if (decl_t == .freal_t and inner_t == .int_t) {
                        try Emitter.appendFmt(code, alloc, " cvtsi2sd xmm0, qword ptr [rbp-{d}]\n movq [rbp-{d}], xmm0\n", .{ src_off, em.slotOff(slot) });
                    } else if (decl_t == .int_t and inner_t == .freal_t) {
                        try Emitter.appendFmt(code, alloc, " movq xmm0, [rbp-{d}]\n cvttsd2si rax, xmm0\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot) });
                    } else if (decl_t == .bytes_t and inner_t == .string_t) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot), em.slotOff(em.tempSlot(seq.result) + 1), em.slotOff(slot + 1) });
                    } else if (decl_t == .bytes_t and inner_t == .int_t) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n lea rdx, [rbp-{d}]\n call ko_rt_bytes_zero\n", .{ src_off, em.slotOff(slot) });
                    } else {
                        const conv_msg = std.fmt.allocPrint(alloc, "TypeError: cannot convert value to {s} at line {d} ({s})", .{ declared, stmt.line, em.source_name }) catch return error.KoCompile;
                        em.label_counter += 1;
                        const conv_label = std.fmt.allocPrint(alloc, "LfailConv{d}", .{em.label_counter}) catch return error.KoCompile;
                        try emitFailBlock(em, code, data, conv_label, conv_msg, 3);
                    }
                } else if (decl_t == .string_t or decl_t == .bytes_t) {
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot), em.slotOff(em.tempSlot(seq.result) + 1), em.slotOff(slot + 1) });
                } else {
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot) });
                }
            },
            .now_stmt => {
                try emitExpr(em, code, data, stmt.init.?);
                const nseq = try validateExprSeq(em, stmt.init.?);
                const nt = (try inferSeqTypes(em, nseq)).get(nseq.result).?;
                const src_off = em.slotOff(em.tempSlot(nseq.result));
                const target = stmt.target.?;

                if (target.kind == .member) {
                    const lhs = target.lhs orelse return em.unsupported("member assignment without instance", stmt.line);
                    if (lhs.kind != .ident) return em.unsupported("member assignment requires an instance variable", stmt.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member assignment on non-instance variable", stmt.line);
                    const fty = fieldTypeOf(class_stmt, target.name) orelse return em.unsupported("unknown field", stmt.line);
                    if (nt != fty) return em.unsupported("assigned value type does not match field type", stmt.line);
                    const foff = (fieldOffset(class_stmt, target.name) orelse return em.unsupported("unknown field", stmt.line)) * 8;
                    try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.vars.get(lhs.name).?), src_off, foff });
                    if (fty == .string_t or fty == .bytes_t) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.tempSlot(nseq.result) + 1), foff + 8 });
                    }
                } else if (target.kind == .dict_index) {
                    const lhs = target.lhs.?;
                    if (lhs.kind != .ident) return em.unsupported("dict assignment requires a dict variable", stmt.line);
                    const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("dict assignment on non-dict variable", stmt.line)) orelse return em.unsupported("dict assignment on non-dict variable", stmt.line);
                    if (!isDictType(ltgt)) return em.unsupported("dict assignment is only supported on dicts in the KO-ABI subset", stmt.line);
                    const vt_w = dictValTypeOf(ltgt);
                    if (nt != vt_w) return em.unsupported("assigned value type does not match dict value type", stmt.line);
                    const is_pair_w = vt_w == .string_t or vt_w == .bytes_t;
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, kov_off });
                    if (is_pair_w) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(nseq.result) + 1), kov_off - 8 });
                    }
                    const key_expr = target.rhs.?;
                    try emitExpr(em, code, data, key_expr);
                    const kseq = try validateExprSeq(em, key_expr);
                    if ((try inferSeqTypes(em, kseq)).get(kseq.result).? != dictKeyTypeOf(ltgt)) return em.unsupported("dict key type mismatch", stmt.line);
                    const var_slot = em.vars.get(lhs.name).?;
                    if (em.ref_params.contains(lhs.name)) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax]\n mov edx, {d}\n lea r8, [rbp-{d}]\n lea r9, [rbp-{d}]\n call ko_rt_dict_set\n mov rcx, [rbp-{d}]\n mov [rcx], rax\n", .{ em.slotOff(var_slot), dictPacked(ltgt), em.slotOff(em.tempSlot(kseq.result)), kov_off, em.slotOff(var_slot) });
                    } else {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n lea r8, [rbp-{d}]\n lea r9, [rbp-{d}]\n call ko_rt_dict_set\n mov [rbp-{d}], rax\n", .{ em.slotOff(var_slot), dictPacked(ltgt), em.slotOff(em.tempSlot(kseq.result)), kov_off, em.slotOff(var_slot) });
                    }
                } else if (target.kind == .index) {
                    const lhs = target.lhs.?;
                    if (lhs.kind != .ident) return em.unsupported("index assignment requires a list variable", stmt.line);
                    const ltgt = typeOfName(em.var_types.get(lhs.name) orelse return em.unsupported("index assignment on non-list variable", stmt.line)) orelse return em.unsupported("index assignment on non-list variable", stmt.line);
                    if (!isListType(ltgt)) return em.unsupported("index assignment is only supported on lists in the KO-ABI subset", stmt.line);
                    const ety_w = listElemType(ltgt);
                    if (nt != ety_w) return em.unsupported("assigned value type does not match list element type", stmt.line);
                    const is_pair_w = ety_w == .string_t or ety_w == .bytes_t;
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, kov_off });
                    if (is_pair_w) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(nseq.result) + 1), kov_off - 8 });
                    }
                    const idx_expr = target.rhs.?;
                    try emitExpr(em, code, data, idx_expr);
                    const iseq = try validateExprSeq(em, idx_expr);
                    if ((try inferSeqTypes(em, iseq)).get(iseq.result).? != .int_t) return em.unsupported("list index must be int", stmt.line);
                    em.label_counter += 1;
                    const iid2 = em.label_counter;
                    const fail_label2 = std.fmt.allocPrint(alloc, "LfailIdx{d}", .{iid2}) catch return error.KoCompile;
                    const done_label2 = std.fmt.allocPrint(alloc, "LidxDone{d}", .{iid2}) catch return error.KoCompile;
                    const view_label2 = std.fmt.allocPrint(alloc, "LidxView{d}", .{iid2}) catch return error.KoCompile;
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n cmp qword ptr [rax], 2\n je {s}\n cmp rcx, [rax+8]\n jae {s}\n", .{ em.slotOff(em.vars.get(lhs.name).?), em.slotOff(em.tempSlot(iseq.result)), view_label2, fail_label2 });
                    if (is_pair_w) {
                        try Emitter.appendFmt(code, alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rbp-{d}]\n mov [rax+rcx*8+16], rdx\n mov rdx, [rbp-{d}]\n mov [rax+rcx*8+24], rdx\n jmp {s}\n", .{ kov_off, kov_off - 8, done_label2 });
                    } else {
                        try Emitter.appendFmt(code, alloc, " mov rdx, [rbp-{d}]\n mov [rax+rcx*8+16], rdx\n jmp {s}\n", .{ kov_off, done_label2 });
                    }
                    try Emitter.appendFmt(code, alloc, "{s}:\n cmp rcx, [rax+32]\n jae {s}\n mov r8, [rax+16]\n mov r9, [rax+24]\n imul rcx, r9\n add rcx, r8\n mov rax, [rax+8]\n", .{ view_label2, fail_label2 });
                    if (is_pair_w) {
                        try Emitter.appendFmt(code, alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rbp-{d}]\n mov [rax+rcx*8+16], rdx\n mov rdx, [rbp-{d}]\n mov [rax+rcx*8+24], rdx\n jmp {s}\n", .{ kov_off, kov_off - 8, done_label2 });
                    } else {
                        try Emitter.appendFmt(code, alloc, " mov rdx, [rbp-{d}]\n mov [rax+rcx*8+16], rdx\n jmp {s}\n", .{ kov_off, done_label2 });
                    }
                    const idx_msg2 = std.fmt.allocPrint(alloc, "IndexError: list index out of range at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, fail_label2, idx_msg2, 3);
                    try Emitter.appendFmt(code, alloc, "{s}:\n", .{done_label2});
                } else if (target.kind == .ident and em.vars.contains(target.name)) {
                    const slot = em.vars.get(target.name).?;

                    if (em.ref_params.contains(target.name)) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx], rax\n", .{ em.slotOff(slot), src_off });
                        if (nt == .string_t or nt == .bytes_t) {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+8], rax\n", .{em.slotOff(em.tempSlot(nseq.result) + 1)});
                        }
                    } else if (nt == .string_t or nt == .bytes_t) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot), em.slotOff(em.tempSlot(nseq.result) + 1), em.slotOff(slot + 1) });
                    } else {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot) });
                    }
                } else if (target.kind == .ident and em.cur_class != null and fieldTypeOf(em.cur_class.?, target.name) != null) {
                    const class_stmt = em.cur_class.?;

                    const fty = fieldTypeOf(class_stmt, target.name).?;
                    if (nt != fty) return em.unsupported("assigned value type does not match field type", stmt.line);
                    const foff = (fieldOffset(class_stmt, target.name) orelse return em.unsupported("unknown field", stmt.line)) * 8;
                    try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.self_slot), src_off, foff });
                    if (fty == .string_t or fty == .bytes_t) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.tempSlot(nseq.result) + 1), foff + 8 });
                    }
                } else return em.unsupported("now target is not a declared variable", stmt.line);
            },
            .printf_stmt => {
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        if (se.kind == .member) {
                            const lhs = se.lhs orelse return em.unsupported("member interpolation without instance", se.line);
                            if (lhs.kind != .ident) return em.unsupported("member interpolation requires an instance variable", se.line);
                            const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member interpolation on non-instance variable", se.line);
                            const fty = fieldTypeOf(class_stmt, se.name) orelse return em.unsupported("unknown field", se.line);
                            const foff = (fieldOffset(class_stmt, se.name) orelse return em.unsupported("unknown field", se.line)) * 8;
                            const mtag: u32 = if (fty == .booling_t) 4 else if (fty == .freal_t) 3 else if (fty == .bytes_t) 7 else if (fty == .string_t) 6 else 2;
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax+{d}]\n mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov [rbp-{d}+8], rcx\n", .{ em.slotOff(em.vars.get(lhs.name).?), foff, kov_off, mtag, kov_off, kov_off });
                            if (fty == .string_t or fty == .bytes_t) {
                                try Emitter.appendFmt(code, alloc, " mov rcx, [rax+{d}]\n mov [rbp-{d}+16], rcx\n", .{ foff + 8, kov_off });
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}+16], 0\n", .{kov_off});
                            }
                            try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{kov_off});
                        } else if (se.kind == .ident and em.vars.contains(se.name)) {
                            const slot = em.vars.get(se.name).?;

                            const vtype_name = em.var_types.get(se.name).?;

                            const tag: u32 = if (std.mem.eql(u8, vtype_name, "booling")) 4 else if (std.mem.eql(u8, vtype_name, "freal")) 3 else if (std.mem.eql(u8, vtype_name, "bytes")) 7 else if (std.mem.eql(u8, vtype_name, "string")) 6 else if (em.classes.contains(vtype_name)) 10 else 2;
                            const is_str_pair = std.mem.eql(u8, vtype_name, "string") or std.mem.eql(u8, vtype_name, "bytes");
                            if (isListTypeName(vtype_name) or isDictTypeName(vtype_name)) {
                                const dty_seg = typeOfName(vtype_name).?;
                                if (isDictType(dty_seg)) {
                                    if (em.ref_params.contains(se.name)) {
                                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax]\n mov edx, {d}\n call ko_rt_print_dict\n", .{ em.slotOff(slot), dictPacked(dty_seg) });
                                    } else {
                                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n call ko_rt_print_dict\n", .{ em.slotOff(slot), dictPacked(dty_seg) });
                                    }
                                } else if (em.ref_params.contains(se.name)) {
                                    const print_fn: []const u8 = if (std.mem.eql(u8, vtype_name, "list_freal")) "ko_rt_print_freal_list" else if (std.mem.eql(u8, vtype_name, "list_booling")) "ko_rt_print_booling_list" else if (std.mem.eql(u8, vtype_name, "list_string")) "ko_rt_print_string_list" else if (std.mem.eql(u8, vtype_name, "list_bytes")) "ko_rt_print_bytes_list" else "ko_rt_print_int_list";
                                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax]\n call {s}\n", .{ em.slotOff(slot), print_fn });
                                } else {
                                    const print_fn: []const u8 = if (std.mem.eql(u8, vtype_name, "list_freal")) "ko_rt_print_freal_list" else if (std.mem.eql(u8, vtype_name, "list_booling")) "ko_rt_print_booling_list" else if (std.mem.eql(u8, vtype_name, "list_string")) "ko_rt_print_string_list" else if (std.mem.eql(u8, vtype_name, "list_bytes")) "ko_rt_print_bytes_list" else "ko_rt_print_int_list";
                                    try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n call {s}\n", .{ em.slotOff(slot), print_fn });
                                }
                            } else if (em.ref_params.contains(se.name)) {
                                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax]\n mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov [rbp-{d}+8], rcx\n", .{ em.slotOff(slot), kov_off, tag, kov_off, kov_off });
                                if (is_str_pair) {
                                    try Emitter.appendFmt(code, alloc, " mov rcx, [rax+8]\n mov [rbp-{d}+16], rcx\n", .{kov_off});
                                } else {
                                    try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}+16], 0\n", .{kov_off});
                                }
                                try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{kov_off});
                            } else if (is_str_pair) {
                                try Emitter.appendFmt(code, alloc, " mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov rax, [rbp-{d}]\n mov [rbp-{d}+8], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}+16], rax\n lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{ kov_off, tag, kov_off, em.slotOff(slot), kov_off, em.slotOff(slot + 1), kov_off, kov_off });
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov rax, [rbp-{d}]\n mov [rbp-{d}+8], rax\n mov qword ptr [rbp-{d}+16], 0\n lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{ kov_off, tag, kov_off, em.slotOff(slot), kov_off, kov_off, kov_off });
                            }
                        } else if (se.kind == .ident and em.cur_class != null) {
                            const class_stmt = em.cur_class.?;

                            const fty = fieldTypeOf(class_stmt, se.name) orelse return em.unsupported("unknown field", se.line);
                            const foff = (fieldOffset(class_stmt, se.name) orelse return em.unsupported("unknown field", se.line)) * 8;
                            const mtag: u32 = if (fty == .booling_t) 4 else if (fty == .freal_t) 3 else if (fty == .bytes_t) 7 else if (fty == .string_t) 6 else 2;
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax+{d}]\n mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov [rbp-{d}+8], rcx\n", .{ em.slotOff(em.self_slot), foff, kov_off, mtag, kov_off, kov_off });
                            if (fty == .string_t or fty == .bytes_t) {
                                try Emitter.appendFmt(code, alloc, " mov rcx, [rax+{d}]\n mov [rbp-{d}+16], rcx\n", .{ foff + 8, kov_off });
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}+16], 0\n", .{kov_off});
                            }
                            try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{kov_off});
                        } else if (se.kind == .index) {
                            const lhs = se.lhs.?;
                            if (lhs.kind != .ident) return em.unsupported("index interpolation requires a list variable", se.line);
                            const lt_idx3 = typeOfName(em.var_types.get(lhs.name).?) orelse return em.unsupported("index interpolation on non-list variable", se.line);
                            const ety3 = listElemType(lt_idx3);
                            const is_pair3 = ety3 == .string_t or ety3 == .bytes_t;
                            const idx_expr = se.rhs.?;
                            try emitExpr(em, code, data, idx_expr);
                            const iseq2 = try validateExprSeq(em, idx_expr);
                            em.label_counter += 1;
                            const iid3 = em.label_counter;
                            const fail_label3 = std.fmt.allocPrint(alloc, "LfailIdx{d}", .{iid3}) catch return error.KoCompile;
                            const done_label3 = std.fmt.allocPrint(alloc, "LidxDone{d}", .{iid3}) catch return error.KoCompile;
                            const view_label3 = std.fmt.allocPrint(alloc, "LidxView{d}", .{iid3}) catch return error.KoCompile;
                            const build_label3 = std.fmt.allocPrint(alloc, "LidxBuild{d}", .{iid3}) catch return error.KoCompile;
                            const etag: u32 = if (ety3 == .freal_t) 3 else if (ety3 == .booling_t) 4 else if (ety3 == .string_t) 6 else if (ety3 == .bytes_t) 7 else 2;
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n cmp qword ptr [rax], 2\n je {s}\n cmp rcx, [rax+8]\n jae {s}\n", .{ em.slotOff(em.vars.get(lhs.name).?), em.slotOff(em.tempSlot(iseq2.result)), view_label3, fail_label3 });
                            if (is_pair3) {
                                try Emitter.appendFmt(code, alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rax+rcx*8+16]\n mov r8, [rax+rcx*8+24]\n jmp {s}\n", .{build_label3});
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov rcx, [rax+rcx*8+16]\n jmp {s}\n", .{build_label3});
                            }
                            try Emitter.appendFmt(code, alloc, "{s}:\n cmp rcx, [rax+32]\n jae {s}\n mov r8, [rax+16]\n mov r9, [rax+24]\n imul rcx, r9\n add rcx, r8\n mov rax, [rax+8]\n", .{ view_label3, fail_label3 });
                            if (is_pair3) {
                                try Emitter.appendFmt(code, alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rax+rcx*8+16]\n mov r8, [rax+rcx*8+24]\n jmp {s}\n", .{build_label3});
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov rcx, [rax+rcx*8+16]\n jmp {s}\n", .{build_label3});
                            }
                            try Emitter.appendFmt(code, alloc, "{s}:\n mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov [rbp-{d}+8], rcx\n", .{ build_label3, kov_off, etag, kov_off, kov_off });
                            if (is_pair3) {
                                try Emitter.appendFmt(code, alloc, " mov [rbp-{d}+8], rdx\n mov [rbp-{d}+16], r8\n", .{ kov_off, kov_off });
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}+16], 0\n", .{kov_off});
                            }
                            try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n call ko_rt_print_value\n jmp {s}\n", .{ kov_off, done_label3 });
                            const idx_msg3 = std.fmt.allocPrint(alloc, "IndexError: list index out of range at line {d} ({s})", .{ se.line, em.source_name }) catch return error.KoCompile;
                            try emitFailBlock(em, code, data, fail_label3, idx_msg3, 3);
                            try Emitter.appendFmt(code, alloc, "{s}:\n", .{done_label3});
                        } else if (se.kind == .dict_index) {
                            const lhs = se.lhs.?;
                            if (lhs.kind != .ident) return em.unsupported("dict interpolation requires a dict variable", se.line);
                            const ltgt = typeOfName(em.var_types.get(lhs.name).?) orelse return em.unsupported("dict interpolation on non-dict variable", se.line);
                            const vt_s = dictValTypeOf(ltgt);
                            const idx_expr = se.rhs.?;
                            try emitExpr(em, code, data, idx_expr);
                            const kseq2 = try validateExprSeq(em, idx_expr);
                            em.label_counter += 1;
                            const iid4 = em.label_counter;
                            const fail_label4 = std.fmt.allocPrint(alloc, "LfailKey{d}", .{iid4}) catch return error.KoCompile;
                            const done_label4 = std.fmt.allocPrint(alloc, "LdictDone{d}", .{iid4}) catch return error.KoCompile;
                            const etag4: u32 = if (vt_s == .freal_t) 3 else if (vt_s == .booling_t) 4 else if (vt_s == .string_t) 6 else if (vt_s == .bytes_t) 7 else 2;
                            const is_pair4 = vt_s == .string_t or vt_s == .bytes_t;
                            try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n lea r8, [rbp-{d}]\n call ko_rt_dict_find\n test rax, rax\n je {s}\n mov rcx, [rax]\n mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov [rbp-{d}+8], rcx\n", .{ em.slotOff(em.vars.get(lhs.name).?), dictPacked(ltgt), em.slotOff(em.tempSlot(kseq2.result)), fail_label4, kov_off, etag4, kov_off, kov_off });
                            if (is_pair4) {
                                try Emitter.appendFmt(code, alloc, " mov rcx, [rax+8]\n mov [rbp-{d}+16], rcx\n", .{kov_off});
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}+16], 0\n", .{kov_off});
                            }
                            try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n call ko_rt_print_value\n jmp {s}\n", .{ kov_off, done_label4 });
                            const key_msg4 = std.fmt.allocPrint(alloc, "KeyError: dict key not found at line {d} ({s})", .{ se.line, em.source_name }) catch return error.KoCompile;
                            try emitFailBlock(em, code, data, fail_label4, key_msg4, 3);
                            try Emitter.appendFmt(code, alloc, "{s}:\n", .{done_label4});
                        } else return em.unsupported("printf interpolation must be a declared variable, field, or member in the KO-ABI subset", se.line);
                    } else {
                        const bytes = unescapeRaw(alloc, seg.text);
                        if (bytes.len == 0) continue;
                        const label = std.fmt.allocPrint(alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                        em.str_counter += 1;
                        try Emitter.appendFmt(code, alloc, " lea rcx, [rip + {s}]\n mov edx, {d}\n call ko_rt_print_str\n", .{ label, bytes.len });
                        data.appendSlice(alloc, label) catch return error.KoCompile;
                        data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
                        asmEscape(data, alloc, bytes);
                        data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| {
                    try emitExpr(em, code, data, e);
                    const rseq = try validateExprSeq(em, e);
                    const rt2 = (try inferSeqTypes(em, rseq)).get(rseq.result).?;
                    const src_off = em.slotOff(em.tempSlot(rseq.result));
                    if (rt2 == .string_t or rt2 == .bytes_t) {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov rdx, [rbp-{d}]\n jmp {s}\n", .{ src_off, em.slotOff(em.tempSlot(rseq.result) + 1), em.exit_label });
                    } else {
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n jmp {s}\n", .{ src_off, em.exit_label });
                    }
                } else {
                    try Emitter.appendFmt(code, alloc, " xor eax, eax\n xor edx, edx\n jmp {s}\n", .{em.exit_label});
                }
                stopped.* = true;
            },
            .instance_decl => {
                const class_stmt = em.classes.get(stmt.type_name) orelse return em.unsupported("unknown class", stmt.line);
                const slot = em.vars.get(stmt.name).?;
                const name_label = std.fmt.allocPrint(alloc, "Lcls{d}", .{em.str_counter}) catch return error.KoCompile;
                em.str_counter += 1;
                data.appendSlice(alloc, name_label) catch return error.KoCompile;
                data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
                asmEscape(data, alloc, stmt.type_name);
                data.appendSlice(alloc, "\x00") catch return error.KoCompile;
                data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, " mov ecx, {d}\n lea rdx, [rip + {s}]\n call ko_rt_new_instance\n mov [rbp-{d}], rax\n", .{ classSlotCount(class_stmt), name_label, em.slotOff(slot) });
                var foff_slots: usize = 1;
                for (class_stmt.fields) |field| {
                    const fty = fieldTypeOf(class_stmt, field.name).?;
                    const init = field.init.?;

                    const inner = if (init.kind == .convert) init.lhs.? else init;
                    try emitExpr(em, code, data, inner);
                    const iseq = try validateExprSeq(em, inner);
                    const it = (try inferSeqTypes(em, iseq)).get(iseq.result).?;
                    const src_off = em.slotOff(em.tempSlot(iseq.result));
                    const inst_off = em.slotOff(slot);
                    const foff_bytes = foff_slots * 8;
                    if (it == fty) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ inst_off, src_off, foff_bytes });
                        if (fty == .string_t or fty == .bytes_t) {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.tempSlot(iseq.result) + 1), foff_bytes + 8 });
                        }
                    } else if (fty == .freal_t and it == .int_t) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n cvtsi2sd xmm0, qword ptr [rbp-{d}]\n movq [rcx+{d}], xmm0\n", .{ inst_off, src_off, foff_bytes });
                    } else if (fty == .int_t and it == .freal_t) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n movq xmm0, [rbp-{d}]\n cvttsd2si rax, xmm0\n mov [rcx+{d}], rax\n", .{ inst_off, src_off, foff_bytes });
                    } else if (fty == .bytes_t and it == .string_t) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ inst_off, src_off, foff_bytes });
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.slotOff(em.tempSlot(iseq.result) + 1), foff_bytes + 8 });
                    } else if (fty == .bytes_t and it == .int_t) {
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n lea rdx, [rcx+{d}]\n mov rcx, [rbp-{d}]\n call ko_rt_bytes_zero\n", .{ inst_off, foff_bytes, src_off });
                    } else return em.unsupported("field initializer type mismatch, outside the KO-ABI subset", field.line);
                    foff_slots += fieldSlotCount(fty);
                }
            },
            .input_stmt => {
                if (stmt.input_form != 2) {
                    const prompt_bytes = unescapeRaw(alloc, stmt.prompt);
                    if (prompt_bytes.len > 0) {
                        const plabel = std.fmt.allocPrint(alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                        em.str_counter += 1;
                        try Emitter.appendFmt(code, alloc, " lea rcx, [rip + {s}]\n mov edx, {d}\n call ko_rt_print_str\n", .{ plabel, prompt_bytes.len });
                        data.appendSlice(alloc, plabel) catch return error.KoCompile;
                        data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
                        asmEscape(data, alloc, prompt_bytes);
                        data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
                    }
                }
                em.label_counter += 1;
                const iid = em.label_counter;
                const eof_label = std.fmt.allocPrint(alloc, "LfailEof{d}", .{iid}) catch return error.KoCompile;
                const invalid_label = std.fmt.allocPrint(alloc, "LfailInv{d}", .{iid}) catch return error.KoCompile;
                const empty_label = std.fmt.allocPrint(alloc, "LfailEmpty{d}", .{iid}) catch return error.KoCompile;
                const ok_label = std.fmt.allocPrint(alloc, "LinputOk{d}", .{iid}) catch return error.KoCompile;
                const done_label = std.fmt.allocPrint(alloc, "LinputDone{d}", .{iid}) catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, " lea rcx, [rbp-{d}]\n lea rdx, [rbp-{d}]\n call ko_rt_read_line\n test eax, eax\n je {s}\n", .{ kov_off, kov_off - 8, eof_label });
                const target_ty: ValType = blkty: {
                    if (stmt.input_form == 1) {
                        break :blkty .string_t;
                    }
                    if (stmt.input_form == 3) {
                        break :blkty typeOfName(stmt.type_name) orelse return em.unsupported("unsupported input target type", stmt.line);
                    }
                    if (em.vars.get(stmt.name)) |slot| {
                        _ = slot;
                        break :blkty typeOfName(em.var_types.get(stmt.name).?) orelse return em.unsupported("unsupported input target type", stmt.line);
                    }
                    if (em.cur_class) |cs| {
                        break :blkty fieldTypeOf(cs, stmt.name) orelse return em.unsupported("unsupported input target type", stmt.line);
                    }
                    return em.unsupported("input target is not a declared variable", stmt.line);
                };
                const is_pair_ty = target_ty == .string_t or target_ty == .bytes_t;
                if (!is_pair_ty) {
                    const parse_fn: []const u8 = if (target_ty == .int_t) "ko_rt_parse_int" else if (target_ty == .freal_t) "ko_rt_parse_freal" else "ko_rt_parse_booling";
                    try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n mov rdx, [rbp-{d}]\n lea r8, [rbp-{d}]\n call {s}\n test eax, eax\n je {s}\n", .{ kov_off, kov_off - 8, kov_off - 16, parse_fn, ok_label });
                    if (target_ty == .int_t or target_ty == .freal_t) {
                        try Emitter.appendFmt(code, alloc, " cmp eax, 1\n je {s}\n jmp {s}\n", .{ empty_label, invalid_label });
                    } else {
                        try Emitter.appendFmt(code, alloc, " jmp {s}\n", .{invalid_label});
                    }
                    try Emitter.appendFmt(code, alloc, "{s}:\n", .{ok_label});
                }
                if (stmt.input_form != 1) {
                    if (em.vars.get(stmt.name)) |slot| {
                        if (em.ref_params.contains(stmt.name)) {
                            try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n", .{em.slotOff(slot)});
                            if (is_pair_ty) {
                                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx], rax\n mov rax, [rbp-{d}]\n mov [rcx+8], rax\n", .{ kov_off, kov_off - 8 });
                            } else {
                                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx], rax\n", .{kov_off - 16});
                            }
                        } else if (is_pair_ty) {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ kov_off, em.slotOff(slot), kov_off - 8, em.slotOff(slot + 1) });
                        } else {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ kov_off - 16, em.slotOff(slot) });
                        }
                    } else if (em.cur_class) |cs| {
                        const foff = (fieldOffset(cs, stmt.name) orelse return em.unsupported("unknown field", stmt.line)) * 8;
                        try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n", .{em.slotOff(em.self_slot)});
                        if (is_pair_ty) {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ kov_off, foff, kov_off - 8, foff + 8 });
                        } else {
                            try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ kov_off - 16, foff });
                        }
                    } else return em.unsupported("input target is not a declared variable", stmt.line);
                }
                try Emitter.appendFmt(code, alloc, " jmp {s}\n", .{done_label});
                const eof_msg = std.fmt.allocPrint(alloc, "EndOfInput: end of input at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                try emitFailBlock(em, code, data, eof_label, eof_msg, 4);
                if (target_ty == .int_t) {
                    const empty_msg = std.fmt.allocPrint(alloc, "ParseError: empty input for int at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, empty_label, empty_msg, 3);
                    const inv_msg = std.fmt.allocPrint(alloc, "ParseError: invalid int input at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, invalid_label, inv_msg, 3);
                } else if (target_ty == .freal_t) {
                    const empty_msg = std.fmt.allocPrint(alloc, "ParseError: empty input for freal at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, empty_label, empty_msg, 3);
                    const inv_msg = std.fmt.allocPrint(alloc, "ParseError: invalid freal input at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, invalid_label, inv_msg, 3);
                } else if (target_ty == .booling_t) {
                    const inv_msg = std.fmt.allocPrint(alloc, "ParseError: invalid booling input at line {d} ({s})", .{ stmt.line, em.source_name }) catch return error.KoCompile;
                    try emitFailBlock(em, code, data, invalid_label, inv_msg, 3);
                }
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{done_label});
            },
            .for_stmt => {
                const slots = em.loop_slots.get(stmt).?;
                const step_off = em.slotOff(slots[0]);
                const end_off = em.slotOff(slots[1]);
                const var_off = em.slotOff(em.vars.get(stmt.loop_var).?);
                try emitExpr(em, code, data, stmt.start_expr.?);
                const sseq = try validateExprSeq(em, stmt.start_expr.?);
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(sseq.result)), var_off });
                if (stmt.step_expr) |se| {
                    try emitExpr(em, code, data, se);
                    const eseq = try validateExprSeq(em, se);
                    try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(eseq.result)), step_off });
                } else {
                    try Emitter.appendFmt(code, alloc, " mov qword ptr [rbp-{d}], 1\n", .{step_off});
                }
                try emitExpr(em, code, data, stmt.end_expr.?);
                const end_seq = try validateExprSeq(em, stmt.end_expr.?);
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(end_seq.result)), end_off });
                em.label_counter += 1;
                const lid = em.label_counter;
                const loop_label = std.fmt.allocPrint(alloc, "Lloop{d}", .{lid}) catch return error.KoCompile;
                const pos_label = std.fmt.allocPrint(alloc, "Lpos{d}", .{lid}) catch return error.KoCompile;
                const body_label = std.fmt.allocPrint(alloc, "Lbody{d}", .{lid}) catch return error.KoCompile;
                const break_label = std.fmt.allocPrint(alloc, "Lbreak{d}", .{lid}) catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, " mov rcx, [rbp-{d}]\n test rcx, rcx\n je Lloopzero\n{s}:\n mov rcx, [rbp-{d}]\n test rcx, rcx\n jg {s}\n mov rax, [rbp-{d}]\n cmp rax, [rbp-{d}]\n jl {s}\n jmp {s}\n{s}:\n mov rax, [rbp-{d}]\n cmp rax, [rbp-{d}]\n jg {s}\n{s}:\n", .{ step_off, loop_label, step_off, pos_label, var_off, end_off, break_label, body_label, pos_label, var_off, end_off, break_label, body_label });
                var bstopped = false;
                try emitStmtsKO(em, stmt.body, code, data, kov_off, &bstopped);
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n add rax, [rbp-{d}]\n mov [rbp-{d}], rax\n jmp {s}\n{s}:\n", .{ var_off, step_off, var_off, loop_label, break_label });
            },
            .while_stmt => {
                em.label_counter += 1;
                const lid = em.label_counter;
                const head_label = std.fmt.allocPrint(alloc, "Lwhile{d}", .{lid}) catch return error.KoCompile;
                const end_label = std.fmt.allocPrint(alloc, "Lwend{d}", .{lid}) catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{head_label});
                try emitExpr(em, code, data, stmt.init.?);
                const wseq = try validateExprSeq(em, stmt.init.?);
                const wt = (try inferSeqTypes(em, wseq)).get(wseq.result).?;
                const test_off = em.slotOff(em.tempSlot(wseq.result) + (if (wt == .string_t or wt == .bytes_t) @as(usize, 1) else 0));
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n test rax, rax\n je {s}\n", .{ test_off, end_label });
                var bstopped = false;
                try emitStmtsKO(em, stmt.body, code, data, kov_off, &bstopped);
                try Emitter.appendFmt(code, alloc, " jmp {s}\n{s}:\n", .{ head_label, end_label });
            },
            .if_stmt => {
                em.label_counter += 1;
                const id = em.label_counter;
                const end_label = std.fmt.allocPrint(alloc, "Lendif{d}", .{id}) catch return error.KoCompile;
                for (stmt.branches, 0..) |branch, bi| {
                    if (branch.cond) |cond| {
                        try emitExpr(em, code, data, cond);
                        const cseq = try validateExprSeq(em, cond);
                        const ct = (try inferSeqTypes(em, cseq)).get(cseq.result).?;
                        const src_off = em.slotOff(em.tempSlot(cseq.result) + (if (ct == .string_t or ct == .bytes_t) @as(usize, 1) else 0));
                        const next_label = std.fmt.allocPrint(alloc, "Lnext{d}_{d}", .{ id, bi }) catch return error.KoCompile;
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n test rax, rax\n je {s}\n", .{ src_off, next_label });
                        var bstopped = false;
                        try emitStmtsKO(em, branch.body, code, data, kov_off, &bstopped);
                        try Emitter.appendFmt(code, alloc, " jmp {s}\n{s}:\n", .{ end_label, next_label });
                    } else {
                        var bstopped = false;
                        try emitStmtsKO(em, branch.body, code, data, kov_off, &bstopped);
                    }
                }
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{end_label});
            },
            else => return em.unsupported("statement kind outside KO-ABI subset", stmt.line),
        }
    }
}

fn unescapeRaw(alloc: std.mem.Allocator, raw: []const u8) []u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c != '\\') {
            out.append(alloc, c) catch return out.items;
            i += 1;
            continue;
        }
        i += 1;
        if (i >= raw.len) break;
        const e = raw[i];
        i += 1;
        switch (e) {
            'n' => out.append(alloc, '\n') catch return out.items,
            't' => out.append(alloc, '\t') catch return out.items,
            'r' => out.append(alloc, '\r') catch return out.items,
            '\\' => out.append(alloc, '\\') catch return out.items,
            '"' => out.append(alloc, '"') catch return out.items,
            '\'' => out.append(alloc, '\'') catch return out.items,
            '{' => out.append(alloc, '{') catch return out.items,
            '}' => out.append(alloc, '}') catch return out.items,
            '0' => out.append(alloc, 0) catch return out.items,
            'u' => {
                if (i < raw.len and raw[i] == '{') {
                    i += 1;
                    var cp: u32 = 0;
                    while (i < raw.len and raw[i] != '}') {
                        const d = raw[i];
                        const digit: u32 = if (d >= '0' and d <= '9') d - '0' else if (d >= 'a' and d <= 'f') d - 'a' + 10 else if (d >= 'A' and d <= 'F') d - 'A' + 10 else 0;
                        cp = cp * 16 + digit;
                        i += 1;
                    }
                    if (i < raw.len) i += 1;
                    var enc: [4]u8 = undefined;
                    const n = std.unicode.utf8Encode(@intCast(cp), &enc) catch 0;
                    out.appendSlice(alloc, enc[0..n]) catch return out.items;
                } else {
                    out.append(alloc, '\\') catch return out.items;
                    out.append(alloc, 'u') catch return out.items;
                }
            },
            else => out.append(alloc, e) catch return out.items,
        }
    }
    return out.toOwnedSlice(alloc) catch return out.items;
}

fn asmEscape(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, bytes: []const u8) void {
    for (bytes) |b| {
        switch (b) {
            '\n' => buf.appendSlice(alloc, "\n") catch {},
            '\t' => buf.appendSlice(alloc, "\t") catch {},
            '\r' => buf.appendSlice(alloc, "\r") catch {},
            '\\' => buf.appendSlice(alloc, "\\") catch {},
            '"' => buf.appendSlice(alloc, "\"") catch {},
            0x20...0x21, 0x23...0x5B, 0x5D...0x7E => buf.append(alloc, b) catch {},
            else => {
                const esc = std.fmt.allocPrint(alloc, "\\{o:0>3}", .{b}) catch continue;
                buf.appendSlice(alloc, esc) catch {};
            },
        }
    }
}

const TEMP_BIAS_STEP: usize = 64;

const ValType = enum { int_t, freal_t, booling_t, string_t, bytes_t, list_int_t, list_freal_t, list_booling_t, list_string_t, list_bytes_t, dict_ii, dict_if, dict_ib, dict_is, dict_iy, dict_si, dict_sf, dict_sb, dict_ss, dict_sy };

fn typeOfName(name: []const u8) ?ValType {
    if (std.mem.eql(u8, name, "int")) return .int_t;
    if (std.mem.eql(u8, name, "freal")) return .freal_t;
    if (std.mem.eql(u8, name, "booling")) return .booling_t;
    if (std.mem.eql(u8, name, "string")) return .string_t;
    if (std.mem.eql(u8, name, "bytes")) return .bytes_t;
    if (std.mem.eql(u8, name, "list_int")) return .list_int_t;
    if (std.mem.eql(u8, name, "list_freal")) return .list_freal_t;
    if (std.mem.eql(u8, name, "list_booling")) return .list_booling_t;
    if (std.mem.eql(u8, name, "list_string")) return .list_string_t;
    if (std.mem.eql(u8, name, "list_bytes")) return .list_bytes_t;
    if (std.mem.eql(u8, name, "dict_ii")) return .dict_ii;
    if (std.mem.eql(u8, name, "dict_if")) return .dict_if;
    if (std.mem.eql(u8, name, "dict_ib")) return .dict_ib;
    if (std.mem.eql(u8, name, "dict_is")) return .dict_is;
    if (std.mem.eql(u8, name, "dict_iy")) return .dict_iy;
    if (std.mem.eql(u8, name, "dict_si")) return .dict_si;
    if (std.mem.eql(u8, name, "dict_sf")) return .dict_sf;
    if (std.mem.eql(u8, name, "dict_sb")) return .dict_sb;
    if (std.mem.eql(u8, name, "dict_ss")) return .dict_ss;
    if (std.mem.eql(u8, name, "dict_sy")) return .dict_sy;
    return null;
}

fn isComparisonOp(name: []const u8) bool {
    return std.mem.eql(u8, name, "<") or std.mem.eql(u8, name, ">") or std.mem.eql(u8, name, "<=") or std.mem.eql(u8, name, ">=") or std.mem.eql(u8, name, "==") or std.mem.eql(u8, name, "!=");
}

fn inferSeqTypes(em: *Emitter, seq: ssa.Seq) diag_mod.CompileError!std.AutoHashMap(u32, ValType) {
    var types = std.AutoHashMap(u32, ValType).init(em.alloc);
    for (seq.instrs) |ins| {
        const t: ValType = switch (ins.op) {
            .const_int => .int_t,
            .const_freal => .freal_t,
            .const_bool => .booling_t,
            .const_string => .string_t,
            .load_var => blk: {
                if (em.var_types.get(ins.name)) |tn| {
                    break :blk typeOfName(tn) orelse return em.unsupported("unsupported variable type", ins.line);
                }
                if (em.cur_class) |class_stmt| {
                    if (fieldTypeOf(class_stmt, ins.name)) |fty| break :blk fty;
                }
                return em.unsupported("load of undeclared variable", ins.line);
            },
            .neg => types.get(ins.lhs) orelse return em.unsupported("neg of unknown temp", ins.line),
            .binary => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("binary with unknown left temp", ins.line);
                const rt = types.get(ins.rhs) orelse return em.unsupported("binary with unknown right temp", ins.line);
                if (lt != rt) return em.unsupported("mixed-type binary operands are outside the KO-ABI subset", ins.line);
                if (isListType(lt) and !std.mem.eql(u8, ins.name, "+") and !std.mem.eql(u8, ins.name, "==") and !std.mem.eql(u8, ins.name, "!=")) return em.unsupported("only concatenation and equality are supported on lists in the KO-ABI subset", ins.line);
                if (isDictType(lt) and !std.mem.eql(u8, ins.name, "==") and !std.mem.eql(u8, ins.name, "!=")) return em.unsupported("only equality operators are supported on dicts in the KO-ABI subset", ins.line);
                if (isComparisonOp(ins.name)) {
                    if (lt == .bytes_t and !std.mem.eql(u8, ins.name, "==") and !std.mem.eql(u8, ins.name, "!=")) return em.unsupported("ordering comparison on bytes is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    break :blk .booling_t;
                }
                if ((lt == .string_t or lt == .bytes_t) and !std.mem.eql(u8, ins.name, "+")) return em.unsupported("operator on string/bytes outside the KO-ABI subset", ins.line);
                if (std.mem.eql(u8, ins.name, "%") and lt == .freal_t) return em.unsupported("freal remainder is a runtime TypeError, outside the KO-ABI subset", ins.line);
                break :blk lt;
            },
            .logic => blk: {
                const rhs = ins.expr.?.rhs orelse return em.unsupported("logic without right operand", ins.line);
                em.validate_depth += TEMP_BIAS_STEP;
                _ = try validateExprSeq(em, rhs);
                em.validate_depth -= TEMP_BIAS_STEP;
                break :blk .booling_t;
            },
            .slice => blk: {
                const lt = types.get(ins.lhs) orelse blk2: {
                    const be = ins.base_expr orelse return em.unsupported("slice without base", ins.line);
                    if (be.kind == .ident) {
                        if (em.var_types.get(be.name)) |tn| {
                            break :blk2 typeOfName(tn) orelse return em.unsupported("slice of non-list", ins.line);
                        }
                        if (em.cur_class) |cs| {
                            if (fieldTypeOf(cs, be.name)) |fty| break :blk2 fty;
                        }
                        return em.unsupported("slice without base", ins.line);
                    }
                    if (be.kind == .member) {
                        const lhs = be.lhs orelse return em.unsupported("slice without base", ins.line);
                        if (lhs.kind != .ident) return em.unsupported("slice requires a list variable", ins.line);
                        const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("slice of non-list", ins.line);
                        break :blk2 fieldTypeOf(class_stmt, be.name) orelse return em.unsupported("unknown field", ins.line);
                    }
                    return em.unsupported("slice base must be a list variable or field", ins.line);
                };
                if (!isListType(lt)) return em.unsupported("slice is only supported on lists in the KO-ABI subset", ins.line);
                const parts: [3]u32 = .{ ins.rhs, @intCast(ins.extra & 0xFFFF), @intCast(ins.extra >> 16) };
                for (parts) |pid| {
                    if (pid != 0) {
                        const pt = types.get(pid) orelse return em.unsupported("slice bound of unknown temp", ins.line);
                        if (pt != .int_t) return em.unsupported("slice bounds must be int", ins.line);
                    }
                }
                break :blk lt;
            },
            .dict_index => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("dict index of unknown temp", ins.line);
                const rt = types.get(ins.rhs) orelse return em.unsupported("dict index with unknown key temp", ins.line);
                if (!isDictType(lt)) return em.unsupported("dict index is only supported on dicts in the KO-ABI subset", ins.line);
                if (rt != dictKeyTypeOf(lt)) return em.unsupported("dict key type mismatch", ins.line);
                break :blk dictValTypeOf(lt);
            },
            .index => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("index of unknown temp", ins.line);
                const rt = types.get(ins.rhs) orelse return em.unsupported("index with unknown key temp", ins.line);
                if (!isListType(lt)) return em.unsupported("index is only supported on lists in the KO-ABI subset", ins.line);
                if (rt != .int_t) return em.unsupported("list index must be int", ins.line);
                break :blk listElemType(lt);
            },
            .len => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("len of unknown temp", ins.line);
                if (lt != .string_t and lt != .bytes_t and !isListType(lt) and !isDictType(lt)) return em.unsupported("len is only supported on string/bytes/lists/dicts in the KO-ABI subset", ins.line);
                break :blk .int_t;
            },
            .convert => blk: {
                const st = types.get(ins.lhs) orelse return em.unsupported("convert of unknown temp", ins.line);
                if (std.mem.eql(u8, ins.name, "int")) {
                    if (st == .booling_t) return em.unsupported("booling to int conversion is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    break :blk .int_t;
                }
                if (std.mem.eql(u8, ins.name, "freal")) {
                    if (st == .booling_t) return em.unsupported("booling to freal conversion is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    break :blk .freal_t;
                }
                if (std.mem.eql(u8, ins.name, "bytes")) {
                    if (st == .booling_t or st == .freal_t) return em.unsupported("conversion to bytes outside the KO-ABI subset", ins.line);
                    break :blk .bytes_t;
                }
                if (std.mem.eql(u8, ins.name, "string")) {
                    if (st != .string_t) return em.unsupported("non-string to string conversion is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    break :blk .string_t;
                }
                if (std.mem.eql(u8, ins.name, "booling")) {
                    if (st != .booling_t) return em.unsupported("non-booling to booling conversion is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    break :blk .booling_t;
                }
                return em.unsupported("conversion target outside KO-ABI subset", ins.line);
            },
            .ext => blk: {
                const e = ins.expr.?;
                if (e.kind == .member) {
                    const lhs = e.lhs orelse return em.unsupported("member without instance", ins.line);
                    if (lhs.kind != .ident) return em.unsupported("member access requires an instance variable", ins.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member access on non-instance variable", ins.line);
                    break :blk fieldTypeOf(class_stmt, e.name) orelse return em.unsupported("unknown field", ins.line);
                }
                if (e.kind == .call_method) {
                    const lhs = e.lhs orelse return em.unsupported("method call without instance", ins.line);
                    if (lhs.kind != .ident) return em.unsupported("method call requires an instance variable", ins.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("method call on non-instance variable", ins.line);
                    const mstmt = findMethod(class_stmt, e.name) orelse return em.unsupported("unknown method", ins.line);
                    if (mstmt.generic_params.len > 0) return em.unsupported("generic method calls are outside the KO-ABI subset", ins.line);
                    if (e.args.len != mstmt.params.len) return em.unsupported("method argument count mismatch", ins.line);
                    em.validate_depth += TEMP_BIAS_STEP;
                for (e.args) |a| _ = try validateExprSeq(em, a);
                em.validate_depth -= TEMP_BIAS_STEP;
                    break :blk em.method_ret.get(mstmt) orelse return em.unsupported("cannot determine method return type", ins.line);
                }
                if (e.kind == .dict_lit) {
                    if (e.args.len == 0) return em.unsupported("empty dict literal is outside the KO-ABI subset", ins.line);
                    if (e.args.len % 2 != 0) return em.unsupported("dict literal with odd entry count", ins.line);
                    var key_ty: ?ValType = null;
                    var val_ty: ?ValType = null;
                    em.validate_depth += TEMP_BIAS_STEP;
                    var didx: usize = 0;
                    while (didx < e.args.len) : (didx += 2) {
                        const kseq = try validateExprSeq(em, e.args[didx]);
                        const kt = (try inferSeqTypes(em, kseq)).get(kseq.result).?;
                        if (kt != .int_t and kt != .string_t) return em.unsupported("only int/string dict keys are in the KO-ABI subset", e.args[didx].line);
                        if (key_ty) |prev| {
                            if (prev != kt) return em.unsupported("mixed dict key types", e.args[didx].line);
                        } else key_ty = kt;
                        const vseq = try validateExprSeq(em, e.args[didx + 1]);
                        const vt = (try inferSeqTypes(em, vseq)).get(vseq.result).?;
                        if (listTypeForElem(vt) == null) return em.unsupported("unsupported dict value type in the KO-ABI subset", e.args[didx + 1].line);
                        if (val_ty) |prev| {
                            if (prev != vt) return em.unsupported("only homogeneous dict values are in the KO-ABI subset", e.args[didx + 1].line);
                        } else val_ty = vt;
                    }
                    em.validate_depth -= TEMP_BIAS_STEP;
                    break :blk dictTypeFor(key_ty.?, val_ty.?) orelse return em.unsupported("unsupported dict type combination", ins.line);
                }
                if (e.kind == .list_lit) {
                    if (e.args.len == 0) return em.unsupported("empty list literal is null in the runtime, outside the KO-ABI subset", ins.line);
                    var elem_ty: ?ValType = null;
                    em.validate_depth += TEMP_BIAS_STEP;
                    for (e.args) |el| {
                        const eseq = try validateExprSeq(em, el);
                        const et = (try inferSeqTypes(em, eseq)).get(eseq.result).?;
                        if (listTypeForElem(et) == null) return em.unsupported("only homogeneous scalar lists are in the KO-ABI subset", el.line);
                        if (elem_ty) |prev| {
                            if (prev != et) return em.unsupported("only homogeneous lists are in the KO-ABI subset", el.line);
                        } else elem_ty = et;
                    }
                    em.validate_depth -= TEMP_BIAS_STEP;
                    break :blk listTypeForElem(elem_ty.?).?;
                }
                if (e.kind != .call_user) return em.unsupported("expression operator outside KO-ABI subset", ins.line);
                const fstmt = em.funcs.get(e.name) orelse return em.unsupported("call to unknown function", ins.line);
                if (fstmt.generic_params.len > 0 or e.static_arity < 0) return em.unsupported("generic function calls are outside the KO-ABI subset", ins.line);
                if (e.args.len != fstmt.params.len) return em.unsupported("function argument count mismatch", ins.line);
                const rt = em.func_ret.get(e.name) orelse return em.unsupported("cannot determine function return type", ins.line);
                em.validate_depth += TEMP_BIAS_STEP;
                for (e.args) |a| _ = try validateExprSeq(em, a);
                em.validate_depth -= TEMP_BIAS_STEP;
                break :blk rt;
            },
            else => return em.unsupported("expression operator outside KO-ABI subset", ins.line),
        };
        types.put(ins.dst, t) catch return error.KoCompile;
    }
    return types;
}

fn validateExprSeq(em: *Emitter, expr: *ast.Expr) diag_mod.CompileError!ssa.Seq {
    const seq = em.seqs.get(expr) orelse return em.unsupported("missing SSA sequence", expr.line);
    var seq_max: u32 = 0;
    for (seq.instrs) |ins| {
        if (ins.dst > seq_max) seq_max = ins.dst;
        if (ins.dst > em.max_dst) em.max_dst = ins.dst;
    }
    const extent = em.validate_depth + @as(usize, seq_max);
    if (extent > em.max_temp_extent) em.max_temp_extent = extent;
    _ = try inferSeqTypes(em, seq);
    return seq;
}

fn emitExpr(em: *Emitter, buf: *std.ArrayList(u8), data: *std.ArrayList(u8), expr: *ast.Expr) diag_mod.CompileError!void {
    const seq = try validateExprSeq(em, expr);
    const types = try inferSeqTypes(em, seq);
    for (seq.instrs) |ins| {
        const dst_off = em.slotOff(em.tempSlot(ins.dst));
        switch (ins.op) {
            .const_int => try Emitter.appendFmt(buf, em.alloc, " movabs rax, {d}\n mov [rbp-{d}], rax\n", .{ ins.int_val, dst_off }),
            .const_bool => try Emitter.appendFmt(buf, em.alloc, " mov rax, {d}\n mov [rbp-{d}], rax\n", .{ @as(u32, if (ins.bool_val) 1 else 0), dst_off }),
            .const_freal => try Emitter.appendFmt(buf, em.alloc, " movabs rax, {d}\n mov [rbp-{d}], rax\n", .{ @as(u64, @bitCast(ins.freal_val)), dst_off }),
            .const_string => {
                const bytes = unescapeRaw(em.alloc, ins.str_val);
                const label = std.fmt.allocPrint(em.alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                em.str_counter += 1;
                try Emitter.appendFmt(buf, em.alloc, " lea rax, [rip + {s}]\n mov [rbp-{d}], rax\n mov qword ptr [rbp-{d}], {d}\n", .{ label, dst_off, em.slotOff(em.tempSlot(ins.dst) + 1), bytes.len });
                data.appendSlice(em.alloc, label) catch return error.KoCompile;
                data.appendSlice(em.alloc, ": .ascii \"") catch return error.KoCompile;
                asmEscape(data, em.alloc, bytes);
                data.appendSlice(em.alloc, "\"\n") catch return error.KoCompile;
            },
            .load_var => {
                const lt2 = types.get(ins.dst).?;
                if (em.vars.get(ins.name)) |vi| {
                    if (em.ref_params.contains(ins.name)) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax]\n mov [rbp-{d}], rcx\n", .{ em.slotOff(vi), dst_off });
                        if (lt2 == .string_t or lt2 == .bytes_t) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rax+8]\n mov [rbp-{d}], rcx\n", .{em.slotOff(em.tempSlot(ins.dst) + 1)});
                        }
                    } else if (lt2 == .string_t or lt2 == .bytes_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), dst_off, em.slotOff(vi + 1), em.slotOff(em.tempSlot(ins.dst) + 1) });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), dst_off });
                    }
                } else if (em.cur_class) |class_stmt| {
                    const foff = (fieldOffset(class_stmt, ins.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax+{d}]\n mov [rbp-{d}], rcx\n", .{ em.slotOff(em.self_slot), foff, dst_off });
                    if (lt2 == .string_t or lt2 == .bytes_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rax+{d}]\n mov [rbp-{d}], rcx\n", .{ foff + 8, em.slotOff(em.tempSlot(ins.dst) + 1) });
                    }
                } else return em.unsupported("load of undeclared variable", ins.line);
            },
            .neg => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                if (types.get(ins.lhs).? == .freal_t) {
                    try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n movabs rax, 0x8000000000000000\n movq xmm1, rax\n xorpd xmm0, xmm1\n movq [rbp-{d}], xmm0\n", .{ loff, dst_off });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n neg rax\n mov [rbp-{d}], rax\n", .{ loff, dst_off });
                }
            },
            .binary => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                const roff = em.slotOff(em.tempSlot(ins.rhs));
                const lt = types.get(ins.lhs).?;
                if (isDictType(lt)) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov rdx, [rbp-{d}]\n mov r8, {d}\n call ko_rt_dict_equal\n", .{ loff, roff, dictPacked(lt) });
                    if (std.mem.eql(u8, ins.name, "==")) {
                        try Emitter.appendFmt(buf, em.alloc, " test eax, eax\n setne al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{dst_off});
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " test eax, eax\n sete al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{dst_off});
                    }
                } else if (isListType(lt)) {
                    if (std.mem.eql(u8, ins.name, "+")) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov rdx, [rbp-{d}]\n mov r8, {d}\n call ko_rt_list_concat\n mov [rbp-{d}], rax\n", .{ loff, roff, listElemSlots(lt), dst_off });
                    } else {
                        const eq_kind: u32 = if (lt == .list_freal_t) 1 else if (lt == .list_string_t or lt == .list_bytes_t) 2 else 0;
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov rdx, [rbp-{d}]\n mov r8, {d}\n mov r9, {d}\n call ko_rt_list_equal\n", .{ loff, roff, listElemSlots(lt), eq_kind });
                        if (std.mem.eql(u8, ins.name, "==")) {
                            try Emitter.appendFmt(buf, em.alloc, " test eax, eax\n setne al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{dst_off});
                        } else {
                            try Emitter.appendFmt(buf, em.alloc, " test eax, eax\n sete al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{dst_off});
                        }
                    }
                } else if (lt == .string_t or lt == .bytes_t) {
                    if (isComparisonOp(ins.name)) {
                        const cc: []const u8 = blkcmp3: {
                            if (std.mem.eql(u8, ins.name, "<")) break :blkcmp3 "setl";
                            if (std.mem.eql(u8, ins.name, ">")) break :blkcmp3 "setg";
                            if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp3 "setle";
                            if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp3 "setge";
                            if (std.mem.eql(u8, ins.name, "==")) break :blkcmp3 "sete";
                            break :blkcmp3 "setne";
                        };
                        try Emitter.appendFmt(buf, em.alloc, " lea rcx, [rbp-{d}]\n lea rdx, [rbp-{d}]\n call ko_rt_str_cmp\n cmp eax, 0\n {s} al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{ loff, roff, cc, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " lea rcx, [rbp-{d}]\n lea rdx, [rbp-{d}]\n lea r8, [rbp-{d}]\n call ko_rt_str_concat\n", .{ loff, roff, dst_off });
                    }
                } else if (lt == .freal_t) {
                    if (isComparisonOp(ins.name)) {
                        em.label_counter += 1;
                        const nan_label = std.fmt.allocPrint(em.alloc, "Lfnan{d}", .{em.label_counter}) catch return error.KoCompile;
                        const done_label = std.fmt.allocPrint(em.alloc, "Lfend{d}", .{em.label_counter}) catch return error.KoCompile;
                        const cc: []const u8 = blkcmp: {
                            if (std.mem.eql(u8, ins.name, "<")) break :blkcmp "setb";
                            if (std.mem.eql(u8, ins.name, ">")) break :blkcmp "seta";
                            if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp "setbe";
                            if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp "setae";
                            if (std.mem.eql(u8, ins.name, "==")) break :blkcmp "sete";
                            break :blkcmp "setne";
                        };
                        const nan_val: u32 = if (std.mem.eql(u8, ins.name, "!=")) 1 else 0;
                        try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n movq xmm1, [rbp-{d}]\n ucomisd xmm0, xmm1\n jp {s}\n {s} al\n movzx rax, al\n jmp {s}\n{s}: mov rax, {d}\n{s}: mov [rbp-{d}], rax\n", .{ loff, roff, nan_label, cc, done_label, nan_label, nan_val, done_label, dst_off });
                    } else if (std.mem.eql(u8, ins.name, "%")) {
                        return em.unsupported("freal remainder is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    } else {
                        const mnemonic: []const u8 = blkf: {
                            if (std.mem.eql(u8, ins.name, "+")) break :blkf "addsd";
                            if (std.mem.eql(u8, ins.name, "-")) break :blkf "subsd";
                            if (std.mem.eql(u8, ins.name, "*")) break :blkf "mulsd";
                            break :blkf "divsd";
                        };
                        try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n movq xmm1, [rbp-{d}]\n {s} xmm0, xmm1\n movq [rbp-{d}], xmm0\n", .{ loff, roff, mnemonic, dst_off });
                    }
                } else if (std.mem.eql(u8, ins.name, "+")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n add rax, [rbp-{d}]\n\n mov [rbp-{d}], rax\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "-")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n sub rax, [rbp-{d}]\n\n mov [rbp-{d}], rax\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "*")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n imul rax, [rbp-{d}]\n\n mov [rbp-{d}], rax\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "/")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n test rcx, rcx\n je Ldiv0\n cqo\n idiv rcx\n\n mov [rbp-{d}], rax\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "%")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n test rcx, rcx\n je Ldiv0\n cqo\n idiv rcx\n mov rax, rdx\n\n mov [rbp-{d}], rax\n", .{ loff, roff, dst_off });
                } else {
                    const cc: []const u8 = blkcmp2: {
                        if (std.mem.eql(u8, ins.name, "<")) break :blkcmp2 "setl";
                        if (std.mem.eql(u8, ins.name, ">")) break :blkcmp2 "setg";
                        if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp2 "setle";
                        if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp2 "setge";
                        if (std.mem.eql(u8, ins.name, "==")) break :blkcmp2 "sete";
                        break :blkcmp2 "setne";
                    };
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n cmp rax, [rbp-{d}]\n {s} al\n movzx rax, al\n\n mov [rbp-{d}], rax\n", .{ loff, roff, cc, dst_off });
                }
            },
            .len => {
                const lt3 = types.get(ins.lhs).?;
                if (isDictType(lt3)) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rax, [rax+8]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(ins.lhs)), dst_off });
                } else if (isListType(lt3)) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n call ko_rt_list_len\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(ins.lhs)), dst_off });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(ins.lhs) + 1), dst_off });
                }
            },
            .slice => {
                em.label_counter += 1;
                const iid = em.label_counter;
                const fail_idx_label = std.fmt.allocPrint(em.alloc, "LfailSliceIdx{d}", .{iid}) catch return error.KoCompile;
                const fail_step_label = std.fmt.allocPrint(em.alloc, "LfailSliceStep{d}", .{iid}) catch return error.KoCompile;
                const zero_label = std.fmt.allocPrint(em.alloc, "LsliceZero{d}", .{iid}) catch return error.KoCompile;
                const store_label = std.fmt.allocPrint(em.alloc, "LsliceStore{d}", .{iid}) catch return error.KoCompile;
                const done_label = std.fmt.allocPrint(em.alloc, "LsliceDone{d}", .{iid}) catch return error.KoCompile;
                if (ins.base_expr) |be| {
                    if (be.kind == .ident and em.vars.contains(be.name)) {
                        const vi = em.vars.get(be.name).?;
                        if (em.ref_params.contains(be.name)) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rax, [rax]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), em.cur_kov_off });
                        } else {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), em.cur_kov_off });
                        }
                    } else if (be.kind == .ident and em.cur_class != null) {
                        const foff = (fieldOffset(em.cur_class.?, be.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.self_slot), foff, em.cur_kov_off });
                    } else if (be.kind == .member) {
                        const lhs = be.lhs.?;
                        if (lhs.kind != .ident) return em.unsupported("slice requires a list variable", ins.line);
                        const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("slice of non-list", ins.line);
                        const foff = (fieldOffset(class_stmt, be.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.vars.get(lhs.name).?), foff, em.cur_kov_off });
                    } else return em.unsupported("slice base must be a list variable or field", ins.line);
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(ins.lhs)), em.cur_kov_off });
                }
                try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n call ko_rt_list_len\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off, em.cur_kov_off - 8 });
                if (ins.rhs != 0) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(ins.rhs)), em.cur_kov_off - 16 });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov qword ptr [rbp-{d}], 0\n", .{em.cur_kov_off - 16});
                }
                const end_id: u32 = @intCast(ins.extra & 0xFFFF);
                const step_id: u32 = @intCast(ins.extra >> 16);
                if (end_id != 0) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(end_id)), dst_off });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off - 8, dst_off });
                }
                if (step_id != 0) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(step_id)), em.slotOff(em.tempSlot(ins.dst) + 1) });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov qword ptr [rbp-{d}], 1\n", .{em.slotOff(em.tempSlot(ins.dst) + 1)});
                }
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n cmp rax, 1\n jl {s}\n mov rax, [rbp-{d}]\n cmp rax, 0\n jl {s}\n mov rax, [rbp-{d}]\n cmp rax, [rbp-{d}]\n jl {s}\n cmp rax, [rbp-{d}]\n jg {s}\n", .{ em.slotOff(em.tempSlot(ins.dst) + 1), fail_step_label, em.cur_kov_off - 16, fail_idx_label, dst_off, em.cur_kov_off - 16, fail_idx_label, em.cur_kov_off - 8, fail_idx_label });
                try Emitter.appendFmt(buf, em.alloc, " cmp rax, [rbp-{d}]\n je {s}\n sub rax, [rbp-{d}]\n dec rax\n cqo\n idiv qword ptr [rbp-{d}]\n inc rax\n jmp {s}\n{s}:\n xor eax, eax\n{s}:\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off - 16, zero_label, em.cur_kov_off - 16, em.slotOff(em.tempSlot(ins.dst) + 1), store_label, zero_label, store_label, dst_off });
                try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov rdx, [rbp-{d}]\n mov r8, [rbp-{d}]\n mov r9, [rbp-{d}]\n call ko_rt_make_slice\n mov [rbp-{d}], rax\n jmp {s}\n", .{ em.cur_kov_off, em.cur_kov_off - 16, em.slotOff(em.tempSlot(ins.dst) + 1), dst_off, dst_off, done_label });
                const step_msg = std.fmt.allocPrint(em.alloc, "RangeError: slice step must be at least 1 at line {d} ({s})", .{ ins.line, em.source_name }) catch return error.KoCompile;
                try emitFailBlock(em, buf, data, fail_step_label, step_msg, 3);
                const bounds_msg = std.fmt.allocPrint(em.alloc, "IndexError: slice bounds out of range at line {d} ({s})", .{ ins.line, em.source_name }) catch return error.KoCompile;
                try emitFailBlock(em, buf, data, fail_idx_label, bounds_msg, 3);
                try Emitter.appendFmt(buf, em.alloc, "{s}:\n", .{done_label});
            },
            .dict_index => {
                const lt_d = types.get(ins.lhs).?;
                const vt_d = dictValTypeOf(lt_d);
                em.label_counter += 1;
                const iid = em.label_counter;
                const fail_label = std.fmt.allocPrint(em.alloc, "LfailKey{d}", .{iid}) catch return error.KoCompile;
                const done_label = std.fmt.allocPrint(em.alloc, "LdictDone{d}", .{iid}) catch return error.KoCompile;
                try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n lea r8, [rbp-{d}]\n call ko_rt_dict_find\n test rax, rax\n je {s}\n mov rcx, [rax]\n mov [rbp-{d}], rcx\n", .{ em.slotOff(em.tempSlot(ins.lhs)), dictPacked(lt_d), em.slotOff(em.tempSlot(ins.rhs)), fail_label, dst_off });
                if (vt_d == .string_t or vt_d == .bytes_t) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rax+8]\n mov [rbp-{d}], rcx\n jmp {s}\n", .{ em.slotOff(em.tempSlot(ins.dst) + 1), done_label });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " jmp {s}\n", .{done_label});
                }
                const key_msg = std.fmt.allocPrint(em.alloc, "KeyError: dict key not found at line {d} ({s})", .{ ins.line, em.source_name }) catch return error.KoCompile;
                try emitFailBlock(em, buf, data, fail_label, key_msg, 3);
                try Emitter.appendFmt(buf, em.alloc, "{s}:\n", .{done_label});
            },
            .index => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                const roff = em.slotOff(em.tempSlot(ins.rhs));
                const lt_idx = types.get(ins.lhs).?;
                const ety_idx = listElemType(lt_idx);
                const is_pair_idx = ety_idx == .string_t or ety_idx == .bytes_t;
                em.label_counter += 1;
                const iid = em.label_counter;
                const fail_label = std.fmt.allocPrint(em.alloc, "LfailIdx{d}", .{iid}) catch return error.KoCompile;
                const done_label = std.fmt.allocPrint(em.alloc, "LidxDone{d}", .{iid}) catch return error.KoCompile;
                const view_label = std.fmt.allocPrint(em.alloc, "LidxView{d}", .{iid}) catch return error.KoCompile;
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n cmp qword ptr [rax], 2\n je {s}\n cmp rcx, [rax+8]\n jae {s}\n", .{ loff, roff, view_label, fail_label });
                if (is_pair_idx) {
                    try Emitter.appendFmt(buf, em.alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rax+rcx*8+16]\n mov [rbp-{d}], rdx\n mov rdx, [rax+rcx*8+24]\n mov [rbp-{d}], rdx\n jmp {s}\n", .{ dst_off, em.slotOff(em.tempSlot(ins.dst) + 1), done_label });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rax+rcx*8+16]\n mov [rbp-{d}], rax\n jmp {s}\n", .{ dst_off, done_label });
                }
                try Emitter.appendFmt(buf, em.alloc, "{s}:\n cmp rcx, [rax+32]\n jae {s}\n mov r8, [rax+16]\n mov r9, [rax+24]\n imul rcx, r9\n add rcx, r8\n mov rax, [rax+8]\n", .{ view_label, fail_label });
                if (is_pair_idx) {
                    try Emitter.appendFmt(buf, em.alloc, " lea rcx, [rcx+rcx]\n mov rdx, [rax+rcx*8+16]\n mov [rbp-{d}], rdx\n mov rdx, [rax+rcx*8+24]\n mov [rbp-{d}], rdx\n jmp {s}\n", .{ dst_off, em.slotOff(em.tempSlot(ins.dst) + 1), done_label });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rax+rcx*8+16]\n mov [rbp-{d}], rax\n jmp {s}\n", .{ dst_off, done_label });
                }
                const idx_msg = std.fmt.allocPrint(em.alloc, "IndexError: list index out of range at line {d} ({s})", .{ ins.line, em.source_name }) catch return error.KoCompile;
                try emitFailBlock(em, buf, data, fail_label, idx_msg, 3);
                try Emitter.appendFmt(buf, em.alloc, "{s}:\n", .{done_label});
            },
            .convert => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                const st = types.get(ins.lhs).?;
                if (std.mem.eql(u8, ins.name, "freal")) {
                    if (st == .freal_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ loff, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " cvtsi2sd xmm0, qword ptr [rbp-{d}]\n movq [rbp-{d}], xmm0\n", .{ loff, dst_off });
                    }
                } else if (std.mem.eql(u8, ins.name, "int")) {
                    if (st == .freal_t) {
                        try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n cvttsd2si rax, xmm0\n mov [rbp-{d}], rax\n", .{ loff, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ loff, dst_off });
                    }
                } else if (std.mem.eql(u8, ins.name, "string") or std.mem.eql(u8, ins.name, "bytes")) {
                    if (st == .bytes_t and std.mem.eql(u8, ins.name, "string")) return em.unsupported("bytes to string conversion is a runtime TypeError, outside the KO-ABI subset", ins.line);
                    if (st == .int_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n lea rdx, [rbp-{d}]\n call ko_rt_bytes_zero\n", .{ loff, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ loff, dst_off, em.slotOff(em.tempSlot(ins.lhs) + 1), em.slotOff(em.tempSlot(ins.dst) + 1) });
                    }
                } else if (std.mem.eql(u8, ins.name, "booling")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n test rax, rax\n setne al\n movzx rax, al\n mov [rbp-{d}], rax\n", .{ loff, dst_off });
                } else return em.unsupported("conversion target outside KO-ABI subset", ins.line);
            },
            .logic => {
                const rhs_expr = ins.expr.?.rhs.?;
                const is_and = std.mem.eql(u8, ins.name, "&&");
                em.label_counter += 1;
                const short_label = std.fmt.allocPrint(em.alloc, "Llogic{d}", .{em.label_counter}) catch return error.KoCompile;
                const end_label = std.fmt.allocPrint(em.alloc, "LlogicEnd{d}", .{em.label_counter}) catch return error.KoCompile;
                const lhs_t = types.get(ins.lhs).?;
                const loff = em.slotOff(em.tempSlot(ins.lhs) + (if (lhs_t == .string_t or lhs_t == .bytes_t) @as(usize, 1) else 0));
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n test rax, rax\n", .{loff});
                if (is_and) {
                    try Emitter.appendFmt(buf, em.alloc, " je {s}\n", .{short_label});
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " jne {s}\n", .{short_label});
                }
                try emitExpr(em, buf, data, rhs_expr);
                const rhs_seq = try validateExprSeq(em, rhs_expr);
                const rhs_t = (try inferSeqTypes(em, rhs_seq)).get(rhs_seq.result).?;
                const roff = em.slotOff(em.tempSlot(rhs_seq.result) + (if (rhs_t == .string_t or rhs_t == .bytes_t) @as(usize, 1) else 0));
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n test rax, rax\n setne al\n movzx rax, al\n mov [rbp-{d}], rax\n jmp {s}\n{s}: mov qword ptr [rbp-{d}], {d}\n{s}:\n", .{ roff, dst_off, end_label, short_label, dst_off, if (is_and) @as(u32, 0) else 1, end_label });
            },
            .ext => blkext: {
                const call_expr = ins.expr.?;
                if (call_expr.kind == .member) {
                    const lhs = call_expr.lhs.?;

                    if (lhs.kind != .ident) return em.unsupported("member access requires an instance variable", ins.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("member access on non-instance variable", ins.line);
                    const fty = fieldTypeOf(class_stmt, call_expr.name) orelse return em.unsupported("unknown field", ins.line);
                    const foff = (fieldOffset(class_stmt, call_expr.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rax+{d}]\n mov [rbp-{d}], rcx\n", .{ em.slotOff(em.vars.get(lhs.name).?), foff, dst_off });
                    if (fty == .string_t or fty == .bytes_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rax+{d}]\n mov [rbp-{d}], rcx\n", .{ foff + 8, em.slotOff(em.tempSlot(ins.dst) + 1) });
                    }
                    break :blkext;
                }
                if (call_expr.kind == .call_method) {
                    const lhs = call_expr.lhs.?;

                    if (lhs.kind != .ident) return em.unsupported("method call requires an instance variable", ins.line);
                    const class_stmt = em.instanceClassOfVar(lhs.name) orelse return em.unsupported("method call on non-instance variable", ins.line);
                    const mstmt = findMethod(class_stmt, call_expr.name) orelse return em.unsupported("unknown method", ins.line);
                    if (mstmt.generic_params.len > 0) return em.unsupported("generic method calls are outside the KO-ABI subset", ins.line);
                    if (call_expr.args.len != mstmt.params.len) return em.unsupported("method argument count mismatch", ins.line);
                    const staging_base = em.call_staging.get(call_expr) orelse return em.unsupported("missing call staging", ins.line);
                    try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n call ko_rt_clone_instance\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.vars.get(lhs.name).?), classSlotCount(class_stmt), em.slotOff(staging_base) });
                    var comp_index: usize = staging_base + 1;
                    for (mstmt.params, 0..) |param, pi| {
                        const arg = call_expr.args[pi];
                    if (param.is_ref) {
                        const pt_ref = em.ref_types.get(.{ .owner = 
mstmt
, .idx = @intCast(pi) }) orelse return em.unsupported("cannot determine reference parameter type", ins.line);
                        const stage_off = em.slotOff(comp_index);
                        if (arg.kind == .ident) {
                            if (em.vars.get(arg.name)) |vi| {
                                const at_ref = typeOfName(em.var_types.get(arg.name).?) orelse return em.unsupported("unsupported reference argument type", ins.line);
                                if (at_ref != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                                if (em.ref_params.contains(arg.name)) {
                                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), stage_off });
                                } else {
                                    try Emitter.appendFmt(buf, em.alloc, " lea rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), stage_off });
                                }
                            } else if (em.cur_class) |cs| {
                                const fty = fieldTypeOf(cs, arg.name) orelse return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                                if (fty != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                                const foff = (fieldOffset(cs, arg.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n lea rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.self_slot), foff, stage_off });
                            } else return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                        } else if (arg.kind == .member) {
                            const arg_lhs = arg.lhs.?;

                            if (arg_lhs.kind != .ident) return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                            const arg_class = em.instanceClassOfVar(arg_lhs.name) orelse return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                            const fty = fieldTypeOf(arg_class, arg.name) orelse return em.unsupported("unknown field", ins.line);
                            if (fty != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                            const foff = (fieldOffset(arg_class, arg.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n lea rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.vars.get(arg_lhs.name).?), foff, stage_off });
                        } else return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                        comp_index += 1;
                        continue;
                    }
                        em.temp_bias += TEMP_BIAS_STEP;
                        try emitExpr(em, buf, data, arg);
                        const aseq = try validateExprSeq(em, arg);
                        const biased_src_off = em.slotOff(em.tempSlot(aseq.result));
                        const biased_src_off2 = em.slotOff(em.tempSlot(aseq.result) + 1);
                        em.temp_bias -= TEMP_BIAS_STEP;
                        const at = (try inferSeqTypes(em, aseq)).get(aseq.result).?;
                        const pt = typeOfName(param.type_name) orelse return em.unsupported("unsupported parameter type", ins.line);
                        const src_off = biased_src_off;
                        const dst_stage_off = em.slotOff(comp_index);
                        if (at == pt) {
                            if (pt == .string_t or pt == .bytes_t) {
                                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off, biased_src_off2, em.slotOff(comp_index + 1) });
                            } else {
                                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off });
                            }
                        } else if (pt == .freal_t and at == .int_t) {
                            try Emitter.appendFmt(buf, em.alloc, " cvtsi2sd xmm0, qword ptr [rbp-{d}]\n movq [rbp-{d}], xmm0\n", .{ src_off, dst_stage_off });
                        } else if (pt == .int_t and at == .freal_t) {
                            try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n cvttsd2si rax, xmm0\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off });
                        } else if (pt == .bytes_t and at == .string_t) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off, biased_src_off2, em.slotOff(comp_index + 1) });
                        } else return em.unsupported("method argument type mismatch, outside the KO-ABI subset", ins.line);
                        comp_index += if (pt == .string_t or pt == .bytes_t) @as(usize, 2) else 1;
                    }
                    const total = comp_index - staging_base;
                    var j: usize = total;
                    while (j > 0) {
                        j -= 1;
                        try Emitter.appendFmt(buf, em.alloc, " push qword ptr [rbp-{d}]\n", .{em.slotOff(staging_base + j)});
                    }
                    const pad: usize = if (total % 2 == 1) 8 else 0;
                    if (pad == 8) {
                        try Emitter.appendFmt(buf, em.alloc, " sub rsp, 8\n", .{});
                    }
                    const target_label = std.fmt.allocPrint(em.alloc, "ko_method_{s}_{s}", .{ class_stmt.name, call_expr.name }) catch return error.KoCompile;
                    try Emitter.appendFmt(buf, em.alloc, " call {s}\n", .{target_label});
                    const cleanup = total * 8 + pad;
                    if (cleanup > 0) {
                        try Emitter.appendFmt(buf, em.alloc, " add rsp, {d}\n", .{cleanup});
                    }
                    const mrt = em.method_ret.get(mstmt).?;
                    try Emitter.appendFmt(buf, em.alloc, " mov [rbp-{d}], rax\n", .{dst_off});
                    if (mrt == .string_t or mrt == .bytes_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov [rbp-{d}], rdx\n", .{em.slotOff(em.tempSlot(ins.dst) + 1)});
                    }
                    break :blkext;
                }
                if (call_expr.kind == .dict_lit) {
                    if (call_expr.args.len == 0) return em.unsupported("empty dict literal is outside the KO-ABI subset", ins.line);
                    const k0seq = try validateExprSeq(em, call_expr.args[0]);
                    const kt0 = (try inferSeqTypes(em, k0seq)).get(k0seq.result).?;
                    const v0seq = try validateExprSeq(em, call_expr.args[1]);
                    const vt0 = (try inferSeqTypes(em, v0seq)).get(v0seq.result).?;
                    const dty0 = dictTypeFor(kt0, vt0) orelse return em.unsupported("unsupported dict type combination", ins.line);
                    try Emitter.appendFmt(buf, em.alloc, " mov ecx, {d}\n mov edx, {d}\n call ko_rt_new_dict\n mov [rbp-{d}], rax\n mov [rbp-{d}], rax\n", .{ call_expr.args.len / 2, dictPacked(dty0), dst_off, em.cur_kov_off });
                    var pidx: usize = 0;
                    while (pidx < call_expr.args.len) : (pidx += 2) {
                        const kexpr = call_expr.args[pidx];
                        const vexpr = call_expr.args[pidx + 1];
                        em.temp_bias += TEMP_BIAS_STEP;
                        try emitExpr(em, buf, data, kexpr);
                        const kseq = try validateExprSeq(em, kexpr);
                        const k_off = em.slotOff(em.tempSlot(kseq.result));
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ k_off, em.cur_kov_off - 8 });
                        if (kt0 == .string_t) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.tempSlot(kseq.result) + 1), em.cur_kov_off - 16 });
                        }
                        try emitExpr(em, buf, data, vexpr);
                        const vseq = try validateExprSeq(em, vexpr);
                        const v_off = em.slotOff(em.tempSlot(vseq.result));
                        em.temp_bias -= TEMP_BIAS_STEP;
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov edx, {d}\n lea r8, [rbp-{d}]\n lea r9, [rbp-{d}]\n call ko_rt_dict_set\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off, dictPacked(dty0), em.cur_kov_off - 8, v_off, em.cur_kov_off });
                    }
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off, dst_off });
                    break :blkext;
                }
                if (call_expr.kind == .list_lit) {
                    if (call_expr.args.len == 0) return em.unsupported("empty list literal is null in the runtime, outside the KO-ABI subset", ins.line);
                    var elem_ty2: ?ValType = null;
                    for (call_expr.args) |el| {
                        const eseq0 = try validateExprSeq(em, el);
                        const et0 = (try inferSeqTypes(em, eseq0)).get(eseq0.result).?;
                        if (listTypeForElem(et0) == null) return em.unsupported("only homogeneous scalar lists are in the KO-ABI subset", el.line);
                        if (elem_ty2) |prev| {
                            if (prev != et0) return em.unsupported("only homogeneous lists are in the KO-ABI subset", el.line);
                        } else elem_ty2 = et0;
                    }
                    const esz2: usize = if (elem_ty2.? == .string_t or elem_ty2.? == .bytes_t) 2 else 1;
                    try Emitter.appendFmt(buf, em.alloc, " mov ecx, {d}\n mov edx, {d}\n call ko_rt_new_list\n mov [rbp-{d}], rax\n mov [rbp-{d}], rax\n", .{ call_expr.args.len, esz2, dst_off, em.cur_kov_off });
                    for (call_expr.args, 0..) |el, ei| {
                        em.temp_bias += TEMP_BIAS_STEP;
                        try emitExpr(em, buf, data, el);
                        const eseq = try validateExprSeq(em, el);
                        const biased_src_off = em.slotOff(em.tempSlot(eseq.result));
                        const biased_src_off2 = em.slotOff(em.tempSlot(eseq.result) + 1);
                        em.temp_bias -= TEMP_BIAS_STEP;
                        const eoff_bytes = (2 + ei * esz2) * 8;
                        try Emitter.appendFmt(buf, em.alloc, " mov rcx, [rbp-{d}]\n mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ em.cur_kov_off, biased_src_off, eoff_bytes });
                        if (esz2 == 2) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rcx+{d}], rax\n", .{ biased_src_off2, eoff_bytes + 8 });
                        }
                    }
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.cur_kov_off, dst_off });
                    break :blkext;
                }
                if (call_expr.kind != .call_user) return em.unsupported("expression operator outside KO-ABI subset", ins.line);
                const fstmt = em.funcs.get(call_expr.name) orelse return em.unsupported("call to unknown function", ins.line);
                if (fstmt.generic_params.len > 0 or call_expr.static_arity < 0) return em.unsupported("generic function calls are outside the KO-ABI subset", ins.line);
                if (call_expr.args.len != fstmt.params.len) return em.unsupported("function argument count mismatch", ins.line);
                const staging_base = em.call_staging.get(call_expr) orelse return em.unsupported("missing call staging", ins.line);
                var comp_index: usize = staging_base;
                for (fstmt.params, 0..) |param, pi| {
                    const arg = call_expr.args[pi];
                    if (param.is_ref) {
                        const pt_ref = em.ref_types.get(.{ .owner = 
fstmt
, .idx = @intCast(pi) }) orelse return em.unsupported("cannot determine reference parameter type", ins.line);
                        const stage_off = em.slotOff(comp_index);
                        if (arg.kind == .ident) {
                            if (em.vars.get(arg.name)) |vi| {
                                const at_ref = typeOfName(em.var_types.get(arg.name).?) orelse return em.unsupported("unsupported reference argument type", ins.line);
                                if (at_ref != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                                if (em.ref_params.contains(arg.name)) {
                                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), stage_off });
                                } else {
                                    try Emitter.appendFmt(buf, em.alloc, " lea rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), stage_off });
                                }
                            } else if (em.cur_class) |cs| {
                                const fty = fieldTypeOf(cs, arg.name) orelse return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                                if (fty != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                                const foff = (fieldOffset(cs, arg.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n lea rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.self_slot), foff, stage_off });
                            } else return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                        } else if (arg.kind == .member) {
                            const arg_lhs = arg.lhs.?;

                            if (arg_lhs.kind != .ident) return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                            const arg_class = em.instanceClassOfVar(arg_lhs.name) orelse return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                            const fty = fieldTypeOf(arg_class, arg.name) orelse return em.unsupported("unknown field", ins.line);
                            if (fty != pt_ref) return em.unsupported("reference argument type mismatch, outside the KO-ABI subset", ins.line);
                            const foff = (fieldOffset(arg_class, arg.name) orelse return em.unsupported("unknown field", ins.line)) * 8;
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n lea rax, [rax+{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.vars.get(arg_lhs.name).?), foff, stage_off });
                        } else return em.unsupported("reference argument must be an lvalue variable or field", ins.line);
                        comp_index += 1;
                        continue;
                    }
                    em.temp_bias += TEMP_BIAS_STEP;
                    try emitExpr(em, buf, data, arg);
                    const aseq = try validateExprSeq(em, arg);
                    const biased_src_off = em.slotOff(em.tempSlot(aseq.result));
                    const biased_src_off2 = em.slotOff(em.tempSlot(aseq.result) + 1);
                    em.temp_bias -= TEMP_BIAS_STEP;
                    const at = (try inferSeqTypes(em, aseq)).get(aseq.result).?;
                    const pt = typeOfName(param.type_name) orelse return em.unsupported("unsupported parameter type", ins.line);
                    const src_off = biased_src_off;
                    const dst_stage_off = em.slotOff(comp_index);
                    if (at == pt) {
                        if (pt == .string_t or pt == .bytes_t) {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off, biased_src_off2, em.slotOff(comp_index + 1) });
                        } else {
                            try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off });
                        }
                    } else if (pt == .freal_t and at == .int_t) {
                        try Emitter.appendFmt(buf, em.alloc, " cvtsi2sd xmm0, qword ptr [rbp-{d}]\n movq [rbp-{d}], xmm0\n", .{ src_off, dst_stage_off });
                    } else if (pt == .int_t and at == .freal_t) {
                        try Emitter.appendFmt(buf, em.alloc, " movq xmm0, [rbp-{d}]\n cvttsd2si rax, xmm0\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off });
                    } else if (pt == .bytes_t and at == .string_t) {
                        try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, dst_stage_off, biased_src_off2, em.slotOff(comp_index + 1) });
                    } else return em.unsupported("function argument type mismatch, outside the KO-ABI subset", ins.line);
                    comp_index += if (pt == .string_t or pt == .bytes_t) @as(usize, 2) else 1;
                }
                const total = comp_index - staging_base;
                var j: usize = total;
                while (j > 0) {
                    j -= 1;
                    try Emitter.appendFmt(buf, em.alloc, " push qword ptr [rbp-{d}]\n", .{em.slotOff(staging_base + j)});
                }
                const pad: usize = if (total % 2 == 1) 8 else 0;
                if (pad == 8) {
                    try Emitter.appendFmt(buf, em.alloc, " sub rsp, 8\n", .{});
                }
                const target_label = std.fmt.allocPrint(em.alloc, "ko_user_{s}", .{call_expr.name}) catch return error.KoCompile;
                try Emitter.appendFmt(buf, em.alloc, " call {s}\n", .{target_label});
                const cleanup = total * 8 + pad;
                if (cleanup > 0) {
                    try Emitter.appendFmt(buf, em.alloc, " add rsp, {d}\n", .{cleanup});
                }
                const rt = em.func_ret.get(call_expr.name).?;
                try Emitter.appendFmt(buf, em.alloc, " mov [rbp-{d}], rax\n", .{dst_off});
                if (rt == .string_t or rt == .bytes_t) {
                    try Emitter.appendFmt(buf, em.alloc, " mov [rbp-{d}], rdx\n", .{em.slotOff(em.tempSlot(ins.dst) + 1)});
                }
            },
            else => return em.unsupported("expression operator outside KO-ABI subset", ins.line),
        }
    }
}

fn decSlot(em: *Emitter, index: usize) usize {
    return em.slotOff(index);
}

fn fieldDeclaredTypeName(field: *ast.Stmt) ?[]const u8 {
    const init = field.init orelse return null;
    if (init.kind == .convert) return init.name;
    return null;
}

fn fieldTypeOf(class_stmt: *ast.Stmt, field_name: []const u8) ?ValType {
    for (class_stmt.fields) |f| {
        if (!std.mem.eql(u8, f.name, field_name)) continue;
        const tn = fieldDeclaredTypeName(f) orelse return null;
        return typeOfName(tn);
    }
    return null;
}

fn fieldSlotCount(ty: ValType) usize {
    return if (ty == .string_t or ty == .bytes_t) @as(usize, 2) else 1;
}

fn isListType(ty: ValType) bool {
    return switch (ty) {
        .list_int_t, .list_freal_t, .list_booling_t, .list_string_t, .list_bytes_t => true,
        else => false,
    };
}

fn isListTypeName(name: []const u8) bool {
    const ty = typeOfName(name) orelse return false;
    return isListType(ty);
}

fn listElemType(ty: ValType) ValType {
    return switch (ty) {
        .list_int_t => .int_t,
        .list_freal_t => .freal_t,
        .list_booling_t => .booling_t,
        .list_string_t => .string_t,
        .list_bytes_t => .bytes_t,
        else => .int_t,
    };
}

fn listTypeForElem(ty: ValType) ?ValType {
    return switch (ty) {
        .int_t => .list_int_t,
        .freal_t => .list_freal_t,
        .booling_t => .list_booling_t,
        .string_t => .list_string_t,
        .bytes_t => .list_bytes_t,
        else => null,
    };
}

fn listTypeName(ty: ValType) []const u8 {
    return switch (ty) {
        .list_int_t => "list_int",
        .list_freal_t => "list_freal",
        .list_booling_t => "list_booling",
        .list_string_t => "list_string",
        .list_bytes_t => "list_bytes",
        else => "list_int",
    };
}

fn isDictType(ty: ValType) bool {
    return switch (ty) {
        .dict_ii, .dict_if, .dict_ib, .dict_is, .dict_iy, .dict_si, .dict_sf, .dict_sb, .dict_ss, .dict_sy => true,
        else => false,
    };
}

fn isDictTypeName(name: []const u8) bool {
    const ty = typeOfName(name) orelse return false;
    return isDictType(ty);
}

fn dictKeyTypeOf(ty: ValType) ValType {
    return switch (ty) {
        .dict_si, .dict_sf, .dict_sb, .dict_ss, .dict_sy => .string_t,
        else => .int_t,
    };
}

fn dictValTypeOf(ty: ValType) ValType {
    return switch (ty) {
        .dict_ii, .dict_si => .int_t,
        .dict_if, .dict_sf => .freal_t,
        .dict_ib, .dict_sb => .booling_t,
        .dict_is, .dict_ss => .string_t,
        .dict_iy, .dict_sy => .bytes_t,
        else => .int_t,
    };
}

fn dictTypeFor(kt: ValType, vt: ValType) ?ValType {
    if (kt == .int_t) {
        return switch (vt) {
            .int_t => .dict_ii,
            .freal_t => .dict_if,
            .booling_t => .dict_ib,
            .string_t => .dict_is,
            .bytes_t => .dict_iy,
            else => null,
        };
    }
    if (kt == .string_t) {
        return switch (vt) {
            .int_t => .dict_si,
            .freal_t => .dict_sf,
            .booling_t => .dict_sb,
            .string_t => .dict_ss,
            .bytes_t => .dict_sy,
            else => null,
        };
    }
    return null;
}

fn dictTypeName(ty: ValType) []const u8 {
    return switch (ty) {
        .dict_ii => "dict_ii",
        .dict_if => "dict_if",
        .dict_ib => "dict_ib",
        .dict_is => "dict_is",
        .dict_iy => "dict_iy",
        .dict_si => "dict_si",
        .dict_sf => "dict_sf",
        .dict_sb => "dict_sb",
        .dict_ss => "dict_ss",
        .dict_sy => "dict_sy",
        else => "dict_ii",
    };
}

fn dictKindCode(ty: ValType) u32 {
    return switch (ty) {
        .freal_t => 1,
        .booling_t => 2,
        .string_t => 3,
        .bytes_t => 4,
        else => 0,
    };
}

fn dictPacked(ty: ValType) u32 {
    const kt = dictKeyTypeOf(ty);
    const vt = dictValTypeOf(ty);
    return @as(u32, @intCast(fieldSlotCount(kt))) | (@as(u32, @intCast(fieldSlotCount(vt))) << 8) | (dictKindCode(kt) << 16) | (dictKindCode(vt) << 24);
}

fn listElemSlots(ty: ValType) usize {
    return switch (ty) {
        .list_string_t, .list_bytes_t => 2,
        else => 1,
    };
}

fn fieldOffset(class_stmt: *ast.Stmt, field_name: []const u8) ?usize {
    var off: usize = 1;
    for (class_stmt.fields) |f| {
        const ty = fieldTypeOf(class_stmt, f.name) orelse return null;
        if (std.mem.eql(u8, f.name, field_name)) return off;
        off += fieldSlotCount(ty);
    }
    return null;
}

fn classSlotCount(class_stmt: *ast.Stmt) usize {
    var off: usize = 1;
    for (class_stmt.fields) |f| {
        if (fieldTypeOf(class_stmt, f.name)) |ty| off += fieldSlotCount(ty);
    }
    return off;
}

fn findMethod(class_stmt: *ast.Stmt, name: []const u8) ?*ast.Stmt {
    for (class_stmt.methods) |m| {
        if (std.mem.eql(u8, m.name, name)) return m;
    }
    return null;
}

fn refArgType(em: *Emitter, arg: *ast.Expr) ?ValType {
    if (arg.kind == .ident) {
        if (em.var_types.get(arg.name)) |tn| return typeOfName(tn);
        if (em.cur_class) |cs| return fieldTypeOf(cs, arg.name);
        return null;
    }
    if (arg.kind == .member) {
        const lhs = arg.lhs orelse return null;
        if (lhs.kind != .ident) return null;
        const class_stmt = em.instanceClassOfVar(lhs.name) orelse return null;
        return fieldTypeOf(class_stmt, arg.name);
    }
    return null;
}

fn recordRefExpr(em: *Emitter, e: *ast.Expr) diag_mod.CompileError!void {
    if (e.kind == .call_user) {
        if (em.funcs.get(e.name)) |fstmt| {
            if (fstmt.generic_params.len == 0 and e.args.len == fstmt.params.len) {
                for (fstmt.params, 0..) |param, pi| {
                    if (!param.is_ref) continue;
                    const at = refArgType(em, e.args[pi]) orelse continue;
                    const key = RefKey{ .owner = fstmt, .idx = @intCast(pi) };
                    if (em.ref_types.get(key)) |existing| {
                        if (existing != at) return em.unsupported("reference parameter bound to multiple types", e.line);
                    } else em.ref_types.put(key, at) catch return error.KoCompile;
                }
            }
        }
    }
    if (e.kind == .call_method) {
        if (e.lhs) |lhs| {
            if (lhs.kind == .ident) {
                if (em.instanceClassOfVar(lhs.name)) |class_stmt| {
                    if (findMethod(class_stmt, e.name)) |mstmt| {
                        if (mstmt.generic_params.len == 0 and e.args.len == mstmt.params.len) {
                            for (mstmt.params, 0..) |param, pi| {
                                if (!param.is_ref) continue;
                                const at = refArgType(em, e.args[pi]) orelse continue;
                                const key = RefKey{ .owner = mstmt, .idx = @intCast(pi) };
                                if (em.ref_types.get(key)) |existing| {
                                    if (existing != at) return em.unsupported("reference parameter bound to multiple types", e.line);
                                } else em.ref_types.put(key, at) catch return error.KoCompile;
                            }
                        }
                    }
                }
            }
        }
    }
    if (e.lhs) |l| try recordRefExpr(em, l);
    if (e.rhs) |r| try recordRefExpr(em, r);
    for (e.args) |a| try recordRefExpr(em, a);
}

fn recordRefStmts(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |s| {
        if (s.init) |e| try recordRefExpr(em, e);
        if (s.target) |e| try recordRefExpr(em, e);
        if (s.start_expr) |e| try recordRefExpr(em, e);
        if (s.step_expr) |e| try recordRefExpr(em, e);
        if (s.end_expr) |e| try recordRefExpr(em, e);
        for (s.segments) |seg| {
            if (seg.expr) |se| try recordRefExpr(em, se);
        }
        for (s.branches) |b| {
            if (b.cond) |c| try recordRefExpr(em, c);
            try recordRefStmts(em, b.body);
        }
        try recordRefStmts(em, s.body);
        for (s.fields) |f| {
            if (f.init) |e| try recordRefExpr(em, e);
        }
    }
}

fn computeRefTypes(em: *Emitter, prog: *ast.Program) diag_mod.CompileError!void {
    const body = prog.effectiveMainBody();
    try setupContext(em, &.{}, body, false, null);
    try recordRefStmts(em, body);
    for (0..2) |_| {
        for (prog.funcs) |f| {
            if (f.generic_params.len > 0) continue;
            setupContext(em, f.params, f.body, false, f) catch continue;
            recordRefStmts(em, f.body) catch continue;
        }
        for (prog.classes) |c| {
            for (c.methods) |m| {
                if (m.generic_params.len > 0) continue;
                setupMethodContext(em, c, m) catch continue;
                recordRefStmts(em, m.body) catch continue;
            }
        }
    }
}

fn scanExprForCalls(em: *Emitter, e: *ast.Expr, next: *usize) void {
    if (e.kind == .call_method) {
        if (e.lhs) |lhs| {
            if (lhs.kind == .ident) {
                if (em.instanceClassOfVar(lhs.name)) |class_stmt| {
                    if (findMethod(class_stmt, e.name)) |mstmt| {
                        if (mstmt.generic_params.len == 0 and e.args.len == mstmt.params.len) {
                            em.call_staging.put(e, next.*) catch {};
                            next.* += 1;
                            for (mstmt.params) |p| {
                                next.* += if (std.mem.eql(u8, p.type_name, "string") or std.mem.eql(u8, p.type_name, "bytes")) @as(usize, 2) else 1;
                            }
                        }
                    }
                }
            }
        }
    }
    if (e.kind == .call_user) {
        if (em.funcs.get(e.name)) |fstmt| {
            if (fstmt.generic_params.len == 0 and e.static_arity >= 0 and e.args.len == fstmt.params.len) {
                em.call_staging.put(e, next.*) catch {};
                for (fstmt.params) |p| {
                    next.* += if (std.mem.eql(u8, p.type_name, "string") or std.mem.eql(u8, p.type_name, "bytes")) @as(usize, 2) else 1;
                }
            }
        }
    }
    if (e.lhs) |l| scanExprForCalls(em, l, next);
    if (e.rhs) |r| scanExprForCalls(em, r, next);
    for (e.args) |a| scanExprForCalls(em, a, next);
}

fn scanStmtsForCalls(em: *Emitter, stmts: []*ast.Stmt, next: *usize) void {
    for (stmts) |s| {
        if (s.init) |e| scanExprForCalls(em, e, next);
        if (s.target) |e| scanExprForCalls(em, e, next);
        if (s.start_expr) |e| scanExprForCalls(em, e, next);
        if (s.step_expr) |e| scanExprForCalls(em, e, next);
        if (s.end_expr) |e| scanExprForCalls(em, e, next);
        for (s.segments) |seg| {
            if (seg.expr) |se| scanExprForCalls(em, se, next);
        }
        for (s.branches) |b| {
            if (b.cond) |c| scanExprForCalls(em, c, next);
            scanStmtsForCalls(em, b.body, next);
        }
        scanStmtsForCalls(em, s.body, next);
    }
}

fn setupContext(em: *Emitter, params: []ast.Param, body: []*ast.Stmt, self_param: bool, owner: ?*ast.Stmt) diag_mod.CompileError!void {
    em.vars = std.StringHashMap(usize).init(em.alloc);
    em.var_types = std.StringHashMap([]const u8).init(em.alloc);
    em.ref_params = std.StringHashMap(void).init(em.alloc);
    em.var_count = 0;
    em.max_dst = 0;
    em.staging_count = 0;
    em.cur_class = null;
    if (self_param) {
        em.vars.put("\x00self", 0) catch return error.KoCompile;
        em.var_types.put("\x00self", "int") catch return error.KoCompile;
        em.var_count = 1;
        em.self_slot = 0;
    }
    for (params, 0..) |param, pi| {
        var pt: ValType = undefined;
        var type_name: []const u8 = param.type_name;
        if (param.is_ref) {
            em.ref_params.put(param.name, {}) catch return error.KoCompile;
            if (owner) |own| {
                if (em.ref_types.get(.{ .owner = own, .idx = @intCast(pi) })) |rt| {
                    pt = rt;
                    type_name = if (rt == .freal_t) "freal" else if (rt == .booling_t) "booling" else if (rt == .string_t) "string" else if (rt == .bytes_t) "bytes" else "int";
                } else {
                    pt = .int_t;
                    type_name = "int";
                }
            } else {
                pt = .int_t;
                type_name = "int";
            }
        } else {
            pt = typeOfName(param.type_name) orelse return em.unsupported("unsupported parameter type", 1);
        }
        if (em.vars.contains(param.name)) return em.unsupported("duplicate parameter", 1);
        em.vars.put(param.name, em.var_count) catch return error.KoCompile;
        em.var_types.put(param.name, type_name) catch return error.KoCompile;
        em.var_count += if (!param.is_ref and (pt == .string_t or pt == .bytes_t)) @as(usize, 2) else 1;
    }
    try collectVars(em, body);
    em.call_staging = std.AutoHashMap(*ast.Expr, usize).init(em.alloc);
    var nxt: usize = em.var_count;
    scanStmtsForCalls(em, body, &nxt);
    em.staging_count = nxt - em.var_count;
}

fn setupMethodContext(em: *Emitter, class_stmt: *ast.Stmt, mstmt: *ast.Stmt) diag_mod.CompileError!void {
    try setupContext(em, mstmt.params, mstmt.body, true, mstmt);
    em.cur_class = class_stmt;
}

fn inferReturnTypeWalk(em: *Emitter, stmts: []*ast.Stmt, found: *?ValType) diag_mod.CompileError!void {
    for (stmts) |s| {
        switch (s.kind) {
            .return_stmt => {
                if (s.init) |e| {
                    const t: ?ValType = blk: {
                        const seq = validateExprSeq(em, e) catch break :blk null;
                        const tt = (inferSeqTypes(em, seq) catch break :blk null).get(seq.result) orelse break :blk null;
                        break :blk tt;
                    };
                    if (t) |tt| {
                        if (found.*) |ft| {
                            if (ft != tt) return em.unsupported("inconsistent return types", s.line);
                        } else found.* = tt;
                    }
                }
            },
            .if_stmt => {
                for (s.branches) |b| try inferReturnTypeWalk(em, b.body, found);
            },
            .for_stmt, .while_stmt => try inferReturnTypeWalk(em, s.body, found),
            else => {},
        }
    }
}

fn inferReturnType(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!?ValType {
    var found: ?ValType = null;
    try inferReturnTypeWalk(em, stmts, &found);
    return found;
}

fn emitFunction(em: *Emitter, fstmt: *ast.Stmt, code: *std.ArrayList(u8), data: *std.ArrayList(u8)) diag_mod.CompileError!void {
    const alloc = em.alloc;
    if (fstmt.generic_params.len > 0) return em.unsupported("generic functions are outside the KO-ABI subset", fstmt.line);
    try setupContext(em, fstmt.params, fstmt.body, false, fstmt);
    const rt = em.func_ret.get(fstmt.name) orelse .int_t;
    em.cur_ret_type = rt;
    const exit_label = std.fmt.allocPrint(alloc, "Lfnret_{s}", .{fstmt.name}) catch return error.KoCompile;
    em.exit_label = exit_label;
    try validateStmtsKO(em, fstmt.body);
    const total_needed = 32 + (em.var_count + em.staging_count + em.max_temp_extent * 2) * 8 + 24;
    em.frame = (total_needed + 15) / 16 * 16;
    const kov_off = em.slotOff(em.var_count + em.staging_count + em.max_temp_extent * 2);
    const fn_label = std.fmt.allocPrint(alloc, "ko_user_{s}", .{fstmt.name}) catch return error.KoCompile;
    try Emitter.appendFmt(code, alloc, "{s}:\n push rbp\n mov rbp, rsp\n sub rsp, {d}\n", .{ fn_label, em.frame });
    var total_comp: usize = 0;
    for (fstmt.params) |param| {
        total_comp += if (!param.is_ref and (std.mem.eql(u8, param.type_name, "string") or std.mem.eql(u8, param.type_name, "bytes"))) @as(usize, 2) else 1;
    }
    const stack_pad: usize = if (total_comp % 2 == 1) 8 else 0;
    var comp: usize = 0;
    for (fstmt.params) |param| {
        const base = em.vars.get(param.name).?;
        const pt: ValType = if (param.is_ref) .int_t else typeOfName(param.type_name).?;
        const ncomp: usize = if (!param.is_ref and (pt == .string_t or pt == .bytes_t)) @as(usize, 2) else 1;
        for (0..ncomp) |c| {
            try Emitter.appendFmt(code, alloc, " mov rax, [rbp+{d}]\n mov [rbp-{d}], rax\n", .{ 16 + stack_pad + (comp + c) * 8, em.slotOff(base + c) });
        }
        comp += ncomp;
    }
    var stopped = false;
    try emitStmtsKO(em, fstmt.body, code, data, kov_off, &stopped);
    if (rt == .string_t or rt == .bytes_t) {
        try Emitter.appendFmt(code, alloc, " xor eax, eax\n xor edx, edx\n jmp {s}\n{s}:\n leave\n ret\n", .{ exit_label, exit_label });
    } else {
        try Emitter.appendFmt(code, alloc, " xor eax, eax\n jmp {s}\n{s}:\n leave\n ret\n", .{ exit_label, exit_label });
    }
}

fn emitMethod(em: *Emitter, class_stmt: *ast.Stmt, mstmt: *ast.Stmt, code: *std.ArrayList(u8), data: *std.ArrayList(u8)) diag_mod.CompileError!void {
    const alloc = em.alloc;
    if (mstmt.generic_params.len > 0) return;
    try setupMethodContext(em, class_stmt, mstmt);
    const rt = em.method_ret.get(mstmt) orelse .int_t;
    em.cur_ret_type = rt;
    const exit_label = std.fmt.allocPrint(alloc, "Lfnret_{s}_{s}", .{ class_stmt.name, mstmt.name }) catch return error.KoCompile;
    em.exit_label = exit_label;
    try validateStmtsKO(em, mstmt.body);
    const total_needed = 32 + (em.var_count + em.staging_count + em.max_temp_extent * 2) * 8 + 24;
    em.frame = (total_needed + 15) / 16 * 16;
    const kov_off = em.slotOff(em.var_count + em.staging_count + em.max_temp_extent * 2);
    const fn_label = std.fmt.allocPrint(alloc, "ko_method_{s}_{s}", .{ class_stmt.name, mstmt.name }) catch return error.KoCompile;
    var total_comp: usize = 1;
    for (mstmt.params) |param| {
        total_comp += if (!param.is_ref and (std.mem.eql(u8, param.type_name, "string") or std.mem.eql(u8, param.type_name, "bytes"))) @as(usize, 2) else 1;
    }
    const stack_pad: usize = if (total_comp % 2 == 1) 8 else 0;
    try Emitter.appendFmt(code, alloc, "{s}:\n push rbp\n mov rbp, rsp\n sub rsp, {d}\n", .{ fn_label, em.frame });
    try Emitter.appendFmt(code, alloc, " mov rax, [rbp+{d}]\n mov [rbp-{d}], rax\n", .{ 16 + stack_pad, em.slotOff(em.self_slot) });
    var comp: usize = 1;
    for (mstmt.params) |param| {
        const base = em.vars.get(param.name).?;
        const pt: ValType = if (param.is_ref) .int_t else typeOfName(param.type_name).?;
        const ncomp: usize = if (!param.is_ref and (pt == .string_t or pt == .bytes_t)) @as(usize, 2) else 1;
        for (0..ncomp) |c| {
            try Emitter.appendFmt(code, alloc, " mov rax, [rbp+{d}]\n mov [rbp-{d}], rax\n", .{ 16 + stack_pad + (comp + c) * 8, em.slotOff(base + c) });
        }
        comp += ncomp;
    }
    var stopped = false;
    try emitStmtsKO(em, mstmt.body, code, data, kov_off, &stopped);
    if (rt == .string_t or rt == .bytes_t) {
        try Emitter.appendFmt(code, alloc, " xor eax, eax\n xor edx, edx\n jmp {s}\n{s}:\n leave\n ret\n", .{ exit_label, exit_label });
    } else {
        try Emitter.appendFmt(code, alloc, " xor eax, eax\n jmp {s}\n{s}:\n leave\n ret\n", .{ exit_label, exit_label });
    }
    em.cur_class = null;
}

fn emitFailBlock(em: *Emitter, code: *std.ArrayList(u8), data: *std.ArrayList(u8), label: []const u8, msg: []const u8, exit_code: u32) diag_mod.CompileError!void {
    const alloc = em.alloc;
    const mlabel = std.fmt.allocPrint(alloc, "Lmsg{d}", .{em.str_counter}) catch return error.KoCompile;
    em.str_counter += 1;
    data.appendSlice(alloc, mlabel) catch return error.KoCompile;
    data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
    asmEscape(data, alloc, msg);
    data.appendSlice(alloc, "\x00") catch return error.KoCompile;
    data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
    try Emitter.appendFmt(code, alloc, "{s}:\n lea rcx, [rip + {s}]\n mov edx, {d}\n call ko_rt_fail_msg\n", .{ label, mlabel, exit_code });
}
pub fn emitKoabi(alloc: std.mem.Allocator, io: std.Io, prog: *ast.Program, world: *tc.World, seqs: *ssa.SeqMap, holder: *diag_mod.Holder, source_name: []const u8) diag_mod.CompileError!BuildResult {
    _ = world;
    var em = Emitter{ .alloc = alloc, .holder = holder, .source_name = source_name, .seqs = seqs, .vars = std.StringHashMap(usize).init(alloc), .var_types = std.StringHashMap([]const u8).init(alloc), .loop_slots = std.AutoHashMap(*ast.Stmt, [2]usize).init(alloc), .funcs = std.StringHashMap(*ast.Stmt).init(alloc), .func_ret = std.StringHashMap(ValType).init(alloc), .classes = std.StringHashMap(*ast.Stmt).init(alloc), .method_ret = std.AutoHashMap(*ast.Stmt, ValType).init(alloc), .ref_params = std.StringHashMap(void).init(alloc), .ref_types = std.AutoHashMap(RefKey, ValType).init(alloc), .call_staging = std.AutoHashMap(*ast.Expr, usize).init(alloc) };
    if (prog.imports.len > 0 or prog.global_catches.len > 0) {
        return em.unsupported("imports/global catches are outside the KO-ABI subset", 1);
    }
    const body = prog.effectiveMainBody();
    for (prog.funcs) |f| em.funcs.put(f.name, f) catch return error.KoCompile;
    for (prog.classes) |c| {
        em.classes.put(c.name, c) catch return error.KoCompile;
        for (c.fields) |f| {
            if (fieldTypeOf(c, f.name) == null) return em.unsupported("unsupported field type in class", f.line);
        }
    }
    try computeRefTypes(&em, prog);
    for (0..2) |_| {
        for (prog.funcs) |f| {
            if (f.generic_params.len > 0) continue;
            if (em.func_ret.contains(f.name)) continue;
            setupContext(&em, f.params, f.body, false, f) catch continue;
            const inferred = inferReturnType(&em, f.body) catch continue;
            if (inferred) |rt| em.func_ret.put(f.name, rt) catch return error.KoCompile;
        }
    }
    for (0..2) |_| {
        for (prog.classes) |c| {
            for (c.methods) |m| {
                if (m.generic_params.len > 0) continue;
                if (em.method_ret.contains(m)) continue;
                setupMethodContext(&em, c, m) catch continue;
                const inferred_m = inferReturnType(&em, m.body) catch continue;
                if (inferred_m) |rtm| em.method_ret.put(m, rtm) catch return error.KoCompile;
            }
        }
    }
    for (prog.classes) |c| {
        for (c.methods) |m| {
            if (m.generic_params.len > 0) continue;
            if (!em.method_ret.contains(m)) em.method_ret.put(m, .int_t) catch return error.KoCompile;
        }
    }
    for (prog.funcs) |f| {
        if (f.generic_params.len > 0) continue;
        if (!em.func_ret.contains(f.name)) em.func_ret.put(f.name, .int_t) catch return error.KoCompile;
    }
    // Pass 1: collect int/booling variables (including if-branch bodies).
    try setupContext(&em, &.{}, body, false, null);
    em.exit_label = "Lexit";
    em.cur_ret_type = .int_t;
    // Validate all statements and measure max SSA temp (recursive).
    try validateStmtsKO(&em, body);
    const total_needed = 32 + (em.var_count + em.staging_count + em.max_temp_extent * 2) * 8 + 24;
    em.frame = (total_needed + 15) / 16 * 16;
    const kov_off = em.slotOff(em.var_count + em.staging_count + em.max_temp_extent * 2);
    // Pass 2: emit assembly.
    var code: std.ArrayList(u8) = .empty;
    var data: std.ArrayList(u8) = .empty;
    code.appendSlice(alloc, ".intel_syntax noprefix\n.text\n.globl main\nmain:\n push rbp\n mov rbp, rsp\n") catch return error.KoCompile;
    try Emitter.appendFmt(&code, alloc, " sub rsp, {d}\n", .{em.frame});
    var stopped = false;
    try emitStmtsKO(&em, body, &code, &data, kov_off, &stopped);
    code.appendSlice(alloc, " xor eax, eax\nLexit:\n leave\n ret\nLdiv0:\n call ko_rt_fail_divzero\n int3\nLloopzero:\n call ko_rt_fail_loopzero\n int3\n") catch return error.KoCompile;
    for (prog.funcs) |f| try emitFunction(&em, f, &code, &data);
    for (prog.classes) |c| {
        for (c.methods) |m| try emitMethod(&em, c, m, &code, &data);
    }
    code.appendSlice(alloc, ".section .rdata\n") catch return error.KoCompile;
    code.appendSlice(alloc, data.items) catch return error.KoCompile;
    // Cache dir + compile steps.
    var hash: u64 = 1469598103934665603;
    const seed_text = "koabi-v1";
    for (seed_text) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (code.items) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (shim_src) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    const hash_text = std.fmt.allocPrint(alloc, "{x:0>16}", .{hash}) catch return error.KoCompile;
    const cwd = std.process.currentPathAlloc(io, alloc) catch return error.KoCompile;
    const cache_rel = std.fmt.allocPrint(alloc, ".ko_cache/{s}-koabi", .{hash_text}) catch return error.KoCompile;
    const cache_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, cache_rel }) catch return error.KoCompile;
    var cache_dir = std.Io.Dir.cwd().createDirPathOpen(io, cache_rel, .{}) catch {
        holder.set("BuildFailed", "E2007", "cannot create KO-ABI cache directory", 1, 1, source_name) catch {};
        return error.KoCompile;
    };
    defer cache_dir.close(io);
    {
        var f = cache_dir.createFile(io, "main.s", .{ .truncate = true }) catch return error.KoCompile;
        defer f.close(io);
        var wbuf: [4096]u8 = undefined;
        var w = f.writer(io, &wbuf);
        w.interface.writeAll(code.items) catch return error.KoCompile;
        w.interface.flush() catch return error.KoCompile;
    }
    {
        var f = cache_dir.createFile(io, "ko_shim.c", .{ .truncate = true }) catch return error.KoCompile;
        defer f.close(io);
        var wbuf: [4096]u8 = undefined;
        var w = f.writer(io, &wbuf);
        w.interface.writeAll(shim_src) catch return error.KoCompile;
        w.interface.flush() catch return error.KoCompile;
    }
    const exe_name: []const u8 = if (builtin.os.tag == .windows) "prog.exe" else "prog";
    const exe_path = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cache_abs, exe_name }) catch return error.KoCompile;
    cache_dir.access(io, exe_name, .{}) catch {
        var env_map = env_mod.globalMap(alloc, io) catch {
            holder.set("BuildFailed", "E2007", "cannot read process environment", 1, 1, source_name) catch {};
            return error.KoCompile;
        };
        defer env_map.deinit();
        const main_s = std.fmt.allocPrint(alloc, "{s}/main.s", .{cache_abs}) catch return error.KoCompile;
        const shim_c = std.fmt.allocPrint(alloc, "{s}/ko_shim.c", .{cache_abs}) catch return error.KoCompile;
        const main_o = std.fmt.allocPrint(alloc, "{s}/main.o", .{cache_abs}) catch return error.KoCompile;
        const shim_o = std.fmt.allocPrint(alloc, "{s}/ko_shim.o", .{cache_abs}) catch return error.KoCompile;
        const zig_path = env_mod.resolveOnPath(alloc, io, &env_map, "zig");
        const steps = [_][]const []const u8{
            &.{ zig_path, "cc", "-c", main_s, "-o", main_o },
            &.{ zig_path, "cc", "-c", shim_c, "-o", shim_o },
            &.{ zig_path, "cc", main_o, shim_o, "-o", exe_path },
        };
        for (steps) |argv| {
            const res = std.process.run(alloc, io, .{ .argv = argv, .environ_map = &env_map }) catch |err| {
            const emsg = std.fmt.allocPrint(alloc, "failed to run zig cc for KO-ABI emitter: {t} (zig={s})", .{ err, zig_path }) catch "failed to run zig cc for KO-ABI emitter";
                holder.set("BuildFailed", "E2007", emsg, 1, 1, source_name) catch {};
                return error.KoCompile;
            };
            const ok = switch (res.term) {
                .exited => |c| c == 0,
                else => false,
            };
            if (!ok) {
                const excerpt_len = @min(res.stderr.len, 1500);
                const msg = std.fmt.allocPrint(alloc, "KO-ABI native build failed: {s}", .{res.stderr[0..excerpt_len]}) catch "KO-ABI native build failed";
                holder.set("BuildFailed", "E2007", msg, 1, 1, source_name) catch {};
                return error.KoCompile;
            }
        }
    };
    return .{ .exe_path = exe_path, .cache_dir = cache_abs };
}
