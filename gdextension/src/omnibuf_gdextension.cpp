#include "gdextension_interface.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>

#include "omnibuf/blind.hpp"
#include "omnibuf/decoder.hpp"
#include "omnibuf/encoder.hpp"
#include "omnibuf/field0.hpp"
#include "omnibuf/opaque.hpp"
#include "omnibuf/simd.hpp"
#include "omnibuf/utf8.hpp"
#include "omnibuf/varint.hpp"

namespace {

// Opaque fixed-size storage matching Godot 4 64-bit desktop builtin types.
struct alignas(8) GDVariant {
    uint8_t opaque[24];
};
struct alignas(8) GDString {
    uint8_t opaque[8];
};
struct alignas(8) GDStringName {
    uint8_t opaque[8];
};
struct alignas(8) GDPackedByteArray {
    uint8_t opaque[16];
};
struct alignas(8) GDArray {
    uint8_t opaque[8];
};
struct alignas(8) GDDictionary {
    uint8_t opaque[8];
};

// Builtin method hashes verified from Godot 4.7 extension_api.json (stable across 4.x).
constexpr GDExtensionInt kHashSize = 3173160232LL;
constexpr GDExtensionInt kHashResize = 848867239LL;
constexpr GDExtensionInt kHashClear = 3218959716LL;
constexpr GDExtensionInt kHashDictKeys = 4144163970LL;

struct GodotAPI {
    GDExtensionClassLibraryPtr library = nullptr;

    GDExtensionInterfaceClassdbRegisterExtensionClass4 register_class4 = nullptr;
    GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method = nullptr;
    GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class = nullptr;

    GDExtensionInterfaceStringNameNewWithLatin1Chars sn_new_latin1 = nullptr;
    GDExtensionInterfaceStringNewWithLatin1CharsAndLen str_new_latin1_len = nullptr;
    GDExtensionInterfaceStringNewWithUtf8CharsAndLen str_new_utf8_len = nullptr;
    GDExtensionInterfaceStringToUtf8Chars str_to_utf8 = nullptr;
    GDExtensionInterfaceStringOperatorIndexConst str_index_const = nullptr;

    GDExtensionInterfaceVariantNewNil var_new_nil = nullptr;
    GDExtensionInterfaceVariantNewCopy var_new_copy = nullptr;
    GDExtensionInterfaceVariantDestroy var_destroy = nullptr;
    GDExtensionInterfaceVariantGetType var_get_type = nullptr;

    GDExtensionInterfaceGetVariantFromTypeConstructor get_var_from_type = nullptr;
    GDExtensionInterfaceGetVariantToTypeConstructor get_var_to_type = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_int_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_float_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_bool_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_str_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_pba_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_arr_ptr = nullptr;
    GDExtensionVariantGetInternalPtrFunc var_dict_ptr = nullptr;

    GDExtensionVariantFromTypeConstructorFunc var_from_bool = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_int = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_float = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_str = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_pba = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_arr = nullptr;
    GDExtensionVariantFromTypeConstructorFunc var_from_dict = nullptr;

    GDExtensionTypeFromVariantConstructorFunc var_to_bool = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_int = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_float = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_str = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_pba = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_arr = nullptr;
    GDExtensionTypeFromVariantConstructorFunc var_to_dict = nullptr;

    GDExtensionPtrConstructor str_ctor = nullptr;
    GDExtensionPtrConstructor pba_ctor = nullptr;
    GDExtensionPtrConstructor arr_ctor = nullptr;
    GDExtensionPtrConstructor dict_ctor = nullptr;

    GDExtensionPtrDestructor sn_dtor = nullptr;
    GDExtensionPtrDestructor str_dtor = nullptr;
    GDExtensionPtrDestructor pba_dtor = nullptr;
    GDExtensionPtrDestructor arr_dtor = nullptr;
    GDExtensionPtrDestructor dict_dtor = nullptr;

    GDExtensionPtrBuiltInMethod str_length = nullptr;
    GDExtensionPtrBuiltInMethod pba_size = nullptr;
    GDExtensionPtrBuiltInMethod pba_resize = nullptr;
    GDExtensionPtrBuiltInMethod arr_size = nullptr;
    GDExtensionPtrBuiltInMethod arr_resize = nullptr;
    GDExtensionPtrBuiltInMethod dict_size = nullptr;
    GDExtensionPtrBuiltInMethod dict_clear = nullptr;
    GDExtensionPtrBuiltInMethod dict_keys = nullptr;

    GDExtensionInterfacePackedByteArrayOperatorIndex pba_index = nullptr;
    GDExtensionInterfacePackedByteArrayOperatorIndexConst pba_index_const = nullptr;
    GDExtensionInterfaceArrayOperatorIndex arr_index = nullptr;
    GDExtensionInterfaceArrayOperatorIndexConst arr_index_const = nullptr;
    GDExtensionInterfaceDictionaryOperatorIndex dict_index = nullptr;
    GDExtensionInterfaceDictionaryOperatorIndexConst dict_index_const = nullptr;
};

GodotAPI g_api;

struct PeerKeys {
    GDVariant asn, router_id, active, uptime_sec, rssi_dbm, cpu_load;
    GDVariant tags, prefixes, location, neighbors, sequence;
    GDVariant region, datacenter, city, rack, latitude, longitude;
    GDVariant peer_asn, router, latency_us, established;
    bool initialized = false;
};

PeerKeys g_keys;

thread_local std::vector<uint8_t> g_scratch;
thread_local std::string g_str_scratch;

template <typename Fn>
Fn load_proc(GDExtensionInterfaceGetProcAddress get_proc, const char* name) {
    return reinterpret_cast<Fn>(reinterpret_cast<void*>(get_proc(name)));
}

inline GDStringName make_sn(const char* s, bool is_static = false) {
    GDStringName sn{};
    g_api.sn_new_latin1(&sn, s, is_static ? 1 : 0);
    return sn;
}

inline void destroy_sn(GDStringName& sn) {
    g_api.sn_dtor(&sn);
}

inline GDVariant make_str_variant(const char* s, size_t len) {
    GDString gs{};
    g_api.str_new_utf8_len(&gs, s, static_cast<GDExtensionInt>(len));
    GDVariant v{};
    g_api.var_from_str(&v, &gs);
    g_api.str_dtor(&gs);
    return v;
}

inline GDVariant make_str_variant(const char* s) {
    return make_str_variant(s, std::strlen(s));
}

inline void set_var_bool(GDExtensionVariantPtr dst, bool val) {
    g_api.var_destroy(dst);
    uint8_t b = val ? 1 : 0;
    g_api.var_from_bool(dst, &b);
}

inline void set_var_int(GDExtensionVariantPtr dst, int64_t val) {
    g_api.var_destroy(dst);
    g_api.var_from_int(dst, &val);
}

inline void set_var_float(GDExtensionVariantPtr dst, double val) {
    g_api.var_destroy(dst);
    g_api.var_from_float(dst, &val);
}

inline void set_var_utf8(GDExtensionVariantPtr dst, const char* data, size_t len) {
    g_api.var_destroy(dst);
    GDString gs{};
    g_api.str_new_utf8_len(&gs, data, static_cast<GDExtensionInt>(len));
    g_api.var_from_str(dst, &gs);
    g_api.str_dtor(&gs);
}

inline void set_var_ascii(GDExtensionVariantPtr dst, const char* data, size_t len) {
    g_api.var_destroy(dst);
    GDString gs{};
    g_api.str_new_latin1_len(&gs, data, static_cast<GDExtensionInt>(len));
    g_api.var_from_str(dst, &gs);
    g_api.str_dtor(&gs);
}

inline bool set_var_checked_utf8(GDExtensionVariantPtr dst, const uint8_t* p, size_t len) {
    if (len == 0) {
        set_var_ascii(dst, "", 0);
        return true;
    }
    if (omnibuf::detail::is_ascii_simd(p, len)) {
        set_var_ascii(dst, reinterpret_cast<const char*>(p), len);
        return true;
    }
    if (!omnibuf::is_valid_utf8(std::span<const uint8_t>(p, len))) {
        return false;
    }
    set_var_utf8(dst, reinterpret_cast<const char*>(p), len);
    return true;
}

inline void set_var_pba(GDExtensionVariantPtr dst, const uint8_t* data, size_t len) {
    g_api.var_destroy(dst);
    GDPackedByteArray pba{};
    g_api.pba_ctor(&pba, nullptr);
    if (len > 0) {
        GDExtensionInt n = static_cast<GDExtensionInt>(len);
        const GDExtensionConstTypePtr args[1] = {&n};
        GDExtensionInt err = 0;
        g_api.pba_resize(&pba, args, &err, 1);
        uint8_t* ptr = g_api.pba_index(&pba, 0);
        if (ptr != nullptr) {
            std::memcpy(ptr, data, len);
        }
    }
    g_api.var_from_pba(dst, &pba);
    g_api.pba_dtor(&pba);
}

inline void write_pba_ptr(GDExtensionTypePtr r_ret, const uint8_t* data, size_t len) {
    GDExtensionInt n = static_cast<GDExtensionInt>(len);
    const GDExtensionConstTypePtr args[1] = {&n};
    GDExtensionInt err = 0;
    g_api.pba_resize(r_ret, args, &err, 1);
    if (len > 0) {
        uint8_t* ptr = g_api.pba_index(r_ret, 0);
        if (ptr != nullptr) {
            std::memcpy(ptr, data, len);
        }
    }
}

inline void write_str_ptr(GDExtensionTypePtr r_ret, const char* data, size_t len) {
    g_api.str_dtor(r_ret);
    g_api.str_new_utf8_len(r_ret, data, static_cast<GDExtensionInt>(len));
}

inline std::span<const uint8_t> pba_span(GDExtensionConstTypePtr pba) {
    if (pba == nullptr) {
        return {};
    }
    GDExtensionInt len = 0;
    g_api.pba_size(const_cast<GDExtensionTypePtr>(pba), nullptr, &len, 0);
    if (len <= 0) {
        return {};
    }
    const uint8_t* ptr = g_api.pba_index_const(pba, 0);
    if (ptr == nullptr) {
        return {};
    }
    return {ptr, static_cast<size_t>(len)};
}

// Narrow UTF-32 char32_t* directly to UTF-8 bytes when pure ASCII using NEON/SSE2/SWAR.
// Returns true if all n codepoints were ASCII and written to dst; false if non-ASCII encountered.
inline bool narrow_utf32_ascii_simd(const char32_t* src, size_t n, uint8_t* dst) noexcept {
    size_t i = 0;
#if (defined(__aarch64__) || defined(_M_ARM64)) && defined(__ARM_NEON)
    const uint32x4_t hi_mask = vdupq_n_u32(0xFFFFFF80u);
    while (i + 16 <= n) {
        const uint32x4_t v0 = vld1q_u32(reinterpret_cast<const uint32_t*>(src + i));
        const uint32x4_t v1 = vld1q_u32(reinterpret_cast<const uint32_t*>(src + i + 4));
        const uint32x4_t v2 = vld1q_u32(reinterpret_cast<const uint32_t*>(src + i + 8));
        const uint32x4_t v3 = vld1q_u32(reinterpret_cast<const uint32_t*>(src + i + 12));
        const uint32x4_t any = vorrq_u32(vorrq_u32(v0, v1), vorrq_u32(v2, v3));
        if (vmaxvq_u32(vandq_u32(any, hi_mask)) != 0u) return false;
        const uint16x8_t p01 = vcombine_u16(vmovn_u32(v0), vmovn_u32(v1));
        const uint16x8_t p23 = vcombine_u16(vmovn_u32(v2), vmovn_u32(v3));
        const uint8x16_t packed = vcombine_u8(vmovn_u16(p01), vmovn_u16(p23));
        vst1q_u8(dst + i, packed);
        i += 16;
    }
#elif defined(__SSE2__) || defined(_M_X64) || (defined(_M_IX86_FP) && _M_IX86_FP >= 2)
    const __m128i hi_mask = _mm_set1_epi32(static_cast<int>(0xFFFFFF80u));
    while (i + 16 <= n) {
        const __m128i v0 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(src + i));
        const __m128i v1 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(src + i + 4));
        const __m128i v2 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(src + i + 8));
        const __m128i v3 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(src + i + 12));
        const __m128i any = _mm_or_si128(_mm_or_si128(v0, v1), _mm_or_si128(v2, v3));
        if (_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(any, hi_mask), _mm_setzero_si128()))
            != 0xFFFF) {
            return false;
        }
        const __m128i p01 = _mm_packs_epi32(v0, v1);
        const __m128i p23 = _mm_packs_epi32(v2, v3);
        const __m128i packed = _mm_packus_epi16(p01, p23);
        _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), packed);
        i += 16;
    }
