/**
 * LoTW TQ8 签名 NAPI 模块（无 OpenSSL 依赖版）
 *
 * 架构：
 *   - 手写实现（可离线验证，遵循 RFC 标准）：
 *       SHA-1 / SHA-256（FIPS 180-4）
 *       HMAC-SHA1 / HMAC-SHA256（RFC 2104）
 *       PBKDF2（RFC 8018）
 *       PKCS12 KDF（RFC 7292 App B.2，BMP 密码 + ID 字节）
 *       RC2-CBC 解密（RFC 2268，含 RC2-40 有效密钥折叠）
 *       DER/BER 解析、PKCS12(P12)/X509/PKCS8 结构解析
 *   - 系统库 libohcrypto（CryptoArchitectureKit）：
 *       3DES192|CBC|PKCS5、AES128/192/256|CBC|PKCS7 解密（PBES1/PBES2 bag 解密）
 *       RSA|PKCS1|SHA1 签名（TQ8 QSO 签名）
 *   - zlib：gzip 压缩
 *
 * 支持的 P12 加密方案：
 *   PBES1: pbeWithSHAAnd3-KeyTripleDES-CBC（密钥包）
 *          pbeWithSHAAnd40BitRC2-CBC（证书包，TQSL/旧 OpenSSL -legacy 默认）
 *          pbeWithSHAAnd128BitRC2-CBC、2-Key 3DES
 *   PBES2: PBKDF2(hmacWithSHA1/SHA256) + 3DES/AES128/AES192/AES256-CBC（新 OpenSSL 默认）
 *
 * NAPI 接口：
 *   lotwGetCertInfo(p12Base64, password) → JSON {valid, callsign, validFrom, validTo} 或 {valid:false, error}
 *   lotwSignTq8(p12Base64, password, stationJson, qsosJson) → base64 gzip TQ8（失败返回空串）
 */
#include "napi/native_api.h"
#include "CryptoArchitectureKit/crypto_common.h"
#include "CryptoArchitectureKit/crypto_sym_key.h"
#include "CryptoArchitectureKit/crypto_sym_cipher.h"
#include "CryptoArchitectureKit/crypto_asym_key.h"
#include "CryptoArchitectureKit/crypto_signature.h"
#include <zlib.h>
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <string>
#include <vector>

namespace {

// ==================== Base64 ====================

static const char kB64Alphabet[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static std::string base64Encode(const uint8_t* data, size_t len) {
    std::string out;
    out.reserve((len + 2) / 3 * 4);
    size_t i = 0;
    for (; i + 3 <= len; i += 3) {
        uint32_t n = (uint32_t(data[i]) << 16) | (uint32_t(data[i + 1]) << 8) | data[i + 2];
        out += kB64Alphabet[(n >> 18) & 63];
        out += kB64Alphabet[(n >> 12) & 63];
        out += kB64Alphabet[(n >> 6) & 63];
        out += kB64Alphabet[n & 63];
    }
    if (len - i == 1) {
        uint32_t n = uint32_t(data[i]) << 16;
        out += kB64Alphabet[(n >> 18) & 63];
        out += kB64Alphabet[(n >> 12) & 63];
        out += "==";
    } else if (len - i == 2) {
        uint32_t n = (uint32_t(data[i]) << 16) | (uint32_t(data[i + 1]) << 8);
        out += kB64Alphabet[(n >> 18) & 63];
        out += kB64Alphabet[(n >> 12) & 63];
        out += kB64Alphabet[(n >> 6) & 63];
        out += '=';
    }
    return out;
}

static int b64Value(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static std::vector<uint8_t> base64Decode(const std::string& in) {
    std::vector<uint8_t> out;
    out.reserve(in.size() / 4 * 3);
    uint32_t acc = 0;
    int nbits = 0;
    bool done = false;
    for (size_t i = 0; i < in.size(); i++) {
        char c = in[i];
        if (c == '\n' || c == '\r' || c == ' ' || c == '\t') continue;
        if (done) return {};
        if (c == '=') {
            done = true;
            continue;
        }
        int v = b64Value(c);
        if (v < 0) return {};
        acc = (acc << 6) | uint32_t(v);
        nbits += 6;
        if (nbits >= 8) {
            nbits -= 8;
            out.push_back(uint8_t((acc >> nbits) & 0xff));
        }
    }
    return out;
}

static std::string wrapBase64(const std::string& b64, int lineLen = 64) {
    std::string result;
    for (size_t i = 0; i < b64.length(); i += lineLen) {
        result += b64.substr(i, lineLen);
        result += "\n";
    }
    return result;
}

// ==================== SHA-1 / SHA-256 ====================

struct Sha1Ctx {
    uint32_t h[5];
    uint64_t total;
    uint8_t buf[64];
    size_t bufLen;
};

static void sha1Init(Sha1Ctx* c) {
    c->h[0] = 0x67452301; c->h[1] = 0xEFCDAB89; c->h[2] = 0x98BADCFE;
    c->h[3] = 0x10325476; c->h[4] = 0xC3D2E1F0;
    c->total = 0;
    c->bufLen = 0;
}

static void sha1Compress(uint32_t h[5], const uint8_t block[64]) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = (uint32_t(block[i * 4]) << 24) | (uint32_t(block[i * 4 + 1]) << 16) |
               (uint32_t(block[i * 4 + 2]) << 8) | block[i * 4 + 3];
    }
    for (int i = 16; i < 80; i++) {
        uint32_t x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16];
        w[i] = (x << 1) | (x >> 31);
    }
    uint32_t a = h[0], b = h[1], cc = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20) { f = (b & cc) | ((~b) & d); k = 0x5A827999; }
        else if (i < 40) { f = b ^ cc ^ d; k = 0x6ED9EBA1; }
        else if (i < 60) { f = (b & cc) | (b & d) | (cc & d); k = 0x8F1BBCDC; }
        else { f = b ^ cc ^ d; k = 0xCA62C1D6; }
        uint32_t t = ((a << 5) | (a >> 27)) + f + e + k + w[i];
        e = d; d = cc; cc = (b << 30) | (b >> 2); b = a; a = t;
    }
    h[0] += a; h[1] += b; h[2] += cc; h[3] += d; h[4] += e;
}

static void sha1Update(Sha1Ctx* c, const uint8_t* data, size_t len) {
    c->total += len;
    if (c->bufLen > 0) {
        size_t take = 64 - c->bufLen;
        if (take > len) take = len;
        memcpy(c->buf + c->bufLen, data, take);
        c->bufLen += take;
        data += take;
        len -= take;
        if (c->bufLen == 64) {
            sha1Compress(c->h, c->buf);
            c->bufLen = 0;
        }
    }
    while (len >= 64) {
        sha1Compress(c->h, data);
        data += 64;
        len -= 64;
    }
    if (len > 0) {
        memcpy(c->buf, data, len);
        c->bufLen = len;
    }
}

static void sha1Final(Sha1Ctx* c, uint8_t out[20]) {
    uint64_t bits = c->total * 8;
    uint8_t pad = 0x80;
    sha1Update(c, &pad, 1);
    pad = 0;
    while (c->bufLen != 56) sha1Update(c, &pad, 1);
    uint8_t lenBytes[8];
    for (int i = 0; i < 8; i++) lenBytes[i] = uint8_t(bits >> (56 - i * 8));
    sha1Update(c, lenBytes, 8);
    for (int i = 0; i < 5; i++) {
        out[i * 4] = uint8_t(c->h[i] >> 24);
        out[i * 4 + 1] = uint8_t(c->h[i] >> 16);
        out[i * 4 + 2] = uint8_t(c->h[i] >> 8);
        out[i * 4 + 3] = uint8_t(c->h[i]);
    }
}

struct Sha256Ctx {
    uint32_t h[8];
    uint64_t total;
    uint8_t buf[64];
    size_t bufLen;
};

static const uint32_t kSha256K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

static void sha256Init(Sha256Ctx* c) {
    c->h[0] = 0x6a09e667; c->h[1] = 0xbb67ae85; c->h[2] = 0x3c6ef372; c->h[3] = 0xa54ff53a;
    c->h[4] = 0x510e527f; c->h[5] = 0x9b05688c; c->h[6] = 0x1f83d9ab; c->h[7] = 0x5be0cd19;
    c->total = 0;
    c->bufLen = 0;
}

