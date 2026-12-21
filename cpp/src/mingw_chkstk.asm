; mingw_chkstk.asm - stack probe shim for the MSVC link of the mingw-built
; static OpenBLAS. MinGW code calls __chkstk_ms before large stack allocations;
; the MSVC CRT only provides __chkstk, so supply the MinGW semantics here.
; Both spellings are exported because the archive references the symbol with the
; MinGW decoration (___chkstk_ms) while the C name is __chkstk_ms.

        .code

__chkstk_ms PROC FRAME
        push    rcx
        .pushreg rcx
        push    rax
        .pushreg rax
        .endprolog
        cmp     rax, 1000h
        lea     rcx, [rsp + 18h]
        jb      done
probe:
        sub     rcx, 1000h
        test    BYTE PTR [rcx], 0
        sub     rax, 1000h
        cmp     rax, 1000h
        jae     probe
done:
        pop     rax
        pop     rcx
        ret
__chkstk_ms ENDP

        PUBLIC ___chkstk_ms
___chkstk_ms PROC
        jmp     __chkstk_ms
___chkstk_ms ENDP

        END