#endif
    for (; i < n; ++i) {
        const char32_t c = src[i];
        if (c >= 0x80u) return false;
        dst[i] = static_cast<uint8_t>(c);
    }
    return true;
}

inline int64_t gdstr_get_len(GDExtensionConstTypePtr gdstr) {
    GDExtensionInt len = 0;
    g_api.str_length(const_cast<GDExtensionTypePtr>(gdstr), nullptr, &len, 0);
    return len;
}

inline std::string_view gdstr_to_utf8_scratch(GDExtensionConstTypePtr gdstr) {
    if (gdstr == nullptr) return {};
    const int64_t clen = gdstr_get_len(gdstr);
    if (clen <= 0) return {};
    const size_t n = static_cast<size_t>(clen);
    const char32_t* c32 = g_api.str_index_const(gdstr, 0);
    if (c32 != nullptr) {
        g_str_scratch.resize(n);
        if (narrow_utf32_ascii_simd(c32, n, reinterpret_cast<uint8_t*>(g_str_scratch.data()))) {
            return {g_str_scratch.data(), n};
        }
    }
    GDExtensionInt ulen = g_api.str_to_utf8(gdstr, nullptr, 0);
    if (ulen <= 0) return {};
    g_str_scratch.resize(static_cast<size_t>(ulen));
    g_api.str_to_utf8(gdstr, g_str_scratch.data(), ulen);
    return {g_str_scratch.data(), static_cast<size_t>(ulen)};
}

inline int64_t arr_get_size(GDExtensionConstTypePtr arr) {
    GDExtensionInt len = 0;
    g_api.arr_size(const_cast<GDExtensionTypePtr>(arr), nullptr, &len, 0);
    return len;
}

inline bool arr_set_size(GDExtensionTypePtr arr, int64_t n) {
    if (arr == nullptr || n < 0 || n > std::numeric_limits<int32_t>::max()) {
        return false;
    }
    GDExtensionInt len = n;
    const GDExtensionConstTypePtr args[1] = {&len};
    GDExtensionInt err = 0;
    g_api.arr_resize(arr, args, &err, 1);
    return err == 0;
}

inline void dict_do_clear(GDExtensionTypePtr dict) {
    if (dict == nullptr) return;
    g_api.dict_clear(dict, nullptr, nullptr, 0);
}

inline int64_t var_as_int(GDExtensionConstVariantPtr v) {
    if (v == nullptr) return 0;
    GDExtensionVariantType t = g_api.var_get_type(v);
    if (t == GDEXTENSION_VARIANT_TYPE_INT) {
        return *static_cast<const int64_t*>(g_api.var_int_ptr(const_cast<GDExtensionVariantPtr>(v)));
    }
    if (t == GDEXTENSION_VARIANT_TYPE_FLOAT) {
        return static_cast<int64_t>(
            *static_cast<const double*>(g_api.var_float_ptr(const_cast<GDExtensionVariantPtr>(v))));
    }
    if (t == GDEXTENSION_VARIANT_TYPE_BOOL) {
        return *static_cast<const uint8_t*>(g_api.var_bool_ptr(const_cast<GDExtensionVariantPtr>(v)))
                   ? 1
                   : 0;
    }
    return 0;
}

inline double var_as_float(GDExtensionConstVariantPtr v) {
    if (v == nullptr) return 0.0;
    GDExtensionVariantType t = g_api.var_get_type(v);
    if (t == GDEXTENSION_VARIANT_TYPE_FLOAT) {
        return *static_cast<const double*>(g_api.var_float_ptr(const_cast<GDExtensionVariantPtr>(v)));
    }
    if (t == GDEXTENSION_VARIANT_TYPE_INT) {
        return static_cast<double>(
            *static_cast<const int64_t*>(g_api.var_int_ptr(const_cast<GDExtensionVariantPtr>(v))));
    }
    return 0.0;
}

inline bool var_as_bool(GDExtensionConstVariantPtr v) {
    if (v == nullptr) return false;
    GDExtensionVariantType t = g_api.var_get_type(v);
    if (t == GDEXTENSION_VARIANT_TYPE_BOOL) {
        return *static_cast<const uint8_t*>(g_api.var_bool_ptr(const_cast<GDExtensionVariantPtr>(v)))
               != 0;
    }
    if (t == GDEXTENSION_VARIANT_TYPE_INT) {
        return *static_cast<const int64_t*>(g_api.var_int_ptr(const_cast<GDExtensionVariantPtr>(v)))
               != 0;
    }
    return false;
}

inline GDExtensionConstTypePtr var_as_str_ptr(GDExtensionConstVariantPtr v) {
    if (v == nullptr || g_api.var_get_type(v) != GDEXTENSION_VARIANT_TYPE_STRING) {
        return nullptr;
    }
    return g_api.var_str_ptr(const_cast<GDExtensionVariantPtr>(v));
}

inline GDExtensionConstTypePtr var_as_arr_ptr(GDExtensionConstVariantPtr v) {
    if (v == nullptr || g_api.var_get_type(v) != GDEXTENSION_VARIANT_TYPE_ARRAY) {
        return nullptr;
    }
    return g_api.var_arr_ptr(const_cast<GDExtensionVariantPtr>(v));
}

inline GDExtensionConstTypePtr var_as_dict_ptr(GDExtensionConstVariantPtr v) {
    if (v == nullptr || g_api.var_get_type(v) != GDEXTENSION_VARIANT_TYPE_DICTIONARY) {
        return nullptr;
    }
    return g_api.var_dict_ptr(const_cast<GDExtensionVariantPtr>(v));
}

inline void append_gdstr_wire(std::vector<uint8_t>& out, GDExtensionConstTypePtr gdstr) {
    if (gdstr == nullptr) {
        omnibuf::append_varint(out, 0);
        return;
    }
    const int64_t clen = gdstr_get_len(gdstr);
    if (clen <= 0) {
        omnibuf::append_varint(out, 0);
        return;
    }
    const size_t n = static_cast<size_t>(clen);
    const char32_t* c32 = g_api.str_index_const(gdstr, 0);
    if (c32 != nullptr) {
        const size_t start = out.size();
        omnibuf::append_varint(out, n);
        const size_t payload_pos = out.size();
        out.resize(payload_pos + n);
        if (narrow_utf32_ascii_simd(c32, n, out.data() + payload_pos)) {
            return;
        }
        out.resize(start);
    }
    GDExtensionInt len = g_api.str_to_utf8(gdstr, nullptr, 0);
    if (len <= 0) {
        omnibuf::append_varint(out, 0);
        return;
    }
    const size_t un = static_cast<size_t>(len);
    omnibuf::append_varint(out, un);
    const size_t pos = out.size();
    out.resize(pos + un);
    g_api.str_to_utf8(gdstr, reinterpret_cast<char*>(out.data() + pos), len);
}

// ============================================================================
// PeerUpdate Native SIMD Codec (Exact 366-byte canonical wire parity)
// ============================================================================

inline void encode_peer_update_impl(GDExtensionConstTypePtr peer_dict, std::vector<uint8_t>& out) {
    out.clear();
    if (peer_dict == nullptr) {
        return;
    }
    if (out.capacity() < 512) {
        out.reserve(512);
    }

    auto get = [peer_dict](const GDVariant& key) -> GDExtensionConstVariantPtr {
        return g_api.dict_index_const(peer_dict, &key);
    };

    // #1 asn (uint32)
    omnibuf::append_tag(out, 1, omnibuf::WireUint);
    omnibuf::append_varint(out, static_cast<uint32_t>(var_as_int(get(g_keys.asn))));

    // #2 router_id (string)
    omnibuf::append_tag(out, 2, omnibuf::WireString);
    append_gdstr_wire(out, var_as_str_ptr(get(g_keys.router_id)));

    // #3 active (bool)
    omnibuf::append_tag(
        out, 3, var_as_bool(get(g_keys.active)) ? omnibuf::WireBoolTrue : omnibuf::WireBoolFalse);

    // #4 uptime_sec (uint64)
    omnibuf::append_tag(out, 4, omnibuf::WireUint);
    omnibuf::append_varint(out, static_cast<uint64_t>(var_as_int(get(g_keys.uptime_sec))));

    // #5 rssi_dbm (sint32)
    omnibuf::append_tag(out, 5, omnibuf::WireSint);
    const int32_t rssi = static_cast<int32_t>(var_as_int(get(g_keys.rssi_dbm)));
    omnibuf::append_varint(out, omnibuf::encode_zigzag(static_cast<int64_t>(rssi)));

    // #6 cpu_load (float64)
    omnibuf::append_tag(out, 6, omnibuf::WireFloat64);
    const double cpu = var_as_float(get(g_keys.cpu_load));
    uint64_t cpu_bits = 0;
    std::memcpy(&cpu_bits, &cpu, 8);
    omnibuf::append_u64_le(out, cpu_bits);

    // #7 tags (WireArray<WireString>)
    if (auto tags = var_as_arr_ptr(get(g_keys.tags))) {
        const int64_t cnt = arr_get_size(tags);
        if (cnt > 0) {
            omnibuf::append_tag(out, 7, omnibuf::WireArray);
            const size_t slot = out.size();
            out.resize(slot + 2);
            out.push_back(omnibuf::WireString);
            omnibuf::append_varint(out, static_cast<uint64_t>(cnt));
            for (int64_t i = 0; i < cnt; ++i) {
                append_gdstr_wire(out, var_as_str_ptr(g_api.arr_index_const(tags, i)));
            }
            omnibuf::backpatch_container_len(out, slot);
        }
    }

    // #8 prefixes (WireArray<WireUint>)
    if (auto prefixes = var_as_arr_ptr(get(g_keys.prefixes))) {
        const int64_t cnt = arr_get_size(prefixes);
        if (cnt > 0) {
            omnibuf::append_tag(out, 8, omnibuf::WireArray);
            const size_t slot = out.size();
            out.resize(slot + 2);
            out.push_back(omnibuf::WireUint);
            omnibuf::append_varint(out, static_cast<uint64_t>(cnt));
            for (int64_t i = 0; i < cnt; ++i) {
                omnibuf::append_varint(
                    out, static_cast<uint32_t>(var_as_int(g_api.arr_index_const(prefixes, i))));
            }
            omnibuf::backpatch_container_len(out, slot);
        }
    }

    // #9 location (WireSubMsg)
    if (auto loc = var_as_dict_ptr(get(g_keys.location))) {
        auto lget = [loc](const GDVariant& key) -> GDExtensionConstVariantPtr {
            return g_api.dict_index_const(loc, &key);
        };
        omnibuf::append_tag(out, 9, omnibuf::WireSubMsg);
        const size_t slot = out.size();
        out.resize(slot + 2);

        omnibuf::append_tag(out, 1, omnibuf::WireString);
        append_gdstr_wire(out, var_as_str_ptr(lget(g_keys.region)));

        omnibuf::append_tag(out, 2, omnibuf::WireString);
        append_gdstr_wire(out, var_as_str_ptr(lget(g_keys.datacenter)));

        omnibuf::append_tag(out, 3, omnibuf::WireString);
        append_gdstr_wire(out, var_as_str_ptr(lget(g_keys.city)));

        omnibuf::append_tag(out, 4, omnibuf::WireUint);
        omnibuf::append_varint(out, static_cast<uint32_t>(var_as_int(lget(g_keys.rack))));

        omnibuf::append_tag(out, 5, omnibuf::WireFloat32);
        const float lat = static_cast<float>(var_as_float(lget(g_keys.latitude)));
        uint32_t lat_bits = 0;
        std::memcpy(&lat_bits, &lat, 4);
        omnibuf::append_u32_le(out, lat_bits);

        omnibuf::append_tag(out, 6, omnibuf::WireFloat32);
        const float lon = static_cast<float>(var_as_float(lget(g_keys.longitude)));
        uint32_t lon_bits = 0;
        std::memcpy(&lon_bits, &lon, 4);
        omnibuf::append_u32_le(out, lon_bits);

        omnibuf::backpatch_container_len(out, slot);
    }

    // #10 neighbors (WireArray<WireSubMsg>)
    if (auto neighbors = var_as_arr_ptr(get(g_keys.neighbors))) {
        const int64_t cnt = arr_get_size(neighbors);
        if (cnt > 0) {
            omnibuf::append_tag(out, 10, omnibuf::WireArray);
            const size_t aslot = out.size();
            out.resize(aslot + 2);
            out.push_back(omnibuf::WireSubMsg);
            omnibuf::append_varint(out, static_cast<uint64_t>(cnt));
            for (int64_t i = 0; i < cnt; ++i) {
                auto nb = var_as_dict_ptr(g_api.arr_index_const(neighbors, i));
                const size_t nslot = out.size();
                out.resize(nslot + 2);
                if (nb != nullptr) {
                    auto nget = [nb](const GDVariant& key) -> GDExtensionConstVariantPtr {
                        return g_api.dict_index_const(nb, &key);
                    };
                    omnibuf::append_tag(out, 1, omnibuf::WireUint);
                    omnibuf::append_varint(
                        out, static_cast<uint32_t>(var_as_int(nget(g_keys.peer_asn))));

                    omnibuf::append_tag(out, 2, omnibuf::WireString);
                    append_gdstr_wire(out, var_as_str_ptr(nget(g_keys.router)));

                    omnibuf::append_tag(out, 3, omnibuf::WireUint);
                    omnibuf::append_varint(
                        out, static_cast<uint32_t>(var_as_int(nget(g_keys.latency_us))));

                    omnibuf::append_tag(
                        out, 4,
                        var_as_bool(nget(g_keys.established)) ? omnibuf::WireBoolTrue
                                                              : omnibuf::WireBoolFalse);
                }
                omnibuf::backpatch_container_len(out, nslot);
            }
            omnibuf::backpatch_container_len(out, aslot);
        }
    }

    // #11 sequence (uint64)
    omnibuf::append_tag(out, 11, omnibuf::WireUint);
    omnibuf::append_varint(out, static_cast<uint64_t>(var_as_int(get(g_keys.sequence))));
}