static void sha256Compress(uint32_t h[8], const uint8_t block[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = (uint32_t(block[i * 4]) << 24) | (uint32_t(block[i * 4 + 1]) << 16) |
               (uint32_t(block[i * 4 + 2]) << 8) | block[i * 4 + 3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ((w[i - 15] >> 7) | (w[i - 15] << 25)) ^ ((w[i - 15] >> 18) | (w[i - 15] << 14)) ^ (w[i - 15] >> 3);
        uint32_t s1 = ((w[i - 2] >> 17) | (w[i - 2] << 15)) ^ ((w[i - 2] >> 19) | (w[i - 2] << 13)) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], cc = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = ((e >> 6) | (e << 26)) ^ ((e >> 11) | (e << 21)) ^ ((e >> 25) | (e << 7));
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = hh + S1 + ch + kSha256K[i] + w[i];
        uint32_t S0 = ((a >> 2) | (a << 30)) ^ ((a >> 13) | (a << 19)) ^ ((a >> 22) | (a << 10));
        uint32_t maj = (a & b) ^ (a & cc) ^ (b & cc);
        uint32_t t2 = S0 + maj;
        hh = g; g = f; f = e; e = d + t1; d = cc; cc = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += cc; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
}

static void sha256Update(Sha256Ctx* c, const uint8_t* data, size_t len) {
    c->total += len;
    if (c->bufLen > 0) {
        size_t take = 64 - c->bufLen;
        if (take > len) take = len;
        memcpy(c->buf + c->bufLen, data, take);
        c->bufLen += take;
        data += take;
        len -= take;
        if (c->bufLen == 64) {
            sha256Compress(c->h, c->buf);
            c->bufLen = 0;
        }
    }
    while (len >= 64) {
        sha256Compress(c->h, data);
        data += 64;
        len -= 64;
    }
    if (len > 0) {
        memcpy(c->buf, data, len);
        c->bufLen = len;
    }
}

static void sha256Final(Sha256Ctx* c, uint8_t out[32]) {
    uint64_t bits = c->total * 8;
    uint8_t pad = 0x80;
    sha256Update(c, &pad, 1);
    pad = 0;
    while (c->bufLen != 56) sha256Update(c, &pad, 1);
    uint8_t lenBytes[8];
    for (int i = 0; i < 8; i++) lenBytes[i] = uint8_t(bits >> (56 - i * 8));
    sha256Update(c, lenBytes, 8);
    for (int i = 0; i < 8; i++) {
        out[i * 4] = uint8_t(c->h[i] >> 24);
        out[i * 4 + 1] = uint8_t(c->h[i] >> 16);
        out[i * 4 + 2] = uint8_t(c->h[i] >> 8);
        out[i * 4 + 3] = uint8_t(c->h[i]);
    }
}

// ==================== HMAC & PBKDF2 ====================

static void hmacSha1(const uint8_t* key, size_t keyLen, const uint8_t* data, size_t dataLen, uint8_t out[20]) {
    uint8_t k[64];
    memset(k, 0, sizeof(k));
    if (keyLen > 64) {
        Sha1Ctx c;
        sha1Init(&c);
        sha1Update(&c, key, keyLen);
        sha1Final(&c, k);
    } else {
        memcpy(k, key, keyLen);
    }
    uint8_t kop[64], kip[64];
    for (int i = 0; i < 64; i++) {
        kip[i] = k[i] ^ 0x36;
        kop[i] = k[i] ^ 0x5c;
    }
    Sha1Ctx c;
    sha1Init(&c);
    sha1Update(&c, kip, 64);
    sha1Update(&c, data, dataLen);
    uint8_t inner[20];
    sha1Final(&c, inner);
    sha1Init(&c);
    sha1Update(&c, kop, 64);
    sha1Update(&c, inner, 20);
    sha1Final(&c, out);
}

static void hmacSha256(const uint8_t* key, size_t keyLen, const uint8_t* data, size_t dataLen, uint8_t out[32]) {
    uint8_t k[64];
    memset(k, 0, sizeof(k));
    if (keyLen > 64) {
        Sha256Ctx c;
        sha256Init(&c);
        sha256Update(&c, key, keyLen);
        sha256Final(&c, k);
    } else {
        memcpy(k, key, keyLen);
    }
    uint8_t kop[64], kip[64];
    for (int i = 0; i < 64; i++) {
        kip[i] = k[i] ^ 0x36;
        kop[i] = k[i] ^ 0x5c;
    }
    Sha256Ctx c;
    sha256Init(&c);
    sha256Update(&c, kip, 64);
    sha256Update(&c, data, dataLen);
    uint8_t inner[32];
    sha256Final(&c, inner);
    sha256Init(&c);
    sha256Update(&c, kop, 64);
    sha256Update(&c, inner, 32);
    sha256Final(&c, out);
}

static void pbkdf2HmacSha1(const uint8_t* pwd, size_t pwdLen, const uint8_t* salt, size_t saltLen,
                           uint32_t iterations, uint8_t* out, size_t outLen) {
    uint32_t blocks = uint32_t((outLen + 19) / 20);
    std::vector<uint8_t> msg(saltLen + 4);
    if (saltLen > 0) memcpy(msg.data(), salt, saltLen);
    for (uint32_t b = 1; b <= blocks; b++) {
        msg[saltLen] = uint8_t(b >> 24);
        msg[saltLen + 1] = uint8_t(b >> 16);
        msg[saltLen + 2] = uint8_t(b >> 8);
        msg[saltLen + 3] = uint8_t(b);
        uint8_t u[20], t[20];
        hmacSha1(pwd, pwdLen, msg.data(), msg.size(), u);
        memcpy(t, u, 20);
        for (uint32_t i = 1; i < iterations; i++) {
            hmacSha1(pwd, pwdLen, u, 20, u);
            for (int j = 0; j < 20; j++) t[j] ^= u[j];
        }
        size_t off = size_t(b - 1) * 20;
        size_t n = std::min(size_t(20), outLen - off);
        memcpy(out + off, t, n);
    }
}

static void pbkdf2HmacSha256(const uint8_t* pwd, size_t pwdLen, const uint8_t* salt, size_t saltLen,
                             uint32_t iterations, uint8_t* out, size_t outLen) {
    uint32_t blocks = uint32_t((outLen + 31) / 32);
    std::vector<uint8_t> msg(saltLen + 4);
    if (saltLen > 0) memcpy(msg.data(), salt, saltLen);
    for (uint32_t b = 1; b <= blocks; b++) {
        msg[saltLen] = uint8_t(b >> 24);
        msg[saltLen + 1] = uint8_t(b >> 16);
        msg[saltLen + 2] = uint8_t(b >> 8);
        msg[saltLen + 3] = uint8_t(b);
        uint8_t u[32], t[32];
        hmacSha256(pwd, pwdLen, msg.data(), msg.size(), u);
        memcpy(t, u, 32);
        for (uint32_t i = 1; i < iterations; i++) {
            hmacSha256(pwd, pwdLen, u, 32, u);
            for (int j = 0; j < 32; j++) t[j] ^= u[j];
        }
        size_t off = size_t(b - 1) * 32;
        size_t n = std::min(size_t(32), outLen - off);
        memcpy(out + off, t, n);
    }
}

// ==================== PKCS12 KDF（RFC 7292 B.2，SHA-1） ====================

// PKCS#12 密码格式：BMPString（UTF-16BE）+ 两个 0x00 结尾字节
static std::vector<uint8_t> toBmpPassword(const std::string& utf8) {
    std::vector<uint8_t> out;
    size_t i = 0;
    while (i < utf8.size()) {
        uint8_t c = uint8_t(utf8[i]);
        uint32_t cp = 0;
        if (c < 0x80) {
            cp = c;
            i += 1;
        } else if ((c & 0xE0) == 0xC0 && i + 1 < utf8.size()) {
            cp = (uint32_t(c & 0x1F) << 6) | (uint8_t(utf8[i + 1]) & 0x3F);
            i += 2;
        } else if ((c & 0xF0) == 0xE0 && i + 2 < utf8.size()) {
            cp = (uint32_t(c & 0x0F) << 12) | ((uint8_t(utf8[i + 1]) & 0x3F) << 6) | (uint8_t(utf8[i + 2]) & 0x3F);
            i += 3;
        } else if ((c & 0xF8) == 0xF0 && i + 3 < utf8.size()) {
            cp = (uint32_t(c & 0x07) << 18) | ((uint8_t(utf8[i + 1]) & 0x3F) << 12) |
                 ((uint8_t(utf8[i + 2]) & 0x3F) << 6) | (uint8_t(utf8[i + 3]) & 0x3F);
            i += 4;
            cp -= 0x10000;
            uint16_t hi = uint16_t(0xD800 + (cp >> 10));
            uint16_t lo = uint16_t(0xDC00 + (cp & 0x3FF));
            out.push_back(uint8_t(hi >> 8));
            out.push_back(uint8_t(hi & 0xff));
            out.push_back(uint8_t(lo >> 8));
            out.push_back(uint8_t(lo & 0xff));
            continue;
        } else {
            break;
        }
        uint16_t w = uint16_t(cp);
        out.push_back(uint8_t(w >> 8));
        out.push_back(uint8_t(w & 0xff));
    }
    out.push_back(0);
    out.push_back(0);
    return out;
}

static void pkcs12KdfSha1(const std::vector<uint8_t>& pwdBmp, const uint8_t* salt, size_t saltLen,
                          uint32_t iter, uint8_t id, size_t outLen, uint8_t* out) {
    const size_t u = 20;  // SHA-1 输出字节数
    const size_t v = 64;  // SHA-1 分组字节数
    uint8_t D[64];
    memset(D, id, v);
    size_t sLen = (saltLen == 0) ? 0 : ((saltLen + v - 1) / v) * v;
    size_t pLen = pwdBmp.empty() ? 0 : ((pwdBmp.size() + v - 1) / v) * v;
    std::vector<uint8_t> I(sLen + pLen);
    for (size_t i = 0; i < sLen; i++) I[i] = salt[i % saltLen];
    for (size_t i = 0; i < pLen; i++) I[sLen + i] = pwdBmp[i % pwdBmp.size()];
    uint8_t A[20], B[64];
    size_t produced = 0;
    while (produced < outLen) {
        // A = H^iter(D || I)
        Sha1Ctx ctx;
        sha1Init(&ctx);
        sha1Update(&ctx, D, v);
        sha1Update(&ctx, I.data(), I.size());
        sha1Final(&ctx, A);
        for (uint32_t r = 1; r < iter; r++) {
            sha1Init(&ctx);
            sha1Update(&ctx, A, u);
            sha1Final(&ctx, A);
        }
        // B = A 重复填充至 v 字节
        for (size_t j = 0; j < v; j++) B[j] = A[j % u];
        // I_j = (I_j + B + 1) mod 2^v：从最后一个字节向前进位（OpenSSL/mbedtls 一致的大端语义）
        for (size_t j = 0; j < I.size(); j += v) {
            uint16_t carry = 1;
            for (size_t k = v; k > 0;) {
                k--;
                carry += I[j + k] + B[k];
                I[j + k] = uint8_t(carry & 0xff);
                carry >>= 8;
            }
        }
        size_t n = std::min(u, outLen - produced);
        memcpy(out + produced, A, n);
        produced += n;
    }
}

// ==================== RC2（RFC 2268） ====================

static const uint8_t kRc2PiTable[256] = {
    0xd9, 0x78, 0xf9, 0xc4, 0x19, 0xdd, 0xb5, 0xed, 0x28, 0xe9, 0xfd, 0x79, 0x4a, 0xa0, 0xd8, 0x9d,
    0xc6, 0x7e, 0x37, 0x83, 0x2b, 0x76, 0x53, 0x8e, 0x62, 0x4c, 0x64, 0x88, 0x44, 0x8b, 0xfb, 0xa2,
    0x17, 0x9a, 0x59, 0xf5, 0x87, 0xb3, 0x4f, 0x13, 0x61, 0x45, 0x6d, 0x8d, 0x09, 0x81, 0x7d, 0x32,
    0xbd, 0x8f, 0x40, 0xeb, 0x86, 0xb7, 0x7b, 0x0b, 0xf0, 0x95, 0x21, 0x22, 0x5c, 0x6b, 0x4e, 0x82,
    0x54, 0xd6, 0x65, 0x93, 0xce, 0x60, 0xb2, 0x1c, 0x73, 0x56, 0xc0, 0x14, 0xa7, 0x8c, 0xf1, 0xdc,
    0x12, 0x75, 0xca, 0x1f, 0x3b, 0xbe, 0xe4, 0xd1, 0x42, 0x3d, 0xd4, 0x30, 0xa3, 0x3c, 0xb6, 0x26,
    0x6f, 0xbf, 0x0e, 0xda, 0x46, 0x69, 0x07, 0x57, 0x27, 0xf2, 0x1d, 0x9b, 0xbc, 0x94, 0x43, 0x03,
    0xf8, 0x11, 0xc7, 0xf6, 0x90, 0xef, 0x3e, 0xe7, 0x06, 0xc3, 0xd5, 0x2f, 0xc8, 0x66, 0x1e, 0xd7,
    0x08, 0xe8, 0xea, 0xde, 0x80, 0x52, 0xee, 0xf7, 0x84, 0xaa, 0x72, 0xac, 0x35, 0x4d, 0x6a, 0x2a,
    0x96, 0x1a, 0xd2, 0x71, 0x5a, 0x15, 0x49, 0x74, 0x4b, 0x9f, 0xd0, 0x5e, 0x04, 0x18, 0xa4, 0xec,
    0xc2, 0xe0, 0x41, 0x6e, 0x0f, 0x51, 0xcb, 0xcc, 0x24, 0x91, 0xaf, 0x50, 0xa1, 0xf4, 0x70, 0x39,
    0x99, 0x7c, 0x3a, 0x85, 0x23, 0xb8, 0xb4, 0x7a, 0xfc, 0x02, 0x36, 0x5b, 0x25, 0x55, 0x97, 0x31,
    0x2d, 0x5d, 0xfa, 0x98, 0xe3, 0x8a, 0x92, 0xae, 0x05, 0xdf, 0x29, 0x10, 0x67, 0x6c, 0xba, 0xc9,
    0xd3, 0x00, 0xe6, 0xcf, 0xe1, 0x9e, 0xa8, 0x2c, 0x63, 0x16, 0x01, 0x3f, 0x58, 0xe2, 0x89, 0xa9,
    0x0d, 0x38, 0x34, 0x1b, 0xab, 0x33, 0xff, 0xb0, 0xbb, 0x48, 0x0c, 0x5f, 0xb9, 0xb1, 0xcd, 0x2e,
    0xc5, 0xf3, 0xdb, 0x47, 0xe5, 0xa5, 0x9c, 0x77, 0x0a, 0xa6, 0x20, 0x68, 0xfe, 0x7f, 0xc1, 0xad
};

// RC2-CBCParameter 的 version→有效密钥位数转换表（RFC 2268 §6，Table[]，EKB 0..255 → version）
static const uint8_t kRc2VersionTable[256] = {
    0xbd, 0x56, 0xea, 0xf2, 0xa2, 0xf1, 0xac, 0x2a, 0xb0, 0x93, 0xd1, 0x9c, 0x1b, 0x33, 0xfd, 0xd0,
    0x30, 0x04, 0xb6, 0xdc, 0x7d, 0xdf, 0x32, 0x4b, 0xf7, 0xcb, 0x45, 0x9b, 0x31, 0xbb, 0x21, 0x5a,
    0x41, 0x9f, 0xe1, 0xd9, 0x4a, 0x4d, 0x9e, 0xda, 0xa0, 0x68, 0x2c, 0xc3, 0x27, 0x5f, 0x80, 0x36,
    0x3e, 0xee, 0xfb, 0x95, 0x1a, 0xfe, 0xce, 0xa8, 0x34, 0xa9, 0x13, 0xf0, 0xa6, 0x3f, 0xd8, 0x0c,
    0x78, 0x24, 0xaf, 0x23, 0x52, 0xc1, 0x67, 0x17, 0xf5, 0x66, 0x90, 0xe7, 0xe8, 0x07, 0xb8, 0x60,
    0x48, 0xe6, 0x1e, 0x53, 0xf3, 0x92, 0xa4, 0x72, 0x8c, 0x08, 0x15, 0x6e, 0x86, 0x00, 0x84, 0xfa,
    0xf4, 0x7f, 0x8a, 0x42, 0x19, 0xf6, 0xdb, 0xcd, 0x14, 0x8d, 0x50, 0x12, 0xba, 0x3c, 0x06, 0x4e,
    0xec, 0xb3, 0x35, 0x11, 0xa1, 0x88, 0x8e, 0x2b, 0x94, 0x99, 0xb7, 0x71, 0x74, 0xd3, 0xe4, 0xbf,
    0x3a, 0xde, 0x96, 0x0e, 0xbc, 0x0a, 0xed, 0x77, 0xfc, 0x37, 0x6b, 0x03, 0x79, 0x89, 0x62, 0xc6,
    0xd7, 0xc0, 0xd2, 0x7c, 0x6a, 0x8b, 0x22, 0xa3, 0x5b, 0x05, 0x5d, 0x02, 0x75, 0xd5, 0x61, 0xe3,
    0x18, 0x8f, 0x55, 0x51, 0xad, 0x1f, 0x0b, 0x5e, 0x85, 0xe5, 0xc2, 0x57, 0x63, 0xca, 0x3d, 0x6c,
    0xb4, 0xc5, 0xcc, 0x70, 0xb2, 0x91, 0x59, 0x0d, 0x47, 0x20, 0xc8, 0x4f, 0x58, 0xe0, 0x01, 0xe2,
    0x16, 0x38, 0xc4, 0x6f, 0x3b, 0x0f, 0x65, 0x46, 0xbe, 0x7e, 0x2d, 0x7b, 0x82, 0xf9, 0x40, 0xb5,
    0x1d, 0x73, 0xf8, 0xeb, 0x26, 0xc7, 0x87, 0x97, 0x25, 0x54, 0xb1, 0x28, 0xaa, 0x98, 0x9d, 0xa5,
    0x64, 0x6d, 0x7a, 0xd4, 0x10, 0x81, 0x44, 0xef, 0x49, 0xd6, 0xae, 0x2e, 0xdd, 0x76, 0x5c, 0x2f,
    0xa7, 0x1c, 0xc9, 0x09, 0x69, 0x9a, 0x83, 0xcf, 0x29, 0x39, 0xb9, 0xe9, 0x4c, 0xff, 0x43, 0xab
};

static unsigned rc2VersionToEffBits(const uint8_t* ver, size_t len) {
    if (len == 0 || len > 4) return 0;
    uint32_t version = 0;
    for (size_t i = 0; i < len; i++) version = (version << 8) | ver[i];
    if (version >= 256 && version <= 1024) return version;
    if (version <= 255) {
        for (unsigned ekb = 0; ekb <= 255; ekb++) {
            if (kRc2VersionTable[ekb] == version) return ekb;
        }
    }
    return 0;
}

// RC2 密钥扩展（RFC 2268 §1）：含有效位数折叠步骤
static void rc2ExpandKey(const uint8_t* key, size_t keyLen, unsigned effBits, uint16_t K[64]) {
    unsigned t8 = (effBits + 7) / 8;
    unsigned tm = (effBits >= 8 * t8) ? 255 : (255u % (1u << (8 + effBits - 8 * t8)));
    uint8_t L[128] = {0};
    if (keyLen > 128) keyLen = 128;
    memcpy(L, key, keyLen);
    for (size_t i = keyLen; i < 128; i++) {
        L[i] = kRc2PiTable[uint8_t(L[i - 1] + L[i - keyLen])];
    }
    L[128 - t8] = kRc2PiTable[L[128 - t8] & uint8_t(tm)];
    for (int i = 127 - int(t8); i >= 0; i--) {
        L[i] = kRc2PiTable[uint8_t(L[i + 1] ^ L[i + t8])];
    }
    for (int i = 0; i < 64; i++) {
        K[i] = uint16_t(L[2 * i] | (L[2 * i + 1] << 8));
    }
}

static inline uint16_t ror16(uint16_t x, unsigned k) { return uint16_t((x >> k) | (x << (16 - k))); }

static const unsigned kRc2Shift[4] = {1, 2, 3, 5};

static void rc2DecryptBlock(const uint16_t K[64], const uint8_t in[8], uint8_t out[8]) {
    uint16_t R[4];
    R[0] = uint16_t(in[0] | (in[1] << 8));
    R[1] = uint16_t(in[2] | (in[3] << 8));
    R[2] = uint16_t(in[4] | (in[5] << 8));
    R[3] = uint16_t(in[6] | (in[7] << 8));
    int j = 63;
    auto rMixingRound = [&]() {
        for (int i = 3; i >= 0; i--) {
            R[i] = ror16(R[i], kRc2Shift[i]);
            uint16_t r1 = R[(i + 3) % 4], r2 = R[(i + 2) % 4], r3 = R[(i + 1) % 4];
            R[i] = uint16_t(R[i] - K[j] - (r1 & r2) - ((~r1) & r3));
            j--;
        }
    };
    auto rMashingRound = [&]() {
        for (int i = 3; i >= 0; i--) {
            uint16_t r1 = R[(i + 3) % 4];
            R[i] = uint16_t(R[i] - K[r1 & 63]);
        }
    };
    for (int r = 0; r < 5; r++) rMixingRound();
    rMashingRound();
    for (int r = 0; r < 6; r++) rMixingRound();
    rMashingRound();
    for (int r = 0; r < 5; r++) rMixingRound();
    out[0] = uint8_t(R[0]); out[1] = uint8_t(R[0] >> 8);
    out[2] = uint8_t(R[1]); out[3] = uint8_t(R[1] >> 8);
    out[4] = uint8_t(R[2]); out[5] = uint8_t(R[2] >> 8);
    out[6] = uint8_t(R[3]); out[7] = uint8_t(R[3] >> 8);
}

static bool rc2CbcDecrypt(const uint8_t* key, size_t keyLen, unsigned effBits,
                          const uint8_t* iv, const uint8_t* ct, size_t ctLen,
                          std::vector<uint8_t>& out) {
    if (ctLen == 0 || ctLen % 8 != 0) return false;
    uint16_t K[64];
    rc2ExpandKey(key, keyLen, effBits, K);
    out.resize(ctLen);
    uint8_t prev[8], dec[8];
    memcpy(prev, iv, 8);
    for (size_t off = 0; off < ctLen; off += 8) {
        rc2DecryptBlock(K, ct + off, dec);
        for (int i = 0; i < 8; i++) out[off + i] = uint8_t(dec[i] ^ prev[i]);
        memcpy(prev, ct + off, 8);
    }
    // 去除 PKCS#5/#7 填充
    uint8_t pad = out.back();
    if (pad < 1 || pad > 8) return false;
    for (size_t i = 0; i < pad; i++) {
        if (out[out.size() - 1 - i] != pad) return false;
    }
    out.resize(out.size() - pad);
    return true;
}

// ==================== ohcrypto 对称解密（3DES / AES） ====================

static bool ohcSymDecrypt(const char* keyGenAlgo, const char* cipherAlgo,
                          const uint8_t* key, size_t keyLen,
                          const uint8_t* iv, size_t ivLen,
                          const uint8_t* ct, size_t ctLen,
                          std::vector<uint8_t>& out) {
    OH_CryptoSymKeyGenerator* keyGen = nullptr;
    OH_CryptoSymKey* symKey = nullptr;
    OH_CryptoSymCipher* cipher = nullptr;
    OH_CryptoSymCipherParams* params = nullptr;
    bool ok = false;
    do {
        if (OH_CryptoSymKeyGenerator_Create(keyGenAlgo, &keyGen) != CRYPTO_SUCCESS) break;
        Crypto_DataBlob keyBlob = { const_cast<uint8_t*>(key), keyLen };
        if (OH_CryptoSymKeyGenerator_Convert(keyGen, &keyBlob, &symKey) != CRYPTO_SUCCESS) break;
        if (OH_CryptoSymCipher_Create(cipherAlgo, &cipher) != CRYPTO_SUCCESS) break;
        if (OH_CryptoSymCipherParams_Create(&params) != CRYPTO_SUCCESS) break;
        Crypto_DataBlob ivBlob = { const_cast<uint8_t*>(iv), ivLen };
        if (OH_CryptoSymCipherParams_SetParam(params, CRYPTO_IV_DATABLOB, &ivBlob) != CRYPTO_SUCCESS) break;
        if (OH_CryptoSymCipher_Init(cipher, CRYPTO_DECRYPT_MODE, symKey, params) != CRYPTO_SUCCESS) break;
        Crypto_DataBlob mid = { nullptr, 0 };
        Crypto_DataBlob fin = { nullptr, 0 };
        if (ctLen > 0) {
            Crypto_DataBlob in = { const_cast<uint8_t*>(ct), ctLen };
            if (OH_CryptoSymCipher_Update(cipher, &in, &mid) != CRYPTO_SUCCESS) break;
        }
        if (OH_CryptoSymCipher_Final(cipher, nullptr, &fin) != CRYPTO_SUCCESS) break;
        out.clear();
        if (mid.len > 0) out.insert(out.end(), mid.data, mid.data + mid.len);
        if (fin.len > 0) out.insert(out.end(), fin.data, fin.data + fin.len);
        if (mid.data != nullptr) OH_Crypto_FreeDataBlob(&mid);
        if (fin.data != nullptr) OH_Crypto_FreeDataBlob(&fin);
        ok = true;
    } while (false);
    if (params != nullptr) OH_CryptoSymCipherParams_Destroy(params);
    if (cipher != nullptr) OH_CryptoSymCipher_Destroy(cipher);
    if (symKey != nullptr) OH_CryptoSymKey_Destroy(symKey);
    if (keyGen != nullptr) OH_CryptoSymKeyGenerator_Destroy(keyGen);
    return ok;
}

// ==================== DER 解析（支持 BER 不定长） ====================

struct DerTLV {
    uint8_t tag;
    const uint8_t* val;
    size_t len;
    const uint8_t* next;
};

static bool derReadTlv(const uint8_t*& p, const uint8_t* end, DerTLV& t);

// 跳过一个完整 TLV（用于不定长构造体的子元素遍历）
static bool derSkipTlv(const uint8_t*& p, const uint8_t* end) {
    DerTLV t;
    return derReadTlv(p, end, t);
}

static bool derReadTlv(const uint8_t*& p, const uint8_t* end, DerTLV& t) {
    if (p == nullptr || end == nullptr || end - p < 2) return false;
    t.tag = p[0];
    size_t idx = 1;
    size_t len = p[idx];
    idx++;
    if (len == 0x80) {
        // BER 不定长：仅构造类型，子元素后跟 00 00 结束符
        if ((t.tag & 0x20) == 0) return false;
        const uint8_t* val = p + idx;
        const uint8_t* child = val;
        while (true) {
            if (end - child < 2) return false;
            if (child[0] == 0 && child[1] == 0) {
                t.val = val;
                t.len = size_t(child - val);
                t.next = child + 2;
                p = t.next;
                return true;
            }
            if (!derSkipTlv(child, end)) return false;
        }
    }
    if (len & 0x80) {
        size_t nBytes = len & 0x7f;
        if (nBytes == 0 || nBytes > 4) return false;
        if (size_t(end - p) < idx + nBytes) return false;
        len = 0;
        for (size_t i = 0; i < nBytes; i++) {
            len = (len << 8) | p[idx];
            idx++;
        }
    }
    if (len > size_t(end - (p + idx))) return false;
    t.val = p + idx;
    t.len = len;
    t.next = t.val + len;
    p = t.next;
    return true;
}

static bool derExpect(const uint8_t*& p, const uint8_t* end, uint8_t tag, DerTLV& t) {
    const uint8_t* q = p;
    if (!derReadTlv(q, end, t) || t.tag != tag) return false;
    p = q;
    return true;
}

static bool oidIs(const DerTLV& t, const uint8_t* oid, size_t oidLen) {
    return t.tag == 0x06 && t.len == oidLen && memcmp(t.val, oid, oidLen) == 0;
}

// ==================== OID 常量 ====================

const uint8_t OID_DATA[]            = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01};
const uint8_t OID_ENCRYPTED_DATA[]  = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x06};
const uint8_t OID_KEY_BAG[]         = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x01};
const uint8_t OID_SHROUDED_KEY_BAG[]= {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x02};
const uint8_t OID_CERT_BAG[]        = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x03};
const uint8_t OID_X509_CERT_TYPE[]  = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x16, 0x01};
const uint8_t OID_LOCAL_KEY_ID[]    = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x15};
const uint8_t OID_CN[]              = {0x55, 0x04, 0x03};
const uint8_t OID_RSA_ENC[]         = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01};
const uint8_t OID_PBE_SHA1_3DES[]   = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x01, 0x03};
const uint8_t OID_PBE_SHA1_3DES_2K[]= {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x01, 0x04};
const uint8_t OID_PBE_SHA1_RC2_128[]= {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x01, 0x05};
const uint8_t OID_PBE_SHA1_RC2_40[] = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x01, 0x06};
const uint8_t OID_PBES2[]           = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0D};
const uint8_t OID_PBKDF2[]          = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0C};
const uint8_t OID_HMAC_SHA1[]       = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x07};
const uint8_t OID_HMAC_SHA256[]     = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x09};
const uint8_t OID_DES_EDE3_CBC[]    = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x03, 0x07};
const uint8_t OID_RC2_CBC[]         = {0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x03, 0x02};
const uint8_t OID_AES128_CBC[]      = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x02};
const uint8_t OID_AES192_CBC[]      = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x16};
const uint8_t OID_AES256_CBC[]      = {0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x2A};

