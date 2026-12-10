#ifndef D3DDEVICEWRAPPER_H
#define D3DDEVICEWRAPPER_H

#include <d3d9.h>

// Retrieves the existing game device through its creation-site signature.
IDirect3DDevice9Ex *GetD3DDevice();

#endif //D3DDEVICEWRAPPER_H
