#define CINTERFACE
#define COBJMACROS
#include <stddef.h>
#include <stdio.h>
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>

_Static_assert(sizeof(D3D11_TEXTURE2D_DESC) == 44, "D3D11_TEXTURE2D_DESC size");
_Static_assert(sizeof(D3D11_MAPPED_SUBRESOURCE) == 16, "D3D11_MAPPED_SUBRESOURCE size");
_Static_assert(sizeof(DXGI_OUTDUPL_FRAME_INFO) == 48, "DXGI_OUTDUPL_FRAME_INFO size");
_Static_assert(sizeof(DXGI_OUTDUPL_MOVE_RECT) == 24, "DXGI_OUTDUPL_MOVE_RECT size");
_Static_assert(offsetof(DXGI_OUTDUPL_MOVE_RECT, DestinationRect) == 8, "Move destination offset");
_Static_assert(offsetof(IDXGIOutputDuplicationVtbl, GetFrameDirtyRects) == 9 * sizeof(void *),
    "IDXGIOutputDuplication GetFrameDirtyRects slot");
_Static_assert(offsetof(IDXGIOutputDuplicationVtbl, GetFrameMoveRects) == 10 * sizeof(void *),
    "IDXGIOutputDuplication GetFrameMoveRects slot");
_Static_assert(sizeof(DXGI_OUTPUT_DESC) == 96, "DXGI_OUTPUT_DESC size");
_Static_assert(offsetof(IDXGIOutput1Vtbl, DuplicateOutput) == 22 * sizeof(void *),
    "IDXGIOutput1 DuplicateOutput slot");
_Static_assert(offsetof(IDXGIOutputDuplicationVtbl, AcquireNextFrame) == 8 * sizeof(void *),
    "IDXGIOutputDuplication AcquireNextFrame slot");
_Static_assert(offsetof(IDXGIOutputDuplicationVtbl, ReleaseFrame) == 14 * sizeof(void *),
    "IDXGIOutputDuplication ReleaseFrame slot");
_Static_assert(offsetof(ID3D11DeviceVtbl, CreateTexture2D) == 5 * sizeof(void *),
    "ID3D11Device CreateTexture2D slot");
_Static_assert(offsetof(ID3D11DeviceContextVtbl, Map) == 14 * sizeof(void *),
    "ID3D11DeviceContext Map slot");
_Static_assert(offsetof(ID3D11DeviceContextVtbl, CopyResource) == 47 * sizeof(void *),
    "ID3D11DeviceContext CopyResource slot");

int main(void) {
    puts("LetsAssist D3D11/DXGI C ABI checks: OK");
    return 0;
}