// ==================== AlgorithmIdentifier 解密 ====================

// 读取 PBES1 参数：SEQUENCE { salt OCTET STRING, iterations INTEGER }
static bool readPbes1Params(const uint8_t* p, const uint8_t* end,
                            const uint8_t*& salt, size_t& saltLen, uint32_t& iter) {
    DerTLV seq, saltTlv, iterTlv;
    if (!derExpect(p, end, 0x30, seq)) return false;
    const uint8_t* q = seq.val;
    if (!derExpect(q, seq.next, 0x04, saltTlv)) return false;
    if (!derExpect(q, seq.next, 0x02, iterTlv)) return false;
    salt = saltTlv.val;
    saltLen = saltTlv.len;
    iter = 0;
    for (size_t i = 0; i < iterTlv.len && i < 4; i++) {
        iter = (iter << 8) | iterTlv.val[i];
    }
    if (iter == 0) iter = 1;
    return true;
}

static bool readIvOctet(const uint8_t* p, const uint8_t* end, const uint8_t*& iv, size_t& ivLen) {
    DerTLV ivTlv;
    if (!derExpect(p, end, 0x04, ivTlv)) return false;
    iv = ivTlv.val;
    ivLen = ivTlv.len;
    return true;
}

/**
 * 解析 AlgorithmIdentifier 并解密密文。
 * algVal/algEnd 为 AlgorithmIdentifier SEQUENCE 的内容范围（不含外层 tag/len）。
 */