inline bool read_u64(const uint8_t* data, size_t end, size_t& pos, uint64_t& val) noexcept {
    if (pos >= end) return false;
    const uint8_t b0 = data[pos];
    if (b0 & 1u) {
        val = b0 >> 1;
        pos += 1;
        return true;
    }
    if (b0 & 2u) {
        if (pos + 2 > end) return false;
        val = static_cast<uint64_t>(omnibuf::read_u16_le(data + pos) >> 2);
        pos += 2;
        return true;
    }
    if (b0 & 4u) {
        if (pos + 4 > end) return false;
        val = static_cast<uint64_t>(omnibuf::read_u32_le(data + pos) >> 3);
        pos += 4;
        return true;
    }
    if (b0 == 0u) {
        if (pos + 9 > end) return false;
        val = omnibuf::read_u64_le(data + pos + 1);
        pos += 9;
        return true;
    }
    return false;
}

inline bool decode_location_dict(std::span<const uint8_t> body,
                                 GDExtensionTypePtr loc_dict,
                                 uint32_t& seen,
                                 omnibuf::DecodeState& state) {
    const uint8_t* p = body.data();
    const size_t end = body.size();
    size_t pos = 0;

    while (pos < end) {
        uint64_t tag = 0;
        if (!read_u64(p, end, pos, tag) || (tag >> 4) > omnibuf::MAX_FIELD_NUMBER) return false;
        const uint32_t fnum = static_cast<uint32_t>(tag >> 4);
        const uint8_t wt = static_cast<uint8_t>(tag & 0x0Fu);
        if (fnum == 0) {
            auto f0 = omnibuf::validate_field0(body, pos, wt, 1, state);
            if (!f0) return false;
            pos = f0.value();
            continue;
        }
        if (fnum == 1 && wt == omnibuf::WireString) {
            uint64_t n = 0;
            if (!read_u64(p, end, pos, n) || n > end - pos) return false;
            if (!set_var_checked_utf8(g_api.dict_index(loc_dict, &g_keys.region), p + pos,
                                      static_cast<size_t>(n))) {
                return false;
            }
            pos += static_cast<size_t>(n);
            seen |= 1u << 1;
        } else if (fnum == 2 && wt == omnibuf::WireString) {
            uint64_t n = 0;
            if (!read_u64(p, end, pos, n) || n > end - pos) return false;
            if (!set_var_checked_utf8(g_api.dict_index(loc_dict, &g_keys.datacenter), p + pos,
                                      static_cast<size_t>(n))) {
                return false;
            }
            pos += static_cast<size_t>(n);
            seen |= 1u << 2;
        } else if (fnum == 3 && wt == omnibuf::WireString) {
            uint64_t n = 0;
            if (!read_u64(p, end, pos, n) || n > end - pos) return false;
            if (!set_var_checked_utf8(g_api.dict_index(loc_dict, &g_keys.city), p + pos,
                                      static_cast<size_t>(n))) {
                return false;
            }
            pos += static_cast<size_t>(n);
            seen |= 1u << 3;
        } else if (fnum == 4 && wt == omnibuf::WireUint) {
            uint64_t v = 0;
            if (!read_u64(p, end, pos, v)) return false;
            set_var_int(g_api.dict_index(loc_dict, &g_keys.rack), static_cast<uint32_t>(v));
            seen |= 1u << 4;
        } else if (fnum == 5 && wt == omnibuf::WireFloat32) {
            if (pos + 4 > end) return false;
            uint32_t bits = omnibuf::read_u32_le(p + pos);
            pos += 4;
            float fv = 0.0f;
            std::memcpy(&fv, &bits, 4);
            set_var_float(g_api.dict_index(loc_dict, &g_keys.latitude), static_cast<double>(fv));
            seen |= 1u << 5;
        } else if (fnum == 6 && wt == omnibuf::WireFloat32) {
            if (pos + 4 > end) return false;
            uint32_t bits = omnibuf::read_u32_le(p + pos);
            pos += 4;
            float fv = 0.0f;
            std::memcpy(&fv, &bits, 4);
            set_var_float(g_api.dict_index(loc_dict, &g_keys.longitude), static_cast<double>(fv));
            seen |= 1u << 6;
        } else {
            auto skip = omnibuf::validate_value(body, pos, wt, 1, state);
            if (!skip) return false;
            pos = skip.value();
        }
    }
    return true;
}

inline bool decode_neighbor_dict(std::span<const uint8_t> body,
                                 GDExtensionTypePtr nb_dict,
                                 omnibuf::DecodeState& state) {
    const uint8_t* p = body.data();
    const size_t end = body.size();
    size_t pos = 0;
    uint32_t seen = 0;

    while (pos < end) {
        uint64_t tag = 0;
        if (!read_u64(p, end, pos, tag) || (tag >> 4) > omnibuf::MAX_FIELD_NUMBER) return false;
        const uint32_t fnum = static_cast<uint32_t>(tag >> 4);
        const uint8_t wt = static_cast<uint8_t>(tag & 0x0Fu);
        if (fnum == 0) {
            auto f0 = omnibuf::validate_field0(body, pos, wt, 2, state);
            if (!f0) return false;
            pos = f0.value();
            continue;
        }
        if (fnum == 1 && wt == omnibuf::WireUint) {
            uint64_t v = 0;
            if (!read_u64(p, end, pos, v)) return false;
            set_var_int(g_api.dict_index(nb_dict, &g_keys.peer_asn), static_cast<uint32_t>(v));
            seen |= 1u << 1;
        } else if (fnum == 2 && wt == omnibuf::WireString) {
            uint64_t n = 0;
            if (!read_u64(p, end, pos, n) || n > end - pos) return false;
            if (!set_var_checked_utf8(g_api.dict_index(nb_dict, &g_keys.router), p + pos,
                                      static_cast<size_t>(n))) {
                return false;
            }
            pos += static_cast<size_t>(n);
            seen |= 1u << 2;
        } else if (fnum == 3 && wt == omnibuf::WireUint) {
            uint64_t v = 0;
            if (!read_u64(p, end, pos, v)) return false;
            set_var_int(g_api.dict_index(nb_dict, &g_keys.latency_us), static_cast<uint32_t>(v));
            seen |= 1u << 3;
        } else if (fnum == 4 && (wt == omnibuf::WireBoolTrue || wt == omnibuf::WireBoolFalse)) {
            set_var_bool(g_api.dict_index(nb_dict, &g_keys.established),
                         wt == omnibuf::WireBoolTrue);
            seen |= 1u << 4;
        } else {
            auto skip = omnibuf::validate_value(body, pos, wt, 2, state);
            if (!skip) return false;
            pos = skip.value();
        }
    }
    if ((seen & 0x1Eu) != 0x1Eu) {
        if (!(seen & (1u << 1))) set_var_int(g_api.dict_index(nb_dict, &g_keys.peer_asn), 0);
        if (!(seen & (1u << 2))) set_var_ascii(g_api.dict_index(nb_dict, &g_keys.router), "", 0);
        if (!(seen & (1u << 3))) set_var_int(g_api.dict_index(nb_dict, &g_keys.latency_us), 0);
        if (!(seen & (1u << 4))) set_var_bool(g_api.dict_index(nb_dict, &g_keys.established), false);
    }
    return true;
}

