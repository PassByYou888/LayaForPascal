/* openblas_msvc_shim.c - glue for linking the MinGW-built static OpenBLAS into
 * an MSVC binary.
 *
 * The archive is compiled by MinGW gcc, so a handful of diagnostics helpers come
 * from the MinGW CRT instead of the MSVC one: __chkstk_ms (assembly stub in
 * mingw_chkstk.asm), __mingw_fprintf and _cprintf. Only the xerbla error path and
 * the memory-pool warning use them, so forwarding to the MSVC CRT is enough. */

#include <stdarg.h>
#include <stdio.h>

#if defined(_MSC_VER)

int __cdecl __mingw_fprintf(FILE* stream, const char* format, ...) {
    va_list args;
    va_start(args, format);
    const int written = vfprintf(stream, format, args);
    va_end(args);
    return written;
}

int __cdecl __mingw_vfprintf(FILE* stream, const char* format, va_list args) {
    return vfprintf(stream, format, args);
}

int __cdecl __mingw_snprintf(char* buffer, size_t size, const char* format, ...) {
    va_list args;
    va_start(args, format);
    const int written = vsnprintf(buffer, size, format, args);
    va_end(args);
    return written;
}

int __cdecl _cprintf(const char* format, ...) {
    va_list args;
    va_start(args, format);
    const int written = vfprintf(stdout, format, args);
    va_end(args);
    return written;
}

/* MinGW declares _cprintf as dllimport, so the archive calls it through this
 * pointer instead of by name. */
void* __imp__cprintf = (void*)_cprintf;

#endif