static bool p12DecryptAlg(const uint8_t* algVal, const uint8_t* algEnd,
                          const std::vector<uint8_t>& pwdBmp,
                          const uint8_t* ct, size_t ctLen,
                          std::vector<uint8_t>& plain, std::string& err) {
    const uint8_t* p = algVal;
    DerTLV oid;
    if (!derReadTlv(p, algEnd, oid) || oid.tag != 0x06) {
        err = "alg: no OID";
        return false;
    }
    const uint8_t* params = p;
    const uint8_t* paramsEnd = algEnd;

    // ---- PBES1：PKCS12 KDF（SHA-1）----
    if (oidIs(oid, OID_PBE_SHA1_3DES, sizeof(OID_PBE_SHA1_3DES)) ||
        oidIs(oid, OID_PBE_SHA1_3DES_2K, sizeof(OID_PBE_SHA1_3DES_2K))) {
        bool twoKey = oidIs(oid, OID_PBE_SHA1_3DES_2K, sizeof(OID_PBE_SHA1_3DES_2K));
        const uint8_t* salt = nullptr;
        size_t saltLen = 0;
        uint32_t iter = 0;
        if (!readPbes1Params(params, paramsEnd, salt, saltLen, iter)) {
            err = "3DES: bad params";
            return false;
        }
        uint8_t key[24], iv[8];
        pkcs12KdfSha1(pwdBmp, salt, saltLen, iter, 1, twoKey ? 16 : 24, key);
        pkcs12KdfSha1(pwdBmp, salt, saltLen, iter, 2, 8, iv);
        if (twoKey) {
            // 2-key 3DES：K1||K2||K1
            memcpy(key + 16, key, 8);
        }
        return ohcSymDecrypt("3DES192", "3DES192|CBC|PKCS5", key, 24, iv, 8, ct, ctLen, plain);
    }
    if (oidIs(oid, OID_PBE_SHA1_RC2_128, sizeof(OID_PBE_SHA1_RC2_128)) ||
        oidIs(oid, OID_PBE_SHA1_RC2_40, sizeof(OID_PBE_SHA1_RC2_40))) {
        bool is40 = oidIs(oid, OID_PBE_SHA1_RC2_40, sizeof(OID_PBE_SHA1_RC2_40));
        const uint8_t* salt = nullptr;
        size_t saltLen = 0;
        uint32_t iter = 0;
        if (!readPbes1Params(params, paramsEnd, salt, saltLen, iter)) {
            err = "RC2: bad params";
            return false;
        }
        uint8_t key[16], iv[8];
        size_t keyLen = is40 ? 5 : 16;
        unsigned effBits = is40 ? 40 : 128;
        pkcs12KdfSha1(pwdBmp, salt, saltLen, iter, 1, keyLen, key);
        pkcs12KdfSha1(pwdBmp, salt, saltLen, iter, 2, 8, iv);
        return rc2CbcDecrypt(key, keyLen, effBits, iv, ct, ctLen, plain);
    }

    // ---- PBES2：PBKDF2 + 对称加密 ----
    if (oidIs(oid, OID_PBES2, sizeof(OID_PBES2))) {
        DerTLV pbes2Seq;
        const uint8_t* q = params;
        if (!derExpect(q, paramsEnd, 0x30, pbes2Seq)) {
            err = "PBES2: bad params";
            return false;
        }
        const uint8_t* ip = pbes2Seq.val;
        DerTLV kdfAlg, encAlg;
        if (!derExpect(ip, pbes2Seq.next, 0x30, kdfAlg)) {
            err = "PBES2: no KDF alg";
            return false;
        }
        if (!derExpect(ip, pbes2Seq.next, 0x30, encAlg)) {
            err = "PBES2: no enc alg";
            return false;
        }
        // --- 解析 KDF（PBKDF2）---
        const uint8_t* kp = kdfAlg.val;
        DerTLV kdfOid;
        if (!derReadTlv(kp, kdfAlg.next, kdfOid) || !oidIs(kdfOid, OID_PBKDF2, sizeof(OID_PBKDF2))) {
            err = "PBES2: unsupported KDF";
            return false;
        }
        DerTLV kdfParams;
        if (!derExpect(kp, kdfAlg.next, 0x30, kdfParams)) {
            err = "PBES2: bad KDF params";
            return false;
        }
        const uint8_t* sp = kdfParams.val;
        DerTLV saltTlv, iterTlv, keyLenTlv, prfAlg;
        if (!derExpect(sp, kdfParams.next, 0x04, saltTlv)) {
            err = "PBES2: no salt";
            return false;
        }
        if (!derExpect(sp, kdfParams.next, 0x02, iterTlv)) {
            err = "PBES2: no iterations";
            return false;
        }
        uint32_t iter = 0;
        for (size_t i = 0; i < iterTlv.len && i < 4; i++) {
            iter = (iter << 8) | iterTlv.val[i];
        }
        if (iter == 0) iter = 1;
        size_t keyLen = 0;
        if (derExpect(sp, kdfParams.next, 0x02, keyLenTlv)) {
            for (size_t i = 0; i < keyLenTlv.len && i < 4; i++) {
                keyLen = (keyLen << 8) | keyLenTlv.val[i];
            }
        }
        bool useSha256 = false;
        if (derExpect(sp, kdfParams.next, 0x30, prfAlg)) {
            const uint8_t* pp = prfAlg.val;
            DerTLV prfOid;
            if (derReadTlv(pp, prfAlg.next, prfOid)) {
                if (oidIs(prfOid, OID_HMAC_SHA256, sizeof(OID_HMAC_SHA256))) {
                    useSha256 = true;
                } else if (!oidIs(prfOid, OID_HMAC_SHA1, sizeof(OID_HMAC_SHA1))) {
                    err = "PBES2: unsupported PRF";
                    return false;
                }
            }
        }
        // --- 解析加密方案 ---
        const uint8_t* ep = encAlg.val;
        DerTLV encOid;
        if (!derReadTlv(ep, encAlg.next, encOid) || encOid.tag != 0x06) {
            err = "PBES2: bad enc OID";
            return false;
        }
        const uint8_t* iv = nullptr;
        size_t ivLen = 0;
        const char* keyGenName = nullptr;
        const char* cipherName = nullptr;
        bool isRc2 = false;
        unsigned rc2EffBits = 0;
        if (oidIs(encOid, OID_DES_EDE3_CBC, sizeof(OID_DES_EDE3_CBC))) {
            keyGenName = "3DES192";
            cipherName = "3DES192|CBC|PKCS5";
            if (keyLen == 0) keyLen = 24;
            if (!readIvOctet(ep, encAlg.next, iv, ivLen)) {
                err = "PBES2: no 3DES IV";
                return false;
            }
        } else if (oidIs(encOid, OID_AES128_CBC, sizeof(OID_AES128_CBC)) ||
                   oidIs(encOid, OID_AES192_CBC, sizeof(OID_AES192_CBC)) ||
                   oidIs(encOid, OID_AES256_CBC, sizeof(OID_AES256_CBC))) {
            int aesBits = oidIs(encOid, OID_AES128_CBC, sizeof(OID_AES128_CBC)) ? 128 :
                          (oidIs(encOid, OID_AES192_CBC, sizeof(OID_AES192_CBC)) ? 192 : 256);
            static const char* kKeyGen[] = { "AES128", "AES192", "AES256" };
            static const char* kCipher[] = { "AES128|CBC|PKCS7", "AES192|CBC|PKCS7", "AES256|CBC|PKCS7" };
            int idx = (aesBits == 128) ? 0 : ((aesBits == 192) ? 1 : 2);
            keyGenName = kKeyGen[idx];
            cipherName = kCipher[idx];
            if (keyLen == 0) keyLen = size_t(aesBits / 8);
            if (!readIvOctet(ep, encAlg.next, iv, ivLen)) {
                err = "PBES2: no AES IV";
                return false;
            }
        } else if (oidIs(encOid, OID_RC2_CBC, sizeof(OID_RC2_CBC))) {
            isRc2 = true;
            if (keyLen == 0) keyLen = 16;
            // RC2-CBCParameter：OCTET STRING（IV，默认 32 有效位）或 SEQUENCE { version, iv }
            DerTLV rc2Param;
            if (derExpect(ep, encAlg.next, 0x04, rc2Param)) {
                iv = rc2Param.val;
                ivLen = rc2Param.len;
                rc2EffBits = 32;
            } else if (derExpect(ep, encAlg.next, 0x30, rc2Param)) {
                const uint8_t* rp = rc2Param.val;
                DerTLV verTlv, ivTlv;
                if (!derExpect(rp, rc2Param.next, 0x02, verTlv) ||
                    !derExpect(rp, rc2Param.next, 0x04, ivTlv)) {
                    err = "PBES2: bad RC2 params";
                    return false;
                }
                rc2EffBits = rc2VersionToEffBits(verTlv.val, verTlv.len);
                iv = ivTlv.val;
                ivLen = ivTlv.len;
            } else {
                err = "PBES2: bad RC2 params";
                return false;
            }
            if (rc2EffBits == 0) rc2EffBits = 128;
        } else {
            err = "PBES2: unsupported cipher";
            return false;
        }
        // --- 派生密钥并解密 ---
        std::vector<uint8_t> key(keyLen);
        if (useSha256) {
            pbkdf2HmacSha256(pwdBmp.data(), pwdBmp.size(), saltTlv.val, saltTlv.len,
                             iter, key.data(), keyLen);
        } else {
            pbkdf2HmacSha1(pwdBmp.data(), pwdBmp.size(), saltTlv.val, saltTlv.len,
                           iter, key.data(), keyLen);
        }
        if (isRc2) {
            return rc2CbcDecrypt(key.data(), keyLen, rc2EffBits, iv, ct, ctLen, plain);
        }
        return ohcSymDecrypt(keyGenName, cipherName, key.data(), keyLen, iv, ivLen, ct, ctLen, plain);
    }

    err = "unsupported PBE algorithm";
    return false;
}