inline void decode_peer_update_impl(std::span<const uint8_t> packet, GDExtensionTypePtr out_dict) {
    if (out_dict == nullptr) return;
    dict_do_clear(out_dict);

    omnibuf::DecodeState state{};
    if (packet.size() > state.opts.max_message_bytes) {
        return;
    }

    uint32_t seen = 0;
    uint32_t loc_seen = 0;

    GDArray tags_arr{};
    g_api.arr_ctor(&tags_arr, nullptr);
    GDArray prefixes_arr{};
    g_api.arr_ctor(&prefixes_arr, nullptr);
    GDDictionary loc_dict{};
    g_api.dict_ctor(&loc_dict, nullptr);
    GDArray neighbors_arr{};
    g_api.arr_ctor(&neighbors_arr, nullptr);

    const uint8_t* p = packet.data();
    const size_t end = packet.size();
    size_t pos = 0;

    while (pos < end) {
        uint64_t tag = 0;
        if (!read_u64(p, end, pos, tag) || (tag >> 4) > omnibuf::MAX_FIELD_NUMBER) goto fail;
        const uint32_t fnum = static_cast<uint32_t>(tag >> 4);
        const uint8_t wt = static_cast<uint8_t>(tag & 0x0Fu);
        if (fnum == 0) {
            auto f0 = omnibuf::validate_field0(packet, pos, wt, 0, state);
            if (!f0) goto fail;
            pos = f0.value();
            continue;
        }
        switch (fnum) {
            case 1:
                if (wt == omnibuf::WireUint) {
                    uint64_t v = 0;
                    if (!read_u64(p, end, pos, v)) goto fail;
                    set_var_int(g_api.dict_index(out_dict, &g_keys.asn), static_cast<uint32_t>(v));
                    seen |= 1u << 1;
                    continue;
                }
                break;
            case 2:
                if (wt == omnibuf::WireString) {
                    uint64_t n = 0;
                    if (!read_u64(p, end, pos, n) || n > end - pos) goto fail;
                    if (!set_var_checked_utf8(g_api.dict_index(out_dict, &g_keys.router_id),
                                              p + pos, static_cast<size_t>(n))) {
                        goto fail;
                    }
                    pos += static_cast<size_t>(n);
                    seen |= 1u << 2;
                    continue;
                }
                break;
            case 3:
                if (wt == omnibuf::WireBoolTrue || wt == omnibuf::WireBoolFalse) {
                    set_var_bool(g_api.dict_index(out_dict, &g_keys.active),
                                 wt == omnibuf::WireBoolTrue);
                    seen |= 1u << 3;
                    continue;
                }
                break;
            case 4:
                if (wt == omnibuf::WireUint) {
                    uint64_t v = 0;
                    if (!read_u64(p, end, pos, v)) goto fail;
                    set_var_int(g_api.dict_index(out_dict, &g_keys.uptime_sec),
                                static_cast<int64_t>(v));
                    seen |= 1u << 4;
                    continue;
                }
                break;
            case 5:
                if (wt == omnibuf::WireSint) {
                    uint64_t u = 0;
                    if (!read_u64(p, end, pos, u)) goto fail;
                    set_var_int(g_api.dict_index(out_dict, &g_keys.rssi_dbm),
                                static_cast<int32_t>(omnibuf::decode_zigzag(u)));
                    seen |= 1u << 5;
                    continue;
                }
                break;
            case 6:
                if (wt == omnibuf::WireFloat64) {
                    if (pos + 8 > end) goto fail;
                    uint64_t bits = omnibuf::read_u64_le(p + pos);
                    pos += 8;
                    double dv = 0.0;
                    std::memcpy(&dv, &bits, 8);
                    set_var_float(g_api.dict_index(out_dict, &g_keys.cpu_load), dv);
                    seen |= 1u << 6;
                    continue;
                }
                break;
            case 7:
                if (wt == omnibuf::WireArray) {
                    uint64_t blen = 0;
                    if (!read_u64(p, end, pos, blen) || blen > end - pos) goto fail;
                    const size_t bend = pos + static_cast<size_t>(blen);
                    if (pos >= bend || p[pos++] != omnibuf::WireString) goto fail;
                    uint64_t cnt = 0;
                    if (!read_u64(p, bend, pos, cnt) || cnt > bend - pos) goto fail;
                    if (!state.charge_elements(static_cast<size_t>(cnt))) goto fail;
                    const int64_t old_sz = arr_get_size(&tags_arr);
                    if (cnt > static_cast<uint64_t>(std::numeric_limits<int32_t>::max() - old_sz)) {
                        goto fail;
                    }
                    if (!arr_set_size(&tags_arr, old_sz + static_cast<int64_t>(cnt))) goto fail;
                    for (uint64_t i = 0; i < cnt; ++i) {
                        uint64_t slen = 0;
                        if (!read_u64(p, bend, pos, slen) || slen > bend - pos) goto fail;
                        if (!set_var_checked_utf8(
                                g_api.arr_index(
                                    &tags_arr,
                                    static_cast<GDExtensionInt>(old_sz + static_cast<int64_t>(i))),
                                p + pos, static_cast<size_t>(slen))) {
                            goto fail;
                        }
                        pos += static_cast<size_t>(slen);
                    }
                    if (pos != bend) goto fail;
                    continue;
                }
                break;
            case 8:
                if (wt == omnibuf::WireArray) {
                    uint64_t blen = 0;
                    if (!read_u64(p, end, pos, blen) || blen > end - pos) goto fail;
                    const size_t bend = pos + static_cast<size_t>(blen);
                    if (pos >= bend || p[pos++] != omnibuf::WireUint) goto fail;
                    uint64_t cnt = 0;
                    if (!read_u64(p, bend, pos, cnt) || cnt > bend - pos) goto fail;
                    if (!state.charge_elements(static_cast<size_t>(cnt))) goto fail;
                    const int64_t old_sz = arr_get_size(&prefixes_arr);
                    if (cnt > static_cast<uint64_t>(std::numeric_limits<int32_t>::max() - old_sz)) {
                        goto fail;
                    }
                    if (!arr_set_size(&prefixes_arr, old_sz + static_cast<int64_t>(cnt))) goto fail;
                    for (uint64_t i = 0; i < cnt; ++i) {
                        uint64_t u = 0;
                        if (!read_u64(p, bend, pos, u)) goto fail;
                        set_var_int(
                            g_api.arr_index(
                                &prefixes_arr,
                                static_cast<GDExtensionInt>(old_sz + static_cast<int64_t>(i))),
                            static_cast<uint32_t>(u));
                    }
                    if (pos != bend) goto fail;
                    continue;
                }
                break;
            case 9:
                if (wt == omnibuf::WireSubMsg) {
                    uint64_t blen = 0;
                    if (!read_u64(p, end, pos, blen) || blen > end - pos) goto fail;
                    if (!decode_location_dict(packet.subspan(pos, static_cast<size_t>(blen)),
                                              &loc_dict, loc_seen, state)) {
                        goto fail;
                    }
                    pos += static_cast<size_t>(blen);
                    continue;
                }
                break;
            case 10:
                if (wt == omnibuf::WireArray) {
                    uint64_t blen = 0;
                    if (!read_u64(p, end, pos, blen) || blen > end - pos) goto fail;
                    const size_t bend = pos + static_cast<size_t>(blen);
                    if (pos >= bend || p[pos++] != omnibuf::WireSubMsg) goto fail;
                    uint64_t cnt = 0;
                    if (!read_u64(p, bend, pos, cnt) || cnt > bend - pos) goto fail;
                    if (!state.charge_elements(static_cast<size_t>(cnt))) goto fail;
                    const int64_t old_sz = arr_get_size(&neighbors_arr);
                    if (cnt > static_cast<uint64_t>(std::numeric_limits<int32_t>::max() - old_sz)) {
                        goto fail;
                    }
                    if (!arr_set_size(&neighbors_arr, old_sz + static_cast<int64_t>(cnt))) {
                        goto fail;
                    }
                    for (uint64_t i = 0; i < cnt; ++i) {
                        uint64_t elen = 0;
                        if (!read_u64(p, bend, pos, elen) || elen > bend - pos) goto fail;
                        GDDictionary nb{};
                        g_api.dict_ctor(&nb, nullptr);
                        if (!decode_neighbor_dict(packet.subspan(pos, static_cast<size_t>(elen)),
                                                  &nb, state)) {
                            g_api.dict_dtor(&nb);
                            goto fail;
                        }
                        GDExtensionVariantPtr slot = g_api.arr_index(
                            &neighbors_arr,
                            static_cast<GDExtensionInt>(old_sz + static_cast<int64_t>(i)));
                        g_api.var_destroy(slot);
                        g_api.var_from_dict(slot, &nb);
                        g_api.dict_dtor(&nb);
                        pos += static_cast<size_t>(elen);
                    }
                    if (pos != bend) goto fail;
                    continue;
                }
                break;
            case 11:
                if (wt == omnibuf::WireUint) {
                    uint64_t v = 0;
                    if (!read_u64(p, end, pos, v)) goto fail;
                    set_var_int(g_api.dict_index(out_dict, &g_keys.sequence),
                                static_cast<int64_t>(v));
                    seen |= 1u << 11;
                    continue;
                }
                break;
            default:
                break;
        }
        auto skip = omnibuf::validate_value(packet, pos, wt, 0, state);
        if (!skip) goto fail;
        pos = skip.value();
    }

    if ((seen & 0x87Eu) != 0x87Eu) {
        if (!(seen & (1u << 1))) set_var_int(g_api.dict_index(out_dict, &g_keys.asn), 0);
        if (!(seen & (1u << 2))) set_var_ascii(g_api.dict_index(out_dict, &g_keys.router_id), "", 0);
        if (!(seen & (1u << 3))) set_var_bool(g_api.dict_index(out_dict, &g_keys.active), false);
        if (!(seen & (1u << 4))) set_var_int(g_api.dict_index(out_dict, &g_keys.uptime_sec), 0);
        if (!(seen & (1u << 5))) set_var_int(g_api.dict_index(out_dict, &g_keys.rssi_dbm), 0);
        if (!(seen & (1u << 6))) set_var_float(g_api.dict_index(out_dict, &g_keys.cpu_load), 0.0);
        if (!(seen & (1u << 11))) set_var_int(g_api.dict_index(out_dict, &g_keys.sequence), 0);
    }
    if (loc_seen != 0 && (loc_seen & 0x7Eu) != 0x7Eu) {
        if (!(loc_seen & (1u << 1))) set_var_ascii(g_api.dict_index(&loc_dict, &g_keys.region), "", 0);
        if (!(loc_seen & (1u << 2))) set_var_ascii(g_api.dict_index(&loc_dict, &g_keys.datacenter), "", 0);
        if (!(loc_seen & (1u << 3))) set_var_ascii(g_api.dict_index(&loc_dict, &g_keys.city), "", 0);
        if (!(loc_seen & (1u << 4))) set_var_int(g_api.dict_index(&loc_dict, &g_keys.rack), 0);
        if (!(loc_seen & (1u << 5))) set_var_float(g_api.dict_index(&loc_dict, &g_keys.latitude), 0.0);
        if (!(loc_seen & (1u << 6))) set_var_float(g_api.dict_index(&loc_dict, &g_keys.longitude), 0.0);
    }
    {
        GDExtensionVariantPtr tslot = g_api.dict_index(out_dict, &g_keys.tags);
        g_api.var_destroy(tslot);
        g_api.var_from_arr(tslot, &tags_arr);
        g_api.arr_dtor(&tags_arr);

        GDExtensionVariantPtr pslot = g_api.dict_index(out_dict, &g_keys.prefixes);
        g_api.var_destroy(pslot);
        g_api.var_from_arr(pslot, &prefixes_arr);
        g_api.arr_dtor(&prefixes_arr);

        GDExtensionVariantPtr lslot = g_api.dict_index(out_dict, &g_keys.location);
        g_api.var_destroy(lslot);
        g_api.var_from_dict(lslot, &loc_dict);
        g_api.dict_dtor(&loc_dict);

        GDExtensionVariantPtr nslot = g_api.dict_index(out_dict, &g_keys.neighbors);
        g_api.var_destroy(nslot);
        g_api.var_from_arr(nslot, &neighbors_arr);
        g_api.arr_dtor(&neighbors_arr);
    }
    return;

fail:
    g_api.arr_dtor(&tags_arr);
    g_api.arr_dtor(&prefixes_arr);
    g_api.dict_dtor(&loc_dict);
    g_api.arr_dtor(&neighbors_arr);
    dict_do_clear(out_dict);
}

