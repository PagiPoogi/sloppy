#include "D3DDeviceWrapper.h"
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdint>
#include <cstring>
#include "logging/global-macros.h"

namespace {
bool Readable(const void *p, size_t bytes) {
    MEMORY_BASIC_INFORMATION mbi{};
    if (!p || !VirtualQuery(p, &mbi, sizeof(mbi)) || mbi.State != MEM_COMMIT ||
        (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS))) return false;
    auto prot = mbi.Protect & 0xff;
    if (prot != PAGE_READONLY && prot != PAGE_READWRITE && prot != PAGE_WRITECOPY &&
        prot != PAGE_EXECUTE_READ && prot != PAGE_EXECUTE_READWRITE && prot != PAGE_EXECUTE_WRITECOPY) return false;
    auto remaining = mbi.RegionSize - (reinterpret_cast<uintptr_t>(p) - reinterpret_cast<uintptr_t>(mbi.BaseAddress));
    return bytes <= remaining;
}
bool Executable(const void *p) {
    MEMORY_BASIC_INFORMATION mbi{};
    if (!p || !VirtualQuery(p, &mbi, sizeof(mbi)) || mbi.State != MEM_COMMIT ||
        (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS))) return false;
    auto prot = mbi.Protect & 0xff;
    return prot == PAGE_EXECUTE || prot == PAGE_EXECUTE_READ || prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY;
}
constexpr unsigned char pattern[] = {0xba,0xe1,0x0d,0x74,0x5e,0x48,0x89,0x1d,0,0,0,0,0x48,0x8b,0xcf,0xe8,0,0,0,0,0x80,0xa7,0xcc,0,0,0,0xfd};
constexpr char mask[] = "xxxxxxxx????xxxx????xxxxxxx";
static_assert(sizeof(pattern) == sizeof(mask)-1);
}

IDirect3DDevice9Ex *GetD3DDevice() {
    auto base = reinterpret_cast<const unsigned char *>(GetModuleHandleA("shaderapidx9.dll"));
    if (!base) return nullptr;
    auto dos = reinterpret_cast<const IMAGE_DOS_HEADER *>(base);
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return nullptr;
    auto nt = reinterpret_cast<const IMAGE_NT_HEADERS64 *>(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE || nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return nullptr;
    auto sections = IMAGE_FIRST_SECTION(nt);
    const unsigned char *match = nullptr;
    for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; ++i) {
        const auto &s = sections[i];
        if (!(s.Characteristics & IMAGE_SCN_MEM_EXECUTE)) continue;
        auto length = static_cast<size_t>(s.Misc.VirtualSize);
        if (s.VirtualAddress >= nt->OptionalHeader.SizeOfImage || length > nt->OptionalHeader.SizeOfImage - s.VirtualAddress) continue;
        auto start = base + s.VirtualAddress;
        if (!Readable(start, length)) continue;
        for (size_t j = 0; j + sizeof(pattern) <= length; ++j) {
            bool equal = true;
            for (size_t k = 0; k < sizeof(pattern); ++k) {
                if (mask[k] == 'x' && start[j+k] != pattern[k]) { equal = false; break; }
            }
            if (!equal) continue;
            if (match) { LOG_ERROR("D3D device signature is ambiguous."); return nullptr; }
            match = start+j;
        }
    }
    if (!match) { LOG_ERROR("D3D device creation signature not found; shader API may have changed."); return nullptr; }
    int32_t displacement{};
    std::memcpy(&displacement, match+8, sizeof(displacement));
    auto slot = reinterpret_cast<uintptr_t>(match+12) + static_cast<intptr_t>(displacement);
    auto image = reinterpret_cast<uintptr_t>(base);
    bool writableSlot = false;
    for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; ++i) {
        const auto &s = sections[i];
        auto start = image + s.VirtualAddress;
        if ((s.Characteristics & IMAGE_SCN_MEM_WRITE) && slot >= start &&
            s.Misc.VirtualSize >= sizeof(void *) && slot-start <= s.Misc.VirtualSize-sizeof(void *)) writableSlot = true;
    }
    if (!writableSlot || !Readable(reinterpret_cast<void *>(slot), sizeof(void *))) {
        LOG_ERROR("D3D device slot is not readable writable-section data."); return nullptr;
    }
    IDirect3DDevice9 *device = nullptr;
    std::memcpy(&device, reinterpret_cast<void *>(slot), sizeof(device));
    LOG_INFO("D3D device slot RVA: 0x%llx", static_cast<unsigned long long>(slot-image));
    if (!Readable(device, sizeof(void *))) { LOG_ERROR("D3D device is null or unreadable."); return nullptr; }
    void **vtable = nullptr;
    std::memcpy(&vtable, device, sizeof(vtable));
    if (!Readable(vtable, 3*sizeof(void *)) || !Executable(vtable[0]) || !Executable(vtable[1]) || !Executable(vtable[2])) {
        LOG_ERROR("D3D device COM vtable failed validation."); return nullptr;
    }
    IDirect3DDevice9Ex *result = nullptr;
    if (FAILED(device->QueryInterface(IID_PPV_ARGS(&result))) || !result) {
        LOG_ERROR("Existing device does not expose IDirect3DDevice9Ex."); return nullptr;
    }
    LOG_INFO("Success, fetched D3D9Ex device at address: %p", result);
    return result;
}