// ==================== X509 / PKCS8 解析 ====================

struct P12Content {
    std::vector<uint8_t> certDer;
    std::vector<uint8_t> certKeyId;   // localKeyId 属性
    std::vector<uint8_t> pkcs8Der;
    std::vector<uint8_t> keyKeyId;    // 私钥包 localKeyId
    std::string callsign;
    std::string validFrom;
    std::string validTo;
    int rsaBits = 0;
    std::string error;
};

static std::string formatAsn1Time(const DerTLV& t) {
    std::string digits;
    for (size_t i = 0; i < t.len; i++) {
        if (t.val[i] >= '0' && t.val[i] <= '9') {
            digits += char(t.val[i]);
        } else {
            break;
        }
    }
    if (digits.size() == 12) {
        // UTCTime：YYMMDDHHMMSS → 20YY（1950-2049 约定）
        return "20" + digits.substr(0, 2) + "-" + digits.substr(2, 2) + "-" + digits.substr(4, 2) +
               " " + digits.substr(6, 2) + ":" + digits.substr(8, 2) + ":" + digits.substr(10, 2) + "Z";
    }
    if (digits.size() >= 14) {
        // GeneralizedTime：YYYYMMDDHHMMSS
        return digits.substr(0, 4) + "-" + digits.substr(4, 2) + "-" + digits.substr(6, 2) +
               " " + digits.substr(8, 2) + ":" + digits.substr(10, 2) + ":" + digits.substr(12, 2) + "Z";
    }
    return std::string(reinterpret_cast<const char*>(t.val), t.len);
}