// ============================================================================
// General Self-Describing Dictionary Codec (Field #0 SchemaMeta + Scalars/Nested)
// ============================================================================

inline uintptr_t dict_identity(GDExtensionConstTypePtr dict) noexcept {
    if (dict == nullptr) return 0;
    uintptr_t handle = 0;
    std::memcpy(&handle, dict, sizeof(handle));
    return handle;
}

inline bool encode_dict_body(GDExtensionConstTypePtr dict,
                             std::vector<uint8_t>& out,
                             int depth,
                             std::vector<uintptr_t>& visiting);

inline bool encode_variant_field_native(uint32_t fnum,
                                        GDExtensionConstVariantPtr val,
                                        std::vector<uint8_t>& out,
                                        int depth,
                                        std::vector<uintptr_t>& visiting) {
    if (val == nullptr || depth > 32) return false;
    switch (g_api.var_get_type(val)) {
        case GDEXTENSION_VARIANT_TYPE_BOOL:
            omnibuf::append_tag(
                out, fnum, var_as_bool(val) ? omnibuf::WireBoolTrue : omnibuf::WireBoolFalse);
            return true;
        case GDEXTENSION_VARIANT_TYPE_INT:
            omnibuf::append_tag(out, fnum, omnibuf::WireSint);
            omnibuf::append_varint(out, omnibuf::encode_zigzag(var_as_int(val)));
            return true;
        case GDEXTENSION_VARIANT_TYPE_FLOAT: {
            omnibuf::append_tag(out, fnum, omnibuf::WireFloat64);
            const double d = var_as_float(val);
            uint64_t bits = 0;
            std::memcpy(&bits, &d, 8);
            omnibuf::append_u64_le(out, bits);
            return true;
        }
        case GDEXTENSION_VARIANT_TYPE_STRING:
            omnibuf::append_tag(out, fnum, omnibuf::WireString);
            append_gdstr_wire(out, var_as_str_ptr(val));
            return true;
        case GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY: {
            auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(val)));
            omnibuf::append_tag(out, fnum, omnibuf::WireBytes);
            omnibuf::append_varint(out, sp.size());
            if (!sp.empty()) {
                out.insert(out.end(), sp.begin(), sp.end());
            }
            return true;
        }
        case GDEXTENSION_VARIANT_TYPE_DICTIONARY: {
            if (depth + 1 > 32) return false;
            omnibuf::append_tag(out, fnum, omnibuf::WireSubMsg);
            const size_t slot = out.size();
            out.resize(slot + 2);
            if (!encode_dict_body(var_as_dict_ptr(val), out, depth + 1, visiting)) {
                return false;
            }
            omnibuf::backpatch_container_len(out, slot);
            return true;
        }
        default:
            return false;
    }
}

inline bool encode_dict_body(GDExtensionConstTypePtr dict,
                             std::vector<uint8_t>& out,
                             int depth,
                             std::vector<uintptr_t>& visiting) {
    if (dict == nullptr || depth > 32) return false;
    const uintptr_t id = dict_identity(dict);
    if (id != 0 && std::find(visiting.begin(), visiting.end(), id) != visiting.end()) {
        return false;
    }
    visiting.push_back(id);

    GDArray keys_arr{};
    g_api.arr_ctor(&keys_arr, nullptr);
    g_api.dict_keys(const_cast<GDExtensionTypePtr>(dict), nullptr, &keys_arr, 0);
    const int64_t count = arr_get_size(&keys_arr);
    if (count <= 0) {
        g_api.arr_dtor(&keys_arr);
        visiting.pop_back();
        return true;
    }
    struct Entry {
        std::string key;
        GDExtensionConstVariantPtr val;
    };
    std::vector<Entry> entries;
    entries.reserve(static_cast<size_t>(count));
    for (int64_t i = 0; i < count; ++i) {
        GDExtensionVariantPtr kv = g_api.arr_index_const(&keys_arr, i);
        GDExtensionConstTypePtr sp = var_as_str_ptr(kv);
        if (sp == nullptr) {
            g_api.arr_dtor(&keys_arr);
            visiting.pop_back();
            return false;
        }
        auto sv = gdstr_to_utf8_scratch(sp);
        entries.push_back({std::string(sv.data(), sv.size()), g_api.dict_index_const(dict, kv)});
    }
    std::sort(entries.begin(), entries.end(),
              [](const Entry& a, const Entry& b) { return a.key < b.key; });

    // Field #0 SchemaMeta
    out.push_back(0x19u);
    const size_t f0_slot = out.size();
    out.resize(f0_slot + 2);
    omnibuf::append_tag(out, 2, omnibuf::WireMap);
    const size_t m_slot = out.size();
    out.resize(m_slot + 2);
    out.push_back(omnibuf::WireUint);
    out.push_back(omnibuf::WireString);
    omnibuf::append_varint(out, entries.size());
    for (size_t i = 0; i < entries.size(); ++i) {
        omnibuf::append_varint(out, i + 1);
        omnibuf::append_varint(out, entries[i].key.size());
        out.insert(out.end(), entries[i].key.begin(), entries[i].key.end());
    }
    omnibuf::backpatch_container_len(out, m_slot);
    omnibuf::backpatch_container_len(out, f0_slot);

    for (size_t i = 0; i < entries.size(); ++i) {
        if (!encode_variant_field_native(static_cast<uint32_t>(i + 1), entries[i].val, out, depth,
                                         visiting)) {
            g_api.arr_dtor(&keys_arr);
            visiting.pop_back();
            return false;
        }
    }
    g_api.arr_dtor(&keys_arr);
    visiting.pop_back();
    return true;
}

inline bool blind_value_to_variant(const omnibuf::BlindValue& val, GDExtensionVariantPtr dst);

inline bool blind_obj_to_dict(const omnibuf::BlindObject& obj, GDExtensionTypePtr dict) {
    dict_do_clear(dict);
    for (const auto& [k, v] : obj) {
        GDVariant key_var = make_str_variant(k.data(), k.size());
        GDExtensionVariantPtr slot = g_api.dict_index(dict, &key_var);
        const bool ok = blind_value_to_variant(v, slot);
        g_api.var_destroy(&key_var);
        if (!ok) {
            dict_do_clear(dict);
            return false;
        }
    }
    return true;
}

inline bool blind_value_to_variant(const omnibuf::BlindValue& val, GDExtensionVariantPtr dst) {
    return std::visit(
        [dst](const auto& x) -> bool {
            using T = std::decay_t<decltype(x)>;
            if constexpr (std::is_same_v<T, uint64_t>) {
                set_var_int(dst, static_cast<int64_t>(x));
                return true;
            } else if constexpr (std::is_same_v<T, int64_t>) {
                set_var_int(dst, x);
                return true;
            } else if constexpr (std::is_same_v<T, bool>) {
                set_var_bool(dst, x);
                return true;
            } else if constexpr (std::is_same_v<T, float>) {
                set_var_float(dst, static_cast<double>(x));
                return true;
            } else if constexpr (std::is_same_v<T, double>) {
                set_var_float(dst, x);
                return true;
            } else if constexpr (std::is_same_v<T, std::string>) {
                set_var_utf8(dst, x.data(), x.size());
                return true;
            } else if constexpr (std::is_same_v<T, omnibuf::BlindBytes>) {
                set_var_pba(dst, x.data.data(), x.data.size());
                return true;
            } else if constexpr (std::is_same_v<T, omnibuf::BlindArray>) {
                GDArray arr{};
                g_api.arr_ctor(&arr, nullptr);
                if (!arr_set_size(&arr, static_cast<int64_t>(x.size()))) {
                    g_api.arr_dtor(&arr);
                    return false;
                }
                for (size_t i = 0; i < x.size(); ++i) {
                    if (!blind_value_to_variant(
                            x[i], g_api.arr_index(&arr, static_cast<GDExtensionInt>(i)))) {
                        g_api.arr_dtor(&arr);
                        return false;
                    }
                }
                g_api.var_destroy(dst);
                g_api.var_from_arr(dst, &arr);
                g_api.arr_dtor(&arr);
                return true;
            } else if constexpr (std::is_same_v<T, omnibuf::BlindObject>) {
                GDDictionary sub{};
                g_api.dict_ctor(&sub, nullptr);
                if (!blind_obj_to_dict(x, &sub)) {
                    g_api.dict_dtor(&sub);
                    return false;
                }
                g_api.var_destroy(dst);
                g_api.var_from_dict(dst, &sub);
                g_api.dict_dtor(&sub);
                return true;
            } else {
                g_api.var_destroy(dst);
                g_api.var_new_nil(dst);
                return true;
            }
        },
        val.v);
}

// ============================================================================
// Opaque Header-Hop & In-Place Splicing (C++20 SIMD)
// ============================================================================

inline bool is_valid_field_number(int64_t fnum) noexcept {
    return fnum >= 1 && fnum <= static_cast<int64_t>(omnibuf::MAX_FIELD_NUMBER);
}

inline void splice_single_field_raw(std::span<const uint8_t> src,
                                    uint32_t target_fnum,
                                    std::span<const uint8_t> replacement,
                                    std::vector<uint8_t>& out) {
    out.clear();
    if (target_fnum < 1 || target_fnum > omnibuf::MAX_FIELD_NUMBER) {
        out.assign(src.begin(), src.end());
        return;
    }
    out.reserve(src.size() + replacement.size() + 16);
    const uint8_t* p = src.data();
    const size_t end = src.size();
    size_t pos = 0;
    size_t copy_start = 0;
    bool emitted = false;

    while (pos < end) {
        const size_t field_start = pos;
        uint64_t tag = 0;
        if (!read_u64(p, end, pos, tag) || (tag >> 4) > omnibuf::MAX_FIELD_NUMBER) {
            out.assign(src.begin(), src.end());
            return;
        }
        const uint32_t fnum = static_cast<uint32_t>(tag >> 4);
        const uint8_t wt = static_cast<uint8_t>(tag & 0x0Fu);
        auto skip = omnibuf::skip_value(src, pos, wt);
        if (!skip) {
            out.assign(src.begin(), src.end());
            return;
        }
        pos = skip.value();
        if (fnum == target_fnum) {
            if (field_start > copy_start) {
                out.insert(out.end(), p + copy_start, p + field_start);
            }
            if (!emitted) {
                emitted = true;
                if (!replacement.empty()) {
                    out.insert(out.end(), replacement.begin(), replacement.end());
                }
            }
            copy_start = pos;
        }
    }
    if (end > copy_start) {
        out.insert(out.end(), p + copy_start, p + end);
    }
    if (!emitted && !replacement.empty()) {
        out.insert(out.end(), replacement.begin(), replacement.end());
    }
}

