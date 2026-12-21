// ---------------------------------------------------------------------------
//  ICU data registration for statically linked builds (Windows).
//
//  A portable laya-lf-service links ICU statically, so the locale data that
//  normally arrives inside icudt77.dll has to come from somewhere. The blob is
//  embedded in the executable as an RCDATA resource and registered with ICU
//  before any ICU call happens: the constructor of the object below runs during
//  CRT start-up, which is ahead of main() and of every code path that touches
//  normalisation or regular expressions.
//
//  The resource name matches the ICU package name (icudt77l) so the file can
//  also be inspected with a resource viewer when a build misbehaves.
// ---------------------------------------------------------------------------
#ifdef LAYA_STATIC_ICU_DATA

#include <windows.h>
#include <unicode/udata.h>

namespace {

class IcuDataBootstrap {
public:
    IcuDataBootstrap() {
        // RT_RCDATA is the numeric resource type 10; spell it as a wide
        // MAKEINTRESOURCE so the call stays valid regardless of the SDK's
        // ANSI/Unicode macro state.
        HRSRC resource = FindResourceW(nullptr, L"ICUDT77L",
                                      MAKEINTRESOURCEW(10));
        if (resource == nullptr) {
            OutputDebugStringW(L"[laya] ICU data resource missing\n");
            return;
        }
        HGLOBAL handle = LoadResource(nullptr, resource);
        if (handle == nullptr) {
            OutputDebugStringW(L"[laya] ICU data resource not loadable\n");
            return;
        }
        const void* blob = LockResource(handle);
        if (blob == nullptr) {
            OutputDebugStringW(L"[laya] ICU data resource not lockable\n");
            return;
        }
        UErrorCode status = U_ZERO_ERROR;
        udata_setCommonData(blob, &status);
        if (U_FAILURE(status)) {
            OutputDebugStringW(L"[laya] ICU data registration failed\n");
        }
    }
};

// File scope instance: constructed before main() and before ICU is used.
IcuDataBootstrap g_icu_data_bootstrap;

}  // namespace

#endif  // LAYA_STATIC_ICU_DATA