// 解析 X.509 证书：提取 subject CN（呼号）与有效期
static void parseX509Cert(const std::vector<uint8_t>& der, P12Content& r) {
    const uint8_t* p = der.data();
    const uint8_t* end = der.data() + der.size();
    DerTLV cert, tbs, tmp;
    if (!derExpect(p, end, 0x30, cert)) {
        r.error = "cert: not SEQUENCE";
        return;
    }
    const uint8_t* q = cert.val;
    if (!derExpect(q, cert.next, 0x30, tbs)) {
        r.error = "cert: no TBSCertificate";
        return;
    }
    // [0] EXPLICIT version（可选）→ serial → signature → issuer → validity → subject
    if (!derReadTlv(q, tbs.next, tmp)) return;
    if (tmp.tag == 0xA0) {
        if (!derReadTlv(q, tbs.next, tmp)) return;  // serialNumber
    }
    if (!derReadTlv(q, tbs.next, tmp)) return;      // signature AlgorithmIdentifier
    if (!derReadTlv(q, tbs.next, tmp)) return;      // issuer Name
    DerTLV validity, nb, na;
    if (derExpect(q, tbs.next, 0x30, validity)) {
        const uint8_t* vp = validity.val;
        if (derReadTlv(vp, validity.next, nb) && (nb.tag == 0x17 || nb.tag == 0x18)) {
            r.validFrom = formatAsn1Time(nb);
        }
        if (derReadTlv(vp, validity.next, na) && (na.tag == 0x17 || na.tag == 0x18)) {
            r.validTo = formatAsn1Time(na);
        }
    }
    // subject Name：RDNSequence，找 CN（2.5.4.3）
    DerTLV subject;
    if (!derExpect(q, tbs.next, 0x30, subject)) return;
    const uint8_t* sp = subject.val;
    while (sp < subject.next) {
        DerTLV rdn;
        if (!derExpect(sp, subject.next, 0x31, rdn)) break;
        const uint8_t* rp = rdn.val;
        while (rp < rdn.next) {
            DerTLV atv, oid, val;
            if (!derExpect(rp, rdn.next, 0x30, atv)) break;
            const uint8_t* ap = atv.val;
            if (derReadTlv(ap, atv.next, oid) && oidIs(oid, OID_CN, sizeof(OID_CN))) {
                if (derReadTlv(ap, atv.next, val) && r.callsign.empty()) {
                    r.callsign.assign(reinterpret_cast<const char*>(val.val), val.len);
                }
            }
            rp = atv.next;
        }
        sp = rdn.next;
    }
}

// 解析 PKCS8 PrivateKeyInfo：确认 RSA 并计算模长位数
static void parsePkcs8(const std::vector<uint8_t>& der, P12Content& r) {
    const uint8_t* p = der.data();
    const uint8_t* end = der.data() + der.size();
    DerTLV pki, version, alg, oid, privOctet;
    if (!derExpect(p, end, 0x30, pki)) {
        r.error = "pkcs8: not SEQUENCE";
        return;
    }
    const uint8_t* q = pki.val;
    if (!derExpect(q, pki.next, 0x02, version)) return;
    if (!derExpect(q, pki.next, 0x30, alg)) return;
    const uint8_t* ap = alg.val;
    if (!derReadTlv(ap, alg.next, oid) || !oidIs(oid, OID_RSA_ENC, sizeof(OID_RSA_ENC))) {
        r.error = "pkcs8: not RSA key";
        return;
    }
    if (!derExpect(q, pki.next, 0x04, privOctet)) return;
    // RSAPrivateKey ::= SEQUENCE { version, modulus INTEGER, ... }
    const uint8_t* rp = privOctet.val;
    const uint8_t* rpEnd = privOctet.next;
    DerTLV rsaSeq, ver, modulus;
    if (!derExpect(rp, rpEnd, 0x30, rsaSeq)) {
        r.error = "pkcs8: bad RSAPrivateKey";
        return;
    }
    const uint8_t* ip = rsaSeq.val;
    if (!derExpect(ip, rsaSeq.next, 0x02, ver)) return;
    if (!derExpect(ip, rsaSeq.next, 0x02, modulus)) return;
    size_t n = modulus.len;
    size_t i = 0;
    while (i < n && modulus.val[i] == 0) i++;
    int bits = 0;
    if (i < n) {
        bits = int((n - i - 1) * 8);
        uint8_t b = modulus.val[i];
        while (b != 0) {
            bits++;
            b = uint8_t(b >> 1);
        }
    }
    r.rsaBits = bits;
}

// ==================== PKCS12 结构解析 ====================