inline void splice_grow_nested_string_impl(std::span<const uint8_t> src,
                                           int64_t submsg_fnum_i64,
                                           int64_t inner_fnum_i64,
                                           std::string_view new_str,
                                           std::vector<uint8_t>& out) {
    if (!is_valid_field_number(submsg_fnum_i64) || !is_valid_field_number(inner_fnum_i64)) {
        out.assign(src.begin(), src.end());
        return;
    }
    const uint32_t submsg_fnum = static_cast<uint32_t>(submsg_fnum_i64);
    const uint32_t inner_fnum = static_cast<uint32_t>(inner_fnum_i64);
    auto [sub_merged, ok] = omnibuf::read_submsg(src, submsg_fnum);
    if (!ok) {
        out.assign(src.begin(), src.end());
        return;
    }
    std::vector<uint8_t> inner_patch;
    inner_patch.reserve(new_str.size() + 16);
    omnibuf::append_tag(inner_patch, inner_fnum, omnibuf::WireString);
    omnibuf::append_varint(inner_patch, new_str.size());
    inner_patch.insert(inner_patch.end(), new_str.begin(), new_str.end());

    std::vector<uint8_t> new_sub_body;
    splice_single_field_raw(sub_merged, inner_fnum, inner_patch, new_sub_body);

    std::vector<uint8_t> outer_patch;
    outer_patch.reserve(new_sub_body.size() + 16);
    omnibuf::append_tag(outer_patch, submsg_fnum, omnibuf::WireSubMsg);
    omnibuf::append_varint(outer_patch, new_sub_body.size());
    outer_patch.insert(outer_patch.end(), new_sub_body.begin(), new_sub_body.end());

    splice_single_field_raw(src, submsg_fnum, outer_patch, out);
}

// ============================================================================
// Method Bindings (ptrcall + dynamic call)
// ============================================================================

inline bool validate_call_argc(GDExtensionInt p_argc,
                               GDExtensionInt expected,
                               GDExtensionCallError* r_err) {
    if (p_argc < expected) {
        if (r_err != nullptr) {
            r_err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS;
            r_err->expected = static_cast<int32_t>(expected);
        }
        return false;
    }
    if (p_argc > expected) {
        if (r_err != nullptr) {
            r_err->error = GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
            r_err->expected = static_cast<int32_t>(expected);
        }
        return false;
    }
    return true;
}

inline bool validate_call_arg(const GDExtensionConstVariantPtr* p_args,
                              int32_t i,
                              GDExtensionVariantType expected_type,
                              GDExtensionCallError* r_err) {
    if (p_args == nullptr || p_args[i] == nullptr ||
        g_api.var_get_type(p_args[i]) != expected_type) {
        if (r_err != nullptr) {
            r_err->error = GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;
            r_err->argument = i;
            r_err->expected = static_cast<int32_t>(expected_type);
        }
        return false;
    }
    return true;
}

void ptrcall_encode_peer_update(void*,
                                GDExtensionClassInstancePtr,
                                const GDExtensionConstTypePtr* p_args,
                                GDExtensionTypePtr r_ret) {
    encode_peer_update_impl(p_args[0], g_scratch);
    write_pba_ptr(r_ret, g_scratch.data(), g_scratch.size());
}

void call_encode_peer_update(void*,
                             GDExtensionClassInstancePtr,
                             const GDExtensionConstVariantPtr* p_args,
                             GDExtensionInt p_argc,
                             GDExtensionVariantPtr r_ret,
                             GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_DICTIONARY, r_err)) {
        return;
    }
    encode_peer_update_impl(var_as_dict_ptr(p_args[0]), g_scratch);
    if (r_ret != nullptr) {
        set_var_pba(r_ret, g_scratch.data(), g_scratch.size());
    }
}

void ptrcall_decode_peer_update(void*,
                                GDExtensionClassInstancePtr,
                                const GDExtensionConstTypePtr* p_args,
                                GDExtensionTypePtr r_ret) {
    decode_peer_update_impl(pba_span(p_args[0]), r_ret);
}

void call_decode_peer_update(void*,
                             GDExtensionClassInstancePtr,
                             const GDExtensionConstVariantPtr* p_args,
                             GDExtensionInt p_argc,
                             GDExtensionVariantPtr r_ret,
                             GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err)) {
        return;
    }
    GDDictionary d{};
    g_api.dict_ctor(&d, nullptr);
    auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    decode_peer_update_impl(sp, &d);
    if (r_ret != nullptr) {
        g_api.var_destroy(r_ret);
        g_api.var_from_dict(r_ret, &d);
    }
    g_api.dict_dtor(&d);
}

void ptrcall_encode_dict(void*,
                         GDExtensionClassInstancePtr,
                         const GDExtensionConstTypePtr* p_args,
                         GDExtensionTypePtr r_ret) {
    g_scratch.clear();
    std::vector<uintptr_t> visiting;
    if (!encode_dict_body(p_args[0], g_scratch, 0, visiting)) {
        g_scratch.clear();
    }
    write_pba_ptr(r_ret, g_scratch.data(), g_scratch.size());
}

void call_encode_dict(void*,
                      GDExtensionClassInstancePtr,
                      const GDExtensionConstVariantPtr* p_args,
                      GDExtensionInt p_argc,
                      GDExtensionVariantPtr r_ret,
                      GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_DICTIONARY, r_err)) {
        return;
    }
    g_scratch.clear();
    std::vector<uintptr_t> visiting;
    if (!encode_dict_body(var_as_dict_ptr(p_args[0]), g_scratch, 0, visiting)) {
        g_scratch.clear();
    }
    if (r_ret != nullptr) {
        set_var_pba(r_ret, g_scratch.data(), g_scratch.size());
    }
}

void ptrcall_decode_dict(void*,
                         GDExtensionClassInstancePtr,
                         const GDExtensionConstTypePtr* p_args,
                         GDExtensionTypePtr r_ret) {
    dict_do_clear(r_ret);
    auto res = omnibuf::decode_blind(pba_span(p_args[0]));
    if (res) {
        (void)blind_obj_to_dict(res.value(), r_ret);
    }
}

void call_decode_dict(void*,
                      GDExtensionClassInstancePtr,
                      const GDExtensionConstVariantPtr* p_args,
                      GDExtensionInt p_argc,
                      GDExtensionVariantPtr r_ret,
                      GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err)) {
        return;
    }
    GDDictionary d{};
    g_api.dict_ctor(&d, nullptr);
    auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    auto res = omnibuf::decode_blind(sp);
    if (res) {
        (void)blind_obj_to_dict(res.value(), &d);
    }
    if (r_ret != nullptr) {
        g_api.var_destroy(r_ret);
        g_api.var_from_dict(r_ret, &d);
    }
    g_api.dict_dtor(&d);
}

void ptrcall_opaque_get_nested_string(void*,
                                      GDExtensionClassInstancePtr,
                                      const GDExtensionConstTypePtr* p_args,
                                      GDExtensionTypePtr r_ret) {
    const auto sp = pba_span(p_args[0]);
    const int64_t sub_i64 = *static_cast<const int64_t*>(p_args[1]);
    const int64_t inner_i64 = *static_cast<const int64_t*>(p_args[2]);
    if (!is_valid_field_number(sub_i64) || !is_valid_field_number(inner_i64)) {
        write_str_ptr(r_ret, "", 0);
        return;
    }
    const uint32_t sub_fnum = static_cast<uint32_t>(sub_i64);
    const uint32_t inner_fnum = static_cast<uint32_t>(inner_i64);
    auto [sub, ok] = omnibuf::locate_last_submsg_slice(sp, sub_fnum);
    if (!ok) {
        write_str_ptr(r_ret, "", 0);
        return;
    }
    auto [sv, found] = omnibuf::read_string_view(sub, inner_fnum);
    if (!found) {
        write_str_ptr(r_ret, "", 0);
        return;
    }
    write_str_ptr(r_ret, sv.data(), sv.size());
}

void call_opaque_get_nested_string(void*,
                                   GDExtensionClassInstancePtr,
                                   const GDExtensionConstVariantPtr* p_args,
                                   GDExtensionInt p_argc,
                                   GDExtensionVariantPtr r_ret,
                                   GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 3, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err) ||
        !validate_call_arg(p_args, 1, GDEXTENSION_VARIANT_TYPE_INT, r_err) ||
        !validate_call_arg(p_args, 2, GDEXTENSION_VARIANT_TYPE_INT, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    const int64_t sub_i64 = var_as_int(p_args[1]);
    const int64_t inner_i64 = var_as_int(p_args[2]);
    if (!is_valid_field_number(sub_i64) || !is_valid_field_number(inner_i64)) {
        if (r_ret != nullptr) set_var_utf8(r_ret, "", 0);
        return;
    }
    const uint32_t sub_fnum = static_cast<uint32_t>(sub_i64);
    const uint32_t inner_fnum = static_cast<uint32_t>(inner_i64);
    auto [sub, ok] = omnibuf::locate_last_submsg_slice(sp, sub_fnum);
    if (!ok) {
        if (r_ret != nullptr) set_var_utf8(r_ret, "", 0);
        return;
    }
    auto [sv, found] = omnibuf::read_string_view(sub, inner_fnum);
    if (r_ret != nullptr) {
        set_var_utf8(r_ret, found ? sv.data() : "", found ? sv.size() : 0);
    }
}

void ptrcall_opaque_get_uint(void*,
                             GDExtensionClassInstancePtr,
                             const GDExtensionConstTypePtr* p_args,
                             GDExtensionTypePtr r_ret) {
    const auto sp = pba_span(p_args[0]);
    const int64_t fnum_i64 = *static_cast<const int64_t*>(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        *static_cast<int64_t*>(r_ret) = 0;
        return;
    }
    auto [val, ok] = omnibuf::read_uint(sp, static_cast<uint32_t>(fnum_i64));
    *static_cast<int64_t*>(r_ret) = ok ? static_cast<int64_t>(val) : 0;
}

void call_opaque_get_uint(void*,
                          GDExtensionClassInstancePtr,
                          const GDExtensionConstVariantPtr* p_args,
                          GDExtensionInt p_argc,
                          GDExtensionVariantPtr r_ret,
                          GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 2, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err) ||
        !validate_call_arg(p_args, 1, GDEXTENSION_VARIANT_TYPE_INT, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    const int64_t fnum_i64 = var_as_int(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        if (r_ret != nullptr) set_var_int(r_ret, 0);
        return;
    }
    auto [val, ok] = omnibuf::read_uint(sp, static_cast<uint32_t>(fnum_i64));
    if (r_ret != nullptr) {
        set_var_int(r_ret, ok ? static_cast<int64_t>(val) : 0);
    }
}

void ptrcall_opaque_splice_uint(void*,
                                GDExtensionClassInstancePtr,
                                const GDExtensionConstTypePtr* p_args,
                                GDExtensionTypePtr r_ret) {
    const auto sp = pba_span(p_args[0]);
    const int64_t fnum_i64 = *static_cast<const int64_t*>(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        write_pba_ptr(r_ret, sp.data(), sp.size());
        return;
    }
    const uint32_t fnum = static_cast<uint32_t>(fnum_i64);
    const uint64_t val = static_cast<uint64_t>(*static_cast<const int64_t*>(p_args[2]));
    uint8_t patch_buf[20];
    uint8_t* ptr = omnibuf::write_varint_raw(
        patch_buf, (static_cast<uint64_t>(fnum) << 4) | omnibuf::WireUint);
    ptr = omnibuf::write_varint_raw(ptr, val);
    splice_single_field_raw(
        sp, fnum, std::span<const uint8_t>(patch_buf, static_cast<size_t>(ptr - patch_buf)),
        g_scratch);
    write_pba_ptr(r_ret, g_scratch.data(), g_scratch.size());
}

