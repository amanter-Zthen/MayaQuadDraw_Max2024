#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

// CPU-only linear ordering for the reference surface. No Max object is
// accessed by this code. All triangles still participate in exact tests.
namespace mqd_spatial {
struct Key { uint32_t code; int index; };

constexpr uint32_t spread(uint32_t x) {
    x &= 1023u;
    x = (x | (x << 16)) & 0x030000ffu;
    x = (x | (x <<  8)) & 0x0300f00fu;
    x = (x | (x <<  4)) & 0x030c30c3u;
    return (x | (x << 2)) & 0x09249249u;
}
inline uint32_t quantize(float x) {
    if (!(x>0)) return 0;
    return x>=1023 ? 1023u : static_cast<uint32_t>(x);
}
inline uint32_t encode(float x,float y,float z) {
    return spread(quantize(x)) | (spread(quantize(y))<<1) | (spread(quantize(z))<<2);
}
inline void order(std::vector<Key>& keys) {
    if (keys.size()<2) return;
    std::vector<Key> scratch(keys.size());
    for (int shift=0; shift<30; shift+=10) {
        int cursor[1024]{};
        auto digit=[&](const Key& k){return (k.code>>shift)&1023u;};
        for (const auto& k:keys) ++cursor[digit(k)];
        int offset=0;
        for (auto& c:cursor) { const int n=c; c=offset; offset+=n; }
        for (const auto& k:keys) scratch[cursor[digit(k)]++]=k;
        keys.swap(scratch);
    }
}
// Split a sorted range along its highest differing bit. A coincident group
// can still be divided, preserving face order and keeping leaves bounded.
inline int split(const std::vector<Key>& keys, int first, int end) {
    const uint32_t lo=keys[first].code;
    uint32_t mask=lo^keys[end-1].code;
    if (!mask) return first+(end-first)/2;
    mask |= mask>>1;
    mask |= mask>>2;
    mask |= mask>>4;
    mask |= mask>>8;
    mask |= mask>>16;
    const uint32_t pivot=(lo & ~mask) | (mask ^ (mask>>1));
    int a=first,b=end;
    while (a<b) {
        const int m=a+(b-a)/2;
        if (keys[m].code < pivot) a=m+1;
        else b=m;
    }
    return a;
}
}