// 读取 SafeBag 的 bagAttributes 中的 localKeyId（1.2.840.113549.1.9.21）
static void readBagKeyId(const uint8_t* p, const uint8_t* end, std::vector<uint8_t>& keyId) {
    if (keyId.size() > 0) return;
    while (p < end) {
        DerTLV attr;
        if (!derExpect(p, end, 0x30, attr)) break;
        const uint8_t* ap = attr.val;
        DerTLV oid, values, valOctet;
        if (!derReadTlv(ap, attr.next, oid)) break;
        if (oidIs(oid, OID_LOCAL_KEY_ID, sizeof(OID_LOCAL_KEY_ID))) {
            if (derExpect(ap, attr.next, 0x31, values) &&
                derExpect(ap, attr.next, 0x04, valOctet)) {
                keyId.assign(valOctet.val, valOctet.val + valOctet.len);
            }
        }
        p = attr.next;
    }
}

static void handleSafeContents(const uint8_t* start, const uint8_t* end,
                               const std::vector<uint8_t>& pwdBmp, P12Content& r) {
    const uint8_t* p = start;
    DerTLV sc;
    if (!derExpect(p, end, 0x30, sc)) {
        if (r.error.empty()) r.error = "p12: bad SafeContents";
        return;
    }
    p = sc.val;
    while (p < sc.next) {
        DerTLV bag;
        if (!derExpect(p, sc.next, 0x30, bag)) break;
        const uint8_t* bp = bag.val;
        DerTLV bagId;
        if (!derReadTlv(bp, bag.next, bagId) || bagId.tag != 0x06) break;
        DerTLV bagVal0;
        if (derExpect(bp, bag.next, 0xA0, bagVal0)) {
            if (oidIs(bagId, OID_CERT_BAG, sizeof(OID_CERT_BAG))) {
                // CertBag ::= SEQUENCE { certId OID, certValue [0] EXPLICIT { OCTET STRING } }
                DerTLV certBagSeq, certId, certVal0, certOctet;
                if (derExpect(bp, bagVal0.next, 0x30, certBagSeq)) {
                    const uint8_t* cp = certBagSeq.val;
                    if (derReadTlv(cp, certBagSeq.next, certId) &&
                        oidIs(certId, OID_X509_CERT_TYPE, sizeof(OID_X509_CERT_TYPE)) &&
                        derExpect(cp, certBagSeq.next, 0xA0, certVal0) &&
                        derExpect(cp, certVal0.next, 0x04, certOctet)) {
                        // 仅保留第一张证书（后续证书可能是 CA 链）
                        // 收集所有证书以支持 localKeyId 匹配则超出此简化逻辑
                        if (r.certDer.empty()) {
                            r.certDer.assign(certOctet.val, certOctet.val + certOctet.len);
                            readBagKeyId(bp, bag.next, r.certKeyId);
                        }
                    }
                }
            } else if (oidIs(bagId, OID_SHROUDED_KEY_BAG, sizeof(OID_SHROUDED_KEY_BAG))) {
                // EncryptedPrivateKeyInfo ::= SEQUENCE { alg AlgId, encData OCTET STRING }
                DerTLV epkiSeq, algTlv, encOctet;
                if (derExpect(bp, bagVal0.next, 0x30, epkiSeq)) {
                    const uint8_t* ep = epkiSeq.val;
                    if (derExpect(ep, epkiSeq.next, 0x30, algTlv) &&
                        derExpect(ep, epkiSeq.next, 0x04, encOctet)) {
                        if (r.pkcs8Der.empty()) {
                            std::vector<uint8_t> plain;
                            std::string err;
                            if (p12DecryptAlg(algTlv.val, algTlv.next, pwdBmp,
                                              encOctet.val, encOctet.len, plain, err)) {
                                r.pkcs8Der = std::move(plain);
                                readBagKeyId(bp, bag.next, r.keyKeyId);
                                parsePkcs8(r.pkcs8Der, r);
                            } else {
                                r.error = err.empty() ? "p12: key decrypt failed" : err;
                            }
                        }
                    }
                }
            } else if (oidIs(bagId, OID_KEY_BAG, sizeof(OID_KEY_BAG))) {
                // KeyBag ::= PrivateKeyInfo（未加密，少见）
                DerTLV pkiSeq;
                const uint8_t* seqStart = bp;
                if (r.pkcs8Der.empty() && derExpect(bp, bagVal0.next, 0x30, pkiSeq)) {
                    r.pkcs8Der.assign(seqStart, seqStart + (pkiSeq.next - seqStart));
                    parsePkcs8(r.pkcs8Der, r);
                }
            }
            // 其他 bag 类型（crlBag/secretBag/safeContentsBag）忽略
        }
        p = bag.next;
    }
}

static bool parseP12(const std::vector<uint8_t>& p12Bytes, const std::string& password, P12Content& r) {
    if (p12Bytes.empty()) {
        r.error = "p12: empty input";
        return false;
    }
    std::vector<uint8_t> pwdBmp = toBmpPassword(password);
    const uint8_t* p = p12Bytes.data();
    const uint8_t* end = p + p12Bytes.size();
    DerTLV pfx, version, authSafe;
    if (!derExpect(p, end, 0x30, pfx)) {
        r.error = "p12: bad PFX";
        return false;
    }
    const uint8_t* fp = pfx.val;
    if (!derExpect(fp, pfx.next, 0x02, version)) {
        r.error = "p12: no version";
        return false;
    }
    if (!derExpect(fp, pfx.next, 0x30, authSafe)) {
        r.error = "p12: no authSafe";
        return false;
    }
    // authSafe ContentInfo ::= SEQUENCE { contentType OID, content [0] EXPLICIT }
    const uint8_t* ap = authSafe.val;
    DerTLV authOid, authContent0, authOctet;
    if (!derReadTlv(ap, authSafe.next, authOid) || authOid.tag != 0x06) {
        r.error = "p12: bad authSafe ContentInfo";
        return false;
    }
    if (!oidIs(authOid, OID_DATA, sizeof(OID_DATA))) {
        r.error = "p12: authSafe is not data (signedData unsupported)";
        return false;
    }
    if (!derExpect(ap, authSafe.next, 0xA0, authContent0) ||
        !derExpect(ap, authContent0.next, 0x04, authOctet)) {
        r.error = "p12: bad authSafe content";
        return false;
    }
    // authOctet 内容为 AuthenticatedSafe ::= SEQUENCE OF ContentInfo
    const uint8_t* cip = authOctet.val;
    DerTLV authSafeSeq;
    if (!derExpect(cip, authOctet.next, 0x30, authSafeSeq)) {
        r.error = "p12: bad AuthenticatedSafe";
        return false;
    }
    const uint8_t* cp = authSafeSeq.val;
    while (cp < authSafeSeq.next) {
        DerTLV ci;
        if (!derExpect(cp, authSafeSeq.next, 0x30, ci)) {
            if (r.error.empty()) r.error = "p12: bad ContentInfo";
            break;
        }
        const uint8_t* ip = ci.val;
        DerTLV ctype;
        if (derReadTlv(ip, ci.next, ctype) && ctype.tag == 0x06) {
            if (oidIs(ctype, OID_DATA, sizeof(OID_DATA))) {
                // 明文 SafeContents
                DerTLV a0, octet;
                if (derExpect(ip, ci.next, 0xA0, a0) &&
                    derExpect(ip, a0.next, 0x04, octet)) {
                    handleSafeContents(octet.val, octet.next, pwdBmp, r);
                }
            } else if (oidIs(ctype, OID_ENCRYPTED_DATA, sizeof(OID_ENCRYPTED_DATA))) {
                // EncryptedData ::= SEQUENCE { version, EncryptedContentInfo }
                // EncryptedContentInfo ::= SEQUENCE { contentType, alg, [0] IMPLICIT OCTET STRING }
                DerTLV a0, encDataSeq;
                if (derExpect(ip, ci.next, 0xA0, a0) &&
                    derExpect(ip, a0.next, 0x30, encDataSeq)) {
                    const uint8_t* ep = encDataSeq.val;
                    DerTLV ver, eci, innerType, algTlv, ctTlv;
                    if (derExpect(ep, encDataSeq.next, 0x02, ver) &&
                        derExpect(ep, encDataSeq.next, 0x30, eci)) {
                        const uint8_t* pp = eci.val;
                        if (derReadTlv(pp, eci.next, innerType) &&
                            oidIs(innerType, OID_DATA, sizeof(OID_DATA)) &&
                            derExpect(pp, eci.next, 0x30, algTlv) &&
                            derReadTlv(pp, eci.next, ctTlv) &&
                            (ctTlv.tag == 0x80 || ctTlv.tag == 0x04)) {
                            std::vector<uint8_t> plain;
                            std::string err;
                            if (p12DecryptAlg(algTlv.val, algTlv.next, pwdBmp,
                                              ctTlv.val, ctTlv.len, plain, err)) {
                                handleSafeContents(plain.data(), plain.data() + plain.size(), pwdBmp, r);
                            } else {
                                r.error = err.empty() ? "p12: bag decrypt failed" : err;
                            }
                        }
                    }
                }
            }
        }
        cp = ci.next;
    }
    if (r.certDer.empty()) {
        if (r.error.empty()) r.error = "p12: no certificate found";
        return false;
    }
    if (r.pkcs8Der.empty()) {
        if (r.error.empty()) r.error = "p12: no private key found";
        return false;
    }
    parseX509Cert(r.certDer, r);
    return true;
}

// ==================== RSA-SHA1 签名（ohcrypto） ====================