void call_opaque_splice_uint(void*,
                             GDExtensionClassInstancePtr,
                             const GDExtensionConstVariantPtr* p_args,
                             GDExtensionInt p_argc,
                             GDExtensionVariantPtr r_ret,
                             GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 3, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err) ||
        !validate_call_arg(p_args, 1, GDEXTENSION_VARIANT_TYPE_INT, r_err) ||
        !validate_call_arg(p_args, 2, GDEXTENSION_VARIANT_TYPE_INT, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    const int64_t fnum_i64 = var_as_int(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        if (r_ret != nullptr) set_var_pba(r_ret, sp.data(), sp.size());
        return;
    }
    const uint32_t fnum = static_cast<uint32_t>(fnum_i64);
    const uint64_t val = static_cast<uint64_t>(var_as_int(p_args[2]));
    uint8_t patch_buf[20];
    uint8_t* ptr = omnibuf::write_varint_raw(
        patch_buf, (static_cast<uint64_t>(fnum) << 4) | omnibuf::WireUint);
    ptr = omnibuf::write_varint_raw(ptr, val);
    splice_single_field_raw(
        sp, fnum, std::span<const uint8_t>(patch_buf, static_cast<size_t>(ptr - patch_buf)),
        g_scratch);
    if (r_ret != nullptr) {
        set_var_pba(r_ret, g_scratch.data(), g_scratch.size());
    }
}

void ptrcall_opaque_splice_field(void*,
                                 GDExtensionClassInstancePtr,
                                 const GDExtensionConstTypePtr* p_args,
                                 GDExtensionTypePtr r_ret) {
    const auto sp = pba_span(p_args[0]);
    const int64_t fnum_i64 = *static_cast<const int64_t*>(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        write_pba_ptr(r_ret, sp.data(), sp.size());
        return;
    }
    const auto repl = pba_span(p_args[2]);
    splice_single_field_raw(sp, static_cast<uint32_t>(fnum_i64), repl, g_scratch);
    write_pba_ptr(r_ret, g_scratch.data(), g_scratch.size());
}

void call_opaque_splice_field(void*,
                              GDExtensionClassInstancePtr,
                              const GDExtensionConstVariantPtr* p_args,
                              GDExtensionInt p_argc,
                              GDExtensionVariantPtr r_ret,
                              GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 3, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err) ||
        !validate_call_arg(p_args, 1, GDEXTENSION_VARIANT_TYPE_INT, r_err) ||
        !validate_call_arg(p_args, 2, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    const int64_t fnum_i64 = var_as_int(p_args[1]);
    if (!is_valid_field_number(fnum_i64)) {
        if (r_ret != nullptr) set_var_pba(r_ret, sp.data(), sp.size());
        return;
    }
    const auto repl = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[2])));
    splice_single_field_raw(sp, static_cast<uint32_t>(fnum_i64), repl, g_scratch);
    if (r_ret != nullptr) {
        set_var_pba(r_ret, g_scratch.data(), g_scratch.size());
    }
}

void ptrcall_opaque_grow_nested_string(void*,
                                       GDExtensionClassInstancePtr,
                                       const GDExtensionConstTypePtr* p_args,
                                       GDExtensionTypePtr r_ret) {
    const auto sp = pba_span(p_args[0]);
    const int64_t sub_fnum = *static_cast<const int64_t*>(p_args[1]);
    const int64_t inner_fnum = *static_cast<const int64_t*>(p_args[2]);
    const auto sv = gdstr_to_utf8_scratch(p_args[3]);
    splice_grow_nested_string_impl(sp, sub_fnum, inner_fnum, sv, g_scratch);
    write_pba_ptr(r_ret, g_scratch.data(), g_scratch.size());
}

void call_opaque_grow_nested_string(void*,
                                    GDExtensionClassInstancePtr,
                                    const GDExtensionConstVariantPtr* p_args,
                                    GDExtensionInt p_argc,
                                    GDExtensionVariantPtr r_ret,
                                    GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 4, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err) ||
        !validate_call_arg(p_args, 1, GDEXTENSION_VARIANT_TYPE_INT, r_err) ||
        !validate_call_arg(p_args, 2, GDEXTENSION_VARIANT_TYPE_INT, r_err) ||
        !validate_call_arg(p_args, 3, GDEXTENSION_VARIANT_TYPE_STRING, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    const int64_t sub_fnum = var_as_int(p_args[1]);
    const int64_t inner_fnum = var_as_int(p_args[2]);
    const auto sv = gdstr_to_utf8_scratch(var_as_str_ptr(p_args[3]));
    splice_grow_nested_string_impl(sp, sub_fnum, inner_fnum, sv, g_scratch);
    if (r_ret != nullptr) {
        set_var_pba(r_ret, g_scratch.data(), g_scratch.size());
    }
}

void ptrcall_decode_blind_json(void*,
                               GDExtensionClassInstancePtr,
                               const GDExtensionConstTypePtr* p_args,
                               GDExtensionTypePtr r_ret) {
    auto res = omnibuf::decode_blind_json(pba_span(p_args[0]));
    if (!res) {
        write_str_ptr(r_ret, "", 0);
        return;
    }
    write_str_ptr(r_ret, res.value().data(), res.value().size());
}

void call_decode_blind_json(void*,
                            GDExtensionClassInstancePtr,
                            const GDExtensionConstVariantPtr* p_args,
                            GDExtensionInt p_argc,
                            GDExtensionVariantPtr r_ret,
                            GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    auto res = omnibuf::decode_blind_json(sp);
    if (r_ret != nullptr) {
        if (!res) {
            set_var_utf8(r_ret, "", 0);
        } else {
            set_var_utf8(r_ret, res.value().data(), res.value().size());
        }
    }
}

void ptrcall_validate(void*,
                      GDExtensionClassInstancePtr,
                      const GDExtensionConstTypePtr* p_args,
                      GDExtensionTypePtr r_ret) {
    auto res = omnibuf::validate_message_bytes(pba_span(p_args[0]), 0);
    *static_cast<uint8_t*>(r_ret) = res ? 1 : 0;
}

void call_validate(void*,
                   GDExtensionClassInstancePtr,
                   const GDExtensionConstVariantPtr* p_args,
                   GDExtensionInt p_argc,
                   GDExtensionVariantPtr r_ret,
                   GDExtensionCallError* r_err) {
    if (!validate_call_argc(p_argc, 1, r_err) ||
        !validate_call_arg(p_args, 0, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, r_err)) {
        return;
    }
    const auto sp = pba_span(g_api.var_pba_ptr(const_cast<GDExtensionVariantPtr>(p_args[0])));
    auto res = omnibuf::validate_message_bytes(sp, 0);
    if (r_ret != nullptr) {
        set_var_bool(r_ret, static_cast<bool>(res));
    }
}

// ============================================================================
// Class & Method Registration
// ============================================================================

struct ArgSpec {
    const char* name;
    GDExtensionVariantType type;
};

void register_static_method(GDExtensionConstStringNamePtr cls_name,
                            const char* method_name,
                            GDExtensionClassMethodCall call_fn,
                            GDExtensionClassMethodPtrCall ptrcall_fn,
                            GDExtensionVariantType ret_type,
                            std::initializer_list<ArgSpec> args) {
    GDStringName sn_method = make_sn(method_name);
    GDStringName sn_empty = make_sn("");
    GDString s_empty{};
    g_api.str_new_utf8_len(&s_empty, "", 0);

    GDExtensionPropertyInfo ret_info{};
    ret_info.type = ret_type;
    ret_info.name = &sn_empty;
    ret_info.class_name = &sn_empty;
    ret_info.hint = 0;
    ret_info.hint_string = &s_empty;
    ret_info.usage = 6;

    std::vector<GDStringName> arg_names;
    std::vector<GDExtensionPropertyInfo> arg_infos;
    std::vector<GDExtensionClassMethodArgumentMetadata> arg_meta;
    arg_names.reserve(args.size());
    arg_infos.reserve(args.size());
    arg_meta.reserve(args.size());

    for (const auto& a : args) {
        arg_names.push_back(make_sn(a.name));
    }
    for (size_t i = 0; i < args.size(); ++i) {
        const auto& a = *(args.begin() + i);
        GDExtensionPropertyInfo pi{};
        pi.type = a.type;
        pi.name = &arg_names[i];
        pi.class_name = &sn_empty;
        pi.hint = 0;
        pi.hint_string = &s_empty;
        pi.usage = 6;
        arg_infos.push_back(pi);
        arg_meta.push_back(GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE);
    }

    GDExtensionClassMethodInfo mi{};
    mi.name = &sn_method;
    mi.method_userdata = nullptr;
    mi.call_func = call_fn;
    mi.ptrcall_func = ptrcall_fn;
    mi.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    mi.has_return_value = 1;
    mi.return_value_info = &ret_info;
    mi.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
    mi.argument_count = static_cast<uint32_t>(arg_infos.size());
    mi.arguments_info = arg_infos.empty() ? nullptr : arg_infos.data();
    mi.arguments_metadata = arg_meta.empty() ? nullptr : arg_meta.data();
    mi.default_argument_count = 0;
    mi.default_arguments = nullptr;

    g_api.register_method(g_api.library, cls_name, &mi);

    for (auto& sn : arg_names) {
        destroy_sn(sn);
    }
    g_api.str_dtor(&s_empty);
    destroy_sn(sn_empty);
    destroy_sn(sn_method);
}

void init_peer_keys() {
    if (g_keys.initialized) return;
    g_keys.asn = make_str_variant("asn");
    g_keys.router_id = make_str_variant("router_id");
    g_keys.active = make_str_variant("active");
    g_keys.uptime_sec = make_str_variant("uptime_sec");
    g_keys.rssi_dbm = make_str_variant("rssi_dbm");
    g_keys.cpu_load = make_str_variant("cpu_load");
    g_keys.tags = make_str_variant("tags");
    g_keys.prefixes = make_str_variant("prefixes");
    g_keys.location = make_str_variant("location");
    g_keys.neighbors = make_str_variant("neighbors");
    g_keys.sequence = make_str_variant("sequence");
    g_keys.region = make_str_variant("region");
    g_keys.datacenter = make_str_variant("datacenter");
    g_keys.city = make_str_variant("city");
    g_keys.rack = make_str_variant("rack");
    g_keys.latitude = make_str_variant("latitude");
    g_keys.longitude = make_str_variant("longitude");
    g_keys.peer_asn = make_str_variant("peer_asn");
    g_keys.router = make_str_variant("router");
    g_keys.latency_us = make_str_variant("latency_us");
    g_keys.established = make_str_variant("established");
    g_keys.initialized = true;
}

void destroy_peer_keys() {
    if (!g_keys.initialized) return;
    GDVariant* all[] = {
        &g_keys.asn,       &g_keys.router_id,  &g_keys.active,     &g_keys.uptime_sec,
        &g_keys.rssi_dbm,  &g_keys.cpu_load,   &g_keys.tags,       &g_keys.prefixes,
        &g_keys.location,  &g_keys.neighbors,  &g_keys.sequence,   &g_keys.region,
        &g_keys.datacenter,&g_keys.city,       &g_keys.rack,       &g_keys.latitude,
        &g_keys.longitude, &g_keys.peer_asn,   &g_keys.router,     &g_keys.latency_us,
        &g_keys.established,
    };
    for (GDVariant* v : all) {
        g_api.var_destroy(v);
    }
    g_keys.initialized = false;
}

void free_noop(void*, GDExtensionClassInstancePtr) {}

