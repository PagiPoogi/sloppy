#ifndef SIGNATURES_H
#define SIGNATURES_H

namespace sigs {
// Verified against the x64 game binaries supplied on 2026-12-09.
// VERSION is advisory; the actual engine VERSION value is not yet known.
// Mask RIP-relative displacements, retaining object layout offsets.
constexpr int VERSION = 240202;
constexpr const char *const CMaterialSystem_GetLocalCubemap =
    "40 53 48 83 ec 20 48 8b d9 48 8d 0d ?? ?? ?? ?? ff 15 ?? ?? ?? ?? "
    "48 8b c8 48 85 c0 75 07 48 8d 8b c0 24 00 00 48 8b 01 48 83 c4 20 5b 48 ff a0 30 04 00 00";
constexpr const char *const CMaterialSystem_AllowThreading =
    "48 89 5c 24 08 48 89 6c 24 10 48 89 74 24 18 57 48 83 ec 20 41 8b e8 0f b6 da 48 8b f9 "
    "ff 15 ?? ?? ?? ?? 41 b8 02 00 00 00 48 8d 15 ?? ?? ?? ?? 48 8b c8 4c 8b 08 41 ff 51 40 "
    "0f b6 b7 69 30 00 02 33 c9 83 f8 02 0f 4c d9 ff 15 ?? ?? ?? ?? "
    "80 78 05 02 72 7f 8b 87 28 2f 00 02 88 9f 69 30 00 02 84 db";
constexpr const char *const CShaderAPIDX8_GetD3DTexture =
    "40 53 48 83 ec 20 48 8b da 48 85 d2 75 08 33 c0 48 83 c4 20 5b c3 "
    "48 39 5a 70 75 13 48 39 5a 78 74 0d 48 8d 0d ?? ?? ?? ?? ff 15 ?? ?? ?? ?? "
    "0f b6 43 1a 3c 01 75 0a 48 8b 43 58 48 83 c4 20 5b c3 48 89 7c 24 30 "
    "0f b6 7b 1b 40 3a f8 76 0d 48 8d 0d ?? ?? ?? ?? ff 15 ?? ?? ?? ?? "
    "48 8b 43 58 48 8b 04 f8 48 8b 7c 24 30 48 83 c4 20 5b c3";
constexpr const char *const CShaderAPIDX8_SetAmbientLightCube =
    "48 89 5c 24 08 48 89 74 24 10 57 48 83 ec 20 48 8d b9 88 12 00 00 "
    "48 8b f1 48 8b cf 41 b8 60 00 00 00 48 8b da e8 ?? ?? ?? ?? 85 c0 74 38";
constexpr const char *const CShaderAPIDX8_GetLight =
    "48 63 c2 48 6b d0 58 48 8d 81 24 11 00 00 48 03 c2 c3";
constexpr const char *const CTexture_GetTextureHandle =
    "48 89 5c 24 08 48 89 74 24 10 57 48 83 ec 20 33 ff 8b da 48 8b f1 85 d2 79 0f "
    "48 8d 0d ?? ?? ?? ?? 8b df ff 15 ?? ?? ?? ?? 0f b7 46 36";
}
#endif