static bool rsaSha1Sign(const std::vector<uint8_t>& pkcs8Der, int rsaBits,
                        const uint8_t* data, size_t dataLen,
                        std::vector<uint8_t>& sig) {
    if (rsaBits <= 0) return false;
    char genName[16];
    snprintf(genName, sizeof(genName), "RSA%d", rsaBits);
    OH_CryptoAsymKeyGenerator* gen = nullptr;
    OH_CryptoKeyPair* pair = nullptr;
    OH_CryptoSign* sign = nullptr;
    bool ok = false;
    do {
        if (OH_CryptoAsymKeyGenerator_Create(genName, &gen) != CRYPTO_SUCCESS) break;
        Crypto_DataBlob priData = { const_cast<uint8_t*>(pkcs8Der.data()), pkcs8Der.size() };
        if (OH_CryptoAsymKeyGenerator_Convert(gen, CRYPTO_DER, nullptr, &priData, &pair) != CRYPTO_SUCCESS) break;
        OH_CryptoPrivKey* priv = OH_CryptoKeyPair_GetPrivKey(pair);
        if (priv == nullptr) break;
        if (OH_CryptoSign_Create("RSA|PKCS1|SHA1", &sign) != CRYPTO_SUCCESS) break;
        if (OH_CryptoSign_Init(sign, priv) != CRYPTO_SUCCESS) break;
        Crypto_DataBlob in = { const_cast<uint8_t*>(data), dataLen };
        Crypto_DataBlob out = { nullptr, 0 };
        if (OH_CryptoSign_Final(sign, &in, &out) != CRYPTO_SUCCESS) break;
        sig.assign(out.data, out.data + out.len);
        OH_Crypto_FreeDataBlob(&out);
        ok = true;
    } while (false);
    if (sign != nullptr) OH_CryptoSign_Destroy(sign);
    if (pair != nullptr) OH_CryptoKeyPair_Destroy(pair);
    if (gen != nullptr) OH_CryptoAsymKeyGenerator_Destroy(gen);
    return ok;
}

// ==================== Gzip ====================

static std::vector<uint8_t> gzipCompress(const std::string& data) {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (deflateInit2(&strm, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        return {};
    }
    strm.next_in = reinterpret_cast<Bytef*>(const_cast<char*>(data.data()));
    strm.avail_in = uInt(data.length());
    std::vector<uint8_t> output;
    unsigned char buffer[4096];
    do {
        strm.next_out = buffer;
        strm.avail_out = sizeof(buffer);
        deflate(&strm, Z_FINISH);
        int written = int(sizeof(buffer) - strm.avail_out);
        output.insert(output.end(), buffer, buffer + written);
    } while (strm.avail_out == 0);
    deflateEnd(&strm);
    return output;
}

// ==================== TQ8 构建 ====================

static std::string buildSignData(int cqZone, const std::string& grid, int ituZone,
    const std::string& band, const std::string& call,
    const std::string& freq, const std::string& mode,
    const std::string& date, const std::string& time) {
    std::string gridUpper = grid;
    for (auto& c : gridUpper) c = char(toupper(c));
    return std::to_string(cqZone) + gridUpper + std::to_string(ituZone) +
        band + call + freq + mode + date + time;
}

static std::string jsonEscape(const std::string& s) {
    std::string out;
    for (char c : s) {
        if (c == '"' || c == '\\') {
            out += '\\';
            out += c;
        } else {
            out += c;
        }
    }
    return out;
}

} // namespace

// ==================== NAPI 接口 ====================

// lotwGetCertInfo(p12Base64, password) → JSON string
static napi_value LotwGetCertInfo(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    auto getString = [&](napi_value v) -> std::string {
        size_t len = 0;
        napi_get_value_string_utf8(env, v, nullptr, 0, &len);
        std::string s(len, '\0');
        if (len > 0) napi_get_value_string_utf8(env, v, &s[0], len + 1, &len);
        return s;
    };

    std::string p12B64 = getString(args[0]);
    std::string password = getString(args[1]);

    std::vector<uint8_t> p12Bytes = base64Decode(p12B64);
    P12Content p12;
    std::string json;
    if (parseP12(p12Bytes, password, p12)) {
        json = "{\"valid\":true,\"callsign\":\"" + jsonEscape(p12.callsign) +
            "\",\"validFrom\":\"" + jsonEscape(p12.validFrom) +
            "\",\"validTo\":\"" + jsonEscape(p12.validTo) + "\"}";
    } else {
        json = "{\"valid\":false,\"error\":\"" + jsonEscape(p12.error.empty() ? "p12 parse failed" : p12.error) + "\"}";
    }

    napi_value result;
    napi_create_string_utf8(env, json.c_str(), json.length(), &result);
    return result;
}

// lotwSignTq8(p12Base64, password, stationJson, qsosJson) → base64 gzip TQ8
static napi_value LotwSignTq8(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    auto getString = [&](napi_value v) -> std::string {
        size_t len = 0;
        napi_get_value_string_utf8(env, v, nullptr, 0, &len);
        std::string s(len, '\0');
        if (len > 0) napi_get_value_string_utf8(env, v, &s[0], len + 1, &len);
        return s;
    };

    std::string p12B64 = getString(args[0]);
    std::string password = getString(args[1]);
    std::string stationJson = getString(args[2]);
    std::string qsosJson = getString(args[3]);

    std::vector<uint8_t> p12Bytes = base64Decode(p12B64);
    P12Content p12;
    if (!parseP12(p12Bytes, password, p12)) {
        napi_value result;
        napi_create_string_utf8(env, "", 0, &result);
        return result;
    }

    // 简易 JSON 解析（station）
    // stationJson: {"callsign":"BG1ABC","dxcc":318,"grid":"OM89wx","ituZone":44,"cqZone":24}
    auto extractStr = [](const std::string& json, const std::string& key) -> std::string {
        std::string pattern = "\"" + key + "\":\"";
        size_t pos = json.find(pattern);
        if (pos == std::string::npos) return "";
        pos += pattern.length();
        size_t end = json.find("\"", pos);
        return json.substr(pos, end - pos);
    };
    auto extractInt = [](const std::string& json, const std::string& key) -> int {
        std::string pattern = "\"" + key + "\":";
        size_t pos = json.find(pattern);
        if (pos == std::string::npos) return 0;
        pos += pattern.length();
        return atoi(json.c_str() + pos);
    };

    std::string stCall = extractStr(stationJson, "callsign");
    int stDxcc = extractInt(stationJson, "dxcc");
    std::string stGrid = extractStr(stationJson, "grid");
    int stItu = extractInt(stationJson, "ituZone");
    int stCq = extractInt(stationJson, "cqZone");

    // 构建 TQ8 文本
    std::string certB64 = base64Encode(p12.certDer.data(), p12.certDer.size());
    std::string tq8;
    tq8 += "TQSL V2.5 Lib: V2.5 Config: V11.9 AllowDupes: false\n";
    tq8 += "tCERT 1\n";
    tq8 += wrapBase64(certB64, 64);
    tq8 += "tSTATION 1 1\n";
    tq8 += stCall + " " + std::to_string(stDxcc) + " " + stGrid + " " +
        std::to_string(stItu) + " " + std::to_string(stCq) + "\n";

    // 解析 QSO 数组
    // qsosJson 格式: [{"call":"JA1ABC","band":"20m","mode":"FT8","freq":"14.074","date":"2026-11-25","time":"08:30:00"},...]
    size_t pos = 0;
    while ((pos = qsosJson.find("{", pos)) != std::string::npos) {
        size_t end = qsosJson.find("}", pos);
        if (end == std::string::npos) break;
        std::string qsoObj = qsosJson.substr(pos, end - pos + 1);

        std::string call = extractStr(qsoObj, "call");
        std::string band = extractStr(qsoObj, "band");
        std::string mode = extractStr(qsoObj, "mode");
        std::string freq = extractStr(qsoObj, "freq");
        std::string date = extractStr(qsoObj, "date");
        std::string time = extractStr(qsoObj, "time");

        if (call.empty()) { pos = end + 1; continue; }

        std::string bandUpper = band;
        for (auto& c : bandUpper) c = char(toupper(c));

        // 构建签名字符串并签名（RSA-SHA1）
        std::string signData = buildSignData(stCq, stGrid, stItu, bandUpper, call, freq, mode, date, time);
        std::vector<uint8_t> sig;
        if (!rsaSha1Sign(p12.pkcs8Der, p12.rsaBits,
                         reinterpret_cast<const uint8_t*>(signData.data()), signData.size(), sig)) {
            napi_value result;
            napi_create_string_utf8(env, "", 0, &result);
            return result;
        }
        std::string signatureB64 = base64Encode(sig.data(), sig.size());

        // 写入 TQ8
        tq8 += "tCONTACT 1\n";
        tq8 += call + " " + bandUpper + " " + mode + " " + freq + " " + date + " " + time + "Z\n";
        tq8 += wrapBase64(signatureB64, 64);
        tq8 += signData + "\n";

        pos = end + 1;
    }

    // Gzip 压缩 + Base64
    auto compressed = gzipCompress(tq8);
    std::string resultB64 = base64Encode(compressed.data(), compressed.size());

    napi_value result;
    napi_create_string_utf8(env, resultB64.c_str(), resultB64.length(), &result);
    return result;
}

// ==================== 模块注册 ====================

extern "C" __attribute__((visibility("default"))) napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor descriptors[] = {
        {"lotwGetCertInfo", nullptr, LotwGetCertInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"lotwSignTq8", nullptr, LotwSignTq8, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}