void initialize_omnibuf_module(void*, GDExtensionInitializationLevel p_level) {
    if (p_level != GDEXTENSION_INITIALIZATION_SCENE) {
        return;
    }

    init_peer_keys();

    GDStringName sn_cls = make_sn("OmniBufNative");
    GDStringName sn_parent = make_sn("Object");
    GDString s_empty_icon{};
    g_api.str_new_utf8_len(&s_empty_icon, "", 0);

    GDExtensionClassCreationInfo4 info{};
    info.is_virtual = 0;
    info.is_abstract = 1;
    info.is_exposed = 1;
    info.is_runtime = 0;
    info.icon_path = &s_empty_icon;
    info.free_instance_func = free_noop;

    g_api.register_class4(g_api.library, &sn_cls, &sn_parent, &info);
    g_api.str_dtor(&s_empty_icon);

    register_static_method(&sn_cls, "encode_peer_update", call_encode_peer_update,
                           ptrcall_encode_peer_update, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
                           {{"peer", GDEXTENSION_VARIANT_TYPE_DICTIONARY}});

    register_static_method(&sn_cls, "decode_peer_update", call_decode_peer_update,
                           ptrcall_decode_peer_update, GDEXTENSION_VARIANT_TYPE_DICTIONARY,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});

    register_static_method(&sn_cls, "encode_dict", call_encode_dict, ptrcall_encode_dict,
                           GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
                           {{"dict", GDEXTENSION_VARIANT_TYPE_DICTIONARY}});

    register_static_method(&sn_cls, "decode_dict", call_decode_dict, ptrcall_decode_dict,
                           GDEXTENSION_VARIANT_TYPE_DICTIONARY,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});

    register_static_method(&sn_cls, "opaque_get_nested_string", call_opaque_get_nested_string,
                           ptrcall_opaque_get_nested_string, GDEXTENSION_VARIANT_TYPE_STRING,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
                            {"submsg_field", GDEXTENSION_VARIANT_TYPE_INT},
                            {"inner_field", GDEXTENSION_VARIANT_TYPE_INT}});

    register_static_method(&sn_cls, "opaque_get_uint", call_opaque_get_uint,
                           ptrcall_opaque_get_uint, GDEXTENSION_VARIANT_TYPE_INT,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
                            {"field_number", GDEXTENSION_VARIANT_TYPE_INT}});

    register_static_method(&sn_cls, "opaque_splice_uint", call_opaque_splice_uint,
                           ptrcall_opaque_splice_uint, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
                            {"field_number", GDEXTENSION_VARIANT_TYPE_INT},
                            {"value", GDEXTENSION_VARIANT_TYPE_INT}});

    register_static_method(&sn_cls, "opaque_splice_field", call_opaque_splice_field,
                           ptrcall_opaque_splice_field, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
                            {"field_number", GDEXTENSION_VARIANT_TYPE_INT},
                            {"encoded_field", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});

    register_static_method(&sn_cls, "opaque_grow_nested_string", call_opaque_grow_nested_string,
                           ptrcall_opaque_grow_nested_string,
                           GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
                            {"submsg_field", GDEXTENSION_VARIANT_TYPE_INT},
                            {"inner_field", GDEXTENSION_VARIANT_TYPE_INT},
                            {"value", GDEXTENSION_VARIANT_TYPE_STRING}});

    register_static_method(&sn_cls, "decode_blind_json", call_decode_blind_json,
                           ptrcall_decode_blind_json, GDEXTENSION_VARIANT_TYPE_STRING,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});

    register_static_method(&sn_cls, "validate", call_validate, ptrcall_validate,
                           GDEXTENSION_VARIANT_TYPE_BOOL,
                           {{"packet", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});

    destroy_sn(sn_parent);
    destroy_sn(sn_cls);
}

void deinitialize_omnibuf_module(void*, GDExtensionInitializationLevel p_level) {
    if (p_level != GDEXTENSION_INITIALIZATION_SCENE) {
        return;
    }
    GDStringName sn_cls = make_sn("OmniBufNative");
    g_api.unregister_class(g_api.library, &sn_cls);
    destroy_sn(sn_cls);
    destroy_peer_keys();
}

}  // namespace

extern "C" {

#if defined(_WIN32)
#define OMNIBUF_GDEXT_EXPORT __declspec(dllexport)
#else
#define OMNIBUF_GDEXT_EXPORT __attribute__((visibility("default")))
#endif

OMNIBUF_GDEXT_EXPORT GDExtensionBool omnibuf_gdextension_init(
    GDExtensionInterfaceGetProcAddress p_get_proc_address,
    GDExtensionClassLibraryPtr p_library,
    GDExtensionInitialization* r_initialization) {
    if (p_get_proc_address == nullptr || r_initialization == nullptr) {
        return 0;
    }
    g_api.library = p_library;

    g_api.register_class4 = load_proc<GDExtensionInterfaceClassdbRegisterExtensionClass4>(
        p_get_proc_address, "classdb_register_extension_class4");
    g_api.register_method = load_proc<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(
        p_get_proc_address, "classdb_register_extension_class_method");
    g_api.unregister_class = load_proc<GDExtensionInterfaceClassdbUnregisterExtensionClass>(
        p_get_proc_address, "classdb_unregister_extension_class");

    g_api.sn_new_latin1 = load_proc<GDExtensionInterfaceStringNameNewWithLatin1Chars>(
        p_get_proc_address, "string_name_new_with_latin1_chars");
    g_api.str_new_latin1_len = load_proc<GDExtensionInterfaceStringNewWithLatin1CharsAndLen>(
        p_get_proc_address, "string_new_with_latin1_chars_and_len");
    g_api.str_new_utf8_len = load_proc<GDExtensionInterfaceStringNewWithUtf8CharsAndLen>(
        p_get_proc_address, "string_new_with_utf8_chars_and_len");
    g_api.str_to_utf8 = load_proc<GDExtensionInterfaceStringToUtf8Chars>(
        p_get_proc_address, "string_to_utf8_chars");
    g_api.str_index_const = load_proc<GDExtensionInterfaceStringOperatorIndexConst>(
        p_get_proc_address, "string_operator_index_const");

    g_api.var_new_nil = load_proc<GDExtensionInterfaceVariantNewNil>(
        p_get_proc_address, "variant_new_nil");
    g_api.var_new_copy = load_proc<GDExtensionInterfaceVariantNewCopy>(
        p_get_proc_address, "variant_new_copy");
    g_api.var_destroy = load_proc<GDExtensionInterfaceVariantDestroy>(
        p_get_proc_address, "variant_destroy");
    g_api.var_get_type = load_proc<GDExtensionInterfaceVariantGetType>(
        p_get_proc_address, "variant_get_type");

    g_api.get_var_from_type = load_proc<GDExtensionInterfaceGetVariantFromTypeConstructor>(
        p_get_proc_address, "get_variant_from_type_constructor");
    g_api.get_var_to_type = load_proc<GDExtensionInterfaceGetVariantToTypeConstructor>(
        p_get_proc_address, "get_variant_to_type_constructor");

    auto get_internal = load_proc<GDExtensionInterfaceGetVariantGetInternalPtrFunc>(
        p_get_proc_address, "variant_get_ptr_internal_getter");
    auto get_ctor = load_proc<GDExtensionInterfaceVariantGetPtrConstructor>(
        p_get_proc_address, "variant_get_ptr_constructor");
    auto get_dtor = load_proc<GDExtensionInterfaceVariantGetPtrDestructor>(
        p_get_proc_address, "variant_get_ptr_destructor");
    auto get_builtin = load_proc<GDExtensionInterfaceVariantGetPtrBuiltinMethod>(
        p_get_proc_address, "variant_get_ptr_builtin_method");

    if (get_internal == nullptr || get_ctor == nullptr || get_dtor == nullptr ||
        get_builtin == nullptr || g_api.get_var_from_type == nullptr ||
        g_api.get_var_to_type == nullptr) {
        return 0;
    }

    g_api.var_from_bool = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
    g_api.var_from_int = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_INT);
    g_api.var_from_float = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    g_api.var_from_str = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_STRING);
    g_api.var_from_pba = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    g_api.var_from_arr = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_ARRAY);
    g_api.var_from_dict = g_api.get_var_from_type(GDEXTENSION_VARIANT_TYPE_DICTIONARY);

    g_api.var_to_bool = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_BOOL);
    g_api.var_to_int = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_INT);
    g_api.var_to_float = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    g_api.var_to_str = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_STRING);
    g_api.var_to_pba = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    g_api.var_to_arr = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_ARRAY);
    g_api.var_to_dict = g_api.get_var_to_type(GDEXTENSION_VARIANT_TYPE_DICTIONARY);

    g_api.var_int_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_INT);
    g_api.var_float_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_FLOAT);
    g_api.var_bool_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_BOOL);
    g_api.var_str_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_STRING);
    g_api.var_pba_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    g_api.var_arr_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_ARRAY);
    g_api.var_dict_ptr = get_internal(GDEXTENSION_VARIANT_TYPE_DICTIONARY);

    g_api.str_ctor = get_ctor(GDEXTENSION_VARIANT_TYPE_STRING, 0);
    g_api.pba_ctor = get_ctor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);
    g_api.arr_ctor = get_ctor(GDEXTENSION_VARIANT_TYPE_ARRAY, 0);
    g_api.dict_ctor = get_ctor(GDEXTENSION_VARIANT_TYPE_DICTIONARY, 0);

    g_api.sn_dtor = get_dtor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    g_api.str_dtor = get_dtor(GDEXTENSION_VARIANT_TYPE_STRING);
    g_api.pba_dtor = get_dtor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    g_api.arr_dtor = get_dtor(GDEXTENSION_VARIANT_TYPE_ARRAY);
    g_api.dict_dtor = get_dtor(GDEXTENSION_VARIANT_TYPE_DICTIONARY);

    GDStringName sn_length = make_sn("length");
    GDStringName sn_size = make_sn("size");
    GDStringName sn_resize = make_sn("resize");
    GDStringName sn_clear = make_sn("clear");
    GDStringName sn_keys = make_sn("keys");

    g_api.str_length = get_builtin(GDEXTENSION_VARIANT_TYPE_STRING, &sn_length, kHashSize);
    g_api.pba_size = get_builtin(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, &sn_size, kHashSize);
    g_api.pba_resize =
        get_builtin(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, &sn_resize, kHashResize);
    g_api.arr_size = get_builtin(GDEXTENSION_VARIANT_TYPE_ARRAY, &sn_size, kHashSize);
    g_api.arr_resize = get_builtin(GDEXTENSION_VARIANT_TYPE_ARRAY, &sn_resize, kHashResize);
    g_api.dict_size = get_builtin(GDEXTENSION_VARIANT_TYPE_DICTIONARY, &sn_size, kHashSize);
    g_api.dict_clear = get_builtin(GDEXTENSION_VARIANT_TYPE_DICTIONARY, &sn_clear, kHashClear);
    g_api.dict_keys = get_builtin(GDEXTENSION_VARIANT_TYPE_DICTIONARY, &sn_keys, kHashDictKeys);

    destroy_sn(sn_keys);
    destroy_sn(sn_clear);
    destroy_sn(sn_resize);
    destroy_sn(sn_size);
    destroy_sn(sn_length);

    g_api.pba_index = load_proc<GDExtensionInterfacePackedByteArrayOperatorIndex>(
        p_get_proc_address, "packed_byte_array_operator_index");
    g_api.pba_index_const = load_proc<GDExtensionInterfacePackedByteArrayOperatorIndexConst>(
        p_get_proc_address, "packed_byte_array_operator_index_const");
    g_api.arr_index = load_proc<GDExtensionInterfaceArrayOperatorIndex>(
        p_get_proc_address, "array_operator_index");
    g_api.arr_index_const = load_proc<GDExtensionInterfaceArrayOperatorIndexConst>(
        p_get_proc_address, "array_operator_index_const");
    g_api.dict_index = load_proc<GDExtensionInterfaceDictionaryOperatorIndex>(
        p_get_proc_address, "dictionary_operator_index");
    g_api.dict_index_const = load_proc<GDExtensionInterfaceDictionaryOperatorIndexConst>(
        p_get_proc_address, "dictionary_operator_index_const");

    r_initialization->initialize = initialize_omnibuf_module;
    r_initialization->deinitialize = deinitialize_omnibuf_module;
    r_initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;

    return 1;
}

}  // extern "C"
