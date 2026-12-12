/**
 * HamLink FT8 原生模块（NAPI 胶水层）
 *
 * 上层 ArkTS 通过 libft8.so 调用：
 *   发送侧：
 *   - ft8WaveTx(message, baseFreq)  -> 0.5s 前导静音 + 12.64s 信号波形（12kHz/16bit 单声道）
 *   接收侧（状态机，按调用顺序）：
 *   - ft8RxStart()                 -> 初始化解码监视器（200~3000Hz）
 *   - ft8RxProcess(pcm)            -> 喂入 1920 样本（0.16 秒）块，返回一帧瀑布图行
 *   - ft8RxDecode()                -> 对累计的 15 秒时隙解码，返回 JSON 消息数组并复位
 *   - ft8RxStop()                  -> 释放解码监视器
 *
 * 核心算法来自开源 ft8_lib (MIT, Kārlis Goba)，
 * 编码合成与解码链路均已在 x86 沙箱中通过官方 demo 闭环测试。
 */
#include "napi/native_api.h"
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include <stdint.h>
#include <string>
#include <set>

#include "ft8_lib/message.h"
#include "ft8_lib/encode.h"
#include "ft8_lib/constants.h"
#include "ft8_lib/ft8/decode.h"
#include "ft8_lib/common/monitor.h"

#define FT8_SYMBOL_BT 2.0f       ///< FT8 符号平滑带宽因子
#define GFSK_CONST_K 5.336446f   ///< == pi * sqrt(2 / log(2))

#define RX_SAMPLE_RATE 12000
#define RX_F_MIN 200
#define RX_F_MAX 3000
#define RX_TIME_OSR 2
#define RX_FREQ_OSR 2
#define RX_MAX_CANDIDATES 140
#define RX_MIN_SCORE 10
/// 深度解码（第二遍）：更低同步门限 + 更高 LDPC 迭代数，提升弱信号解出率
#define RX_MIN_SCORE_DEEP 6
#define RX_LDPC_ITERATIONS 25
#define RX_LDPC_ITERATIONS_DEEP 45
#define RX_MAX_MESSAGES 50

/// 深度解码开关（由 ArkTS 通过 ft8SetDeep 控制，默认开启）
static bool g_deep_mode = true;

// ==================== 发送侧：GFSK 波形合成 ====================

/// GFSK 平滑脉冲（移植自 ft8_lib demo/gen_ft8.c）
static void gfsk_pulse(int n_spsym, float symbol_bt, float* pulse)
{
    for (int i = 0; i < 3 * n_spsym; ++i) {
        float t = i / (float)n_spsym - 1.5f;
        float arg1 = GFSK_CONST_K * symbol_bt * (t + 0.5f);
        float arg2 = GFSK_CONST_K * symbol_bt * (t - 0.5f);
        pulse[i] = (erff(arg1) - erff(arg2)) / 2;
    }
}

/// 合成 GFSK 波形（移植自 ft8_lib demo/gen_ft8.c）
static void synth_gfsk(const uint8_t* symbols, int n_sym, float f0, float symbol_bt,
                       float symbol_period, int signal_rate, float* signal)
{
    int n_spsym = (int)(0.5f + signal_rate * symbol_period);
    int n_wave = n_sym * n_spsym;
    float hmod = 1.0f;

    float dphi_peak = 2 * M_PI * hmod / n_spsym;
    float* dphi = (float*)malloc(sizeof(float) * (n_wave + 2 * n_spsym));

    for (int i = 0; i < n_wave + 2 * n_spsym; ++i) {
        dphi[i] = 2 * M_PI * f0 / signal_rate;
    }

    float* pulse = (float*)malloc(sizeof(float) * 3 * n_spsym);
    gfsk_pulse(n_spsym, symbol_bt, pulse);

    for (int i = 0; i < n_sym; ++i) {
        int ib = i * n_spsym;
        for (int j = 0; j < 3 * n_spsym; ++j) {
            dphi[j + ib] += dphi_peak * symbols[i] * pulse[j];
        }
    }

    // 首尾补哑符号，平滑过渡
    for (int j = 0; j < 2 * n_spsym; ++j) {
        dphi[j] += dphi_peak * pulse[j + n_spsym] * symbols[0];
        dphi[j + n_sym * n_spsym] += dphi_peak * pulse[j] * symbols[n_sym - 1];
    }

    float phi = 0;
    for (int k = 0; k < n_wave; ++k) {
        signal[k] = sinf(phi);
        phi = fmodf(phi + dphi[k + n_spsym], 2 * M_PI);
    }

    // 首尾符号的包络整形（渐入渐出防爆音）
    int n_ramp = n_spsym / 8;
    for (int i = 0; i < n_ramp; ++i) {
        float env = (1 - cosf(2 * M_PI * i / (2 * n_ramp))) / 2;
        signal[i] *= env;
        signal[n_wave - 1 - i] *= env;
    }

    free(pulse);
    free(dphi);
}

/// 报文打包 + FT8 编码，失败返回 -1
static int encode_message(const char* message, uint8_t tones[FT8_NN], ftx_message_t* out)
{
    ftx_message_rc_t rc = ftx_message_encode(out, NULL, message);
    if (rc != FTX_MESSAGE_RC_OK) {
        return -1;
    }
    ft8_encode(out->payload, tones);
    return 0;
}

/**
 * 发射用波形：0.5 秒前导静音 + 12.64 秒信号（无尾部静音）。
 * 播放约 13.1 秒即结束，为下一时隙的解码决策留出余量；
 * 前导静音对应标准 FT8 电台的 TX delay，便于 CAT PTT 切换。
 */
static napi_value Ft8WaveTx(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        return nullptr;
    }

    size_t len = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &len);
    if (len == 0 || len >= 256) {
        return nullptr;
    }
    char* msg = (char*)malloc(len + 1);
    napi_get_value_string_utf8(env, args[0], msg, len + 1, &len);

    double freq = 800.0;
    napi_get_value_double(env, args[1], &freq);
    if (freq < 200.0 || freq > 3000.0) {
        freq = 800.0;
    }

    uint8_t tones[FT8_NN];
    ftx_message_t packed;
    int ok = encode_message(msg, tones, &packed);
    free(msg);
    if (ok != 0) {
        return nullptr;
    }

    const int sample_rate = 12000;
    const int lead = sample_rate / 2; // 0.5s 前导静音
    const int num_samples = (int)(0.5f + FT8_NN * FT8_SYMBOL_PERIOD * sample_rate);
    const int num_total = lead + num_samples;

    void* data = nullptr;
    napi_value arraybuffer = nullptr;
    if (napi_create_arraybuffer(env, (size_t)num_total * 2, &data, &arraybuffer) != napi_ok) {
        return nullptr;
    }

    float* signal = (float*)calloc((size_t)num_total, sizeof(float));
    synth_gfsk(tones, FT8_NN, (float)freq, FT8_SYMBOL_BT, FT8_SYMBOL_PERIOD, sample_rate,
               signal + lead);

    int16_t* pcm = (int16_t*)data;
    for (int i = 0; i < num_total; ++i) {
        float v = signal[i] * 30000.0f;
        if (v > 32767.0f) {
            v = 32767.0f;
        }
        if (v < -32768.0f) {
            v = -32768.0f;
        }
        pcm[i] = (int16_t)v;
    }
    free(signal);
    return arraybuffer;
}

// ==================== 接收侧：呼号哈希表（移植自 demo/decode_ft8.c） ====================

#define CALLSIGN_HASHTABLE_SIZE 256

static struct
{
    char callsign[12];
    uint32_t hash; // 8 MSBs contain the age; 22 LSBs contain hash value
} callsign_hashtable[CALLSIGN_HASHTABLE_SIZE];

static int callsign_hashtable_size = 0;

static void hashtable_init(void)
{
    callsign_hashtable_size = 0;
    memset(callsign_hashtable, 0, sizeof(callsign_hashtable));
}

static void hashtable_cleanup(uint8_t max_age)
{
    for (int idx_hash = 0; idx_hash < CALLSIGN_HASHTABLE_SIZE; ++idx_hash) {
        if (callsign_hashtable[idx_hash].callsign[0] != '\0') {
            uint8_t age = (uint8_t)(callsign_hashtable[idx_hash].hash >> 24);
            if (age > max_age) {
                callsign_hashtable[idx_hash].callsign[0] = '\0';
                callsign_hashtable[idx_hash].hash = 0;
                callsign_hashtable_size--;
            } else {
                callsign_hashtable[idx_hash].hash =
                    (((uint32_t)age + 1u) << 24) | (callsign_hashtable[idx_hash].hash & 0x3FFFFFu);
            }
        }
    }
}

static void hashtable_add(const char* callsign, uint32_t hash)
{
    uint16_t hash10 = (hash >> 12) & 0x3FFu;
    int idx_hash = (hash10 * 23) % CALLSIGN_HASHTABLE_SIZE;
    while (callsign_hashtable[idx_hash].callsign[0] != '\0') {
        if (((callsign_hashtable[idx_hash].hash & 0x3FFFFFu) == hash) &&
            (0 == strcmp(callsign_hashtable[idx_hash].callsign, callsign))) {
            callsign_hashtable[idx_hash].hash &= 0x3FFFFFu;
            return;
        }
        idx_hash = (idx_hash + 1) % CALLSIGN_HASHTABLE_SIZE;
    }
    callsign_hashtable_size++;
    strncpy(callsign_hashtable[idx_hash].callsign, callsign, 11);
    callsign_hashtable[idx_hash].callsign[11] = '\0';
    callsign_hashtable[idx_hash].hash = hash;
}

static bool hashtable_lookup(ftx_callsign_hash_type_t hash_type, uint32_t hash, char* callsign)
{
    uint8_t hash_shift = (hash_type == FTX_CALLSIGN_HASH_10_BITS)
        ? 12
        : (hash_type == FTX_CALLSIGN_HASH_12_BITS ? 10 : 0);
    uint16_t hash10 = (hash >> (12 - hash_shift)) & 0x3FFu;
    int idx_hash = (hash10 * 23) % CALLSIGN_HASHTABLE_SIZE;
    while (callsign_hashtable[idx_hash].callsign[0] != '\0') {
        if (((callsign_hashtable[idx_hash].hash & 0x3FFFFFu) >> hash_shift) == hash) {
            strcpy(callsign, callsign_hashtable[idx_hash].callsign);
            return true;
        }
        idx_hash = (idx_hash + 1) % CALLSIGN_HASHTABLE_SIZE;
    }
    callsign[0] = '\0';
    return false;
}

static ftx_callsign_hash_interface_t g_hash_if = {
    hashtable_lookup,
    hashtable_add
};

// ==================== 接收侧：监视器状态机 ====================

static monitor_t g_mon;
static bool g_rx_active = false;

static napi_value Ft8RxStart(napi_env env, napi_callback_info info)
{
    (void)info;
    if (g_rx_active) {
        monitor_free(&g_mon);
        g_rx_active = false;
    }
    monitor_config_t cfg;
    cfg.f_min = RX_F_MIN;
    cfg.f_max = RX_F_MAX;
    cfg.sample_rate = RX_SAMPLE_RATE;
    cfg.time_osr = RX_TIME_OSR;
    cfg.freq_osr = RX_FREQ_OSR;
    cfg.protocol = FTX_PROTOCOL_FT8;

    hashtable_init();
    monitor_init(&g_mon, &cfg);
    g_rx_active = true;

    napi_value result = nullptr;
    napi_get_boolean(env, true, &result);
    return result;
}

static napi_value Ft8RxStop(napi_env env, napi_callback_info info)
{
    (void)info;
    if (g_rx_active) {
        monitor_free(&g_mon);
        g_rx_active = false;
    }
    return nullptr;
}

/**
 * 喂入 1920 样本（0.16 秒，s16le 单声道 12kHz），
 * 返回最新一帧瀑布图行（num_bins 字节，覆盖 200~3000Hz，每 bin 6.25Hz）
 */
static napi_value Ft8RxProcess(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1 || !g_rx_active) {
        return nullptr;
    }

    void* data = nullptr;
    size_t byte_len = 0;
    if (napi_get_arraybuffer_info(env, args[0], &data, &byte_len) != napi_ok) {
        return nullptr;
    }
    int num_samples = (int)(byte_len / 2);
    if (num_samples < g_mon.block_size) {
        return nullptr;
    }
    // 只取前 block_size 个样本
    int16_t* in = (int16_t*)data;
    float* frame = (float*)malloc(sizeof(float) * g_mon.block_size);
    for (int i = 0; i < g_mon.block_size; ++i) {
        frame[i] = in[i] / 32768.0f;
    }
    monitor_process(&g_mon, frame);
    free(frame);

    int nb = g_mon.wf.num_blocks;
    if (nb <= 0) {
        return nullptr;
    }

    // 提取最新 block 的瀑布图行：对 time_osr*freq_osr 个子元素取平均
    int num_bins = g_mon.wf.num_bins;
    int block_stride = g_mon.wf.block_stride;
    int n_sub = g_mon.wf.time_osr * g_mon.wf.freq_osr;
    const uint8_t* base = g_mon.wf.mag + (size_t)(nb - 1) * block_stride;

    void* row_data = nullptr;
    napi_value row_ab = nullptr;
    if (napi_create_arraybuffer(env, (size_t)num_bins, &row_data, &row_ab) != napi_ok) {
        return nullptr;
    }
    uint8_t* row = (uint8_t*)row_data;
    for (int b = 0; b < num_bins; ++b) {
        int acc = 0;
        for (int s = 0; s < n_sub; ++s) {
            acc += base[s * num_bins + b];
        }
        row[b] = (uint8_t)(acc / n_sub);
    }
    return row_ab;
}

/** 单轮解码：按给定同步门限/LDPC 迭代数解码候选，追加到 JSON（跨轮去重） */
static void decode_pass(const ftx_waterfall_t* wf, int min_score, int ldpc_iters,
                        std::set<std::string>* seen, std::string* json, int* first)
{
    ftx_candidate_t candidate_list[RX_MAX_CANDIDATES];
    int num_candidates = ftx_find_candidates(wf, RX_MAX_CANDIDATES, candidate_list, min_score);
    if (num_candidates <= 0) {
        return;
    }

    ftx_message_t decoded[RX_MAX_MESSAGES];
    ftx_message_t* decoded_hashtable[RX_MAX_MESSAGES];
    for (int i = 0; i < RX_MAX_MESSAGES; ++i) {
        decoded_hashtable[i] = nullptr;
    }

    for (int idx = 0; idx < num_candidates; ++idx) {
        const ftx_candidate_t* cand = &candidate_list[idx];

        float freq_hz = (g_mon.min_bin + cand->freq_offset +
                         (float)cand->freq_sub / wf->freq_osr) / g_mon.symbol_period;
        float time_sec = (cand->time_offset +
                          (float)cand->time_sub / wf->time_osr) * g_mon.symbol_period;

        ftx_message_t message;
        ftx_decode_status_t status;
        if (!ftx_decode_candidate(wf, cand, ldpc_iters, &message, &status)) {
            continue;
        }

        // 去重哈希表（本轮内）
        int idx_hash = message.hash % RX_MAX_MESSAGES;
        bool found_empty_slot = false;
        bool found_duplicate = false;
        do {
            if (decoded_hashtable[idx_hash] == nullptr) {
                found_empty_slot = true;
            } else if ((decoded_hashtable[idx_hash]->hash == message.hash) &&
                       (0 == memcmp(decoded_hashtable[idx_hash]->payload, message.payload,
                                    sizeof(message.payload)))) {
                found_duplicate = true;
            } else {
                idx_hash = (idx_hash + 1) % RX_MAX_MESSAGES;
            }
        } while (!found_empty_slot && !found_duplicate);

        if (found_duplicate) {
            continue;
        }
        memcpy(&decoded[idx_hash], &message, sizeof(message));
        decoded_hashtable[idx_hash] = &decoded[idx_hash];

        char text[FTX_MAX_MESSAGE_LENGTH];
        ftx_message_offsets_t offsets;
        ftx_message_rc_t unpack_status = ftx_message_decode(&message, &g_hash_if, text, &offsets);
        if (unpack_status != FTX_MESSAGE_RC_OK) {
            snprintf(text, sizeof(text), "Error [%d] while unpacking!", (int)unpack_status);
        }

        // 跨轮去重：同一报文文本只输出一次（深度轮不重复输出普通轮已解出的消息）
        std::string textKey(text);
        if (seen->find(textKey) != seen->end()) {
            continue;
        }
        seen->insert(textKey);

        // 获取当前时间 HHMMSS
        time_t now = time(nullptr);
        struct tm tmv;
        localtime_r(&now, &tmv);
        char tbuf[16];
        snprintf(tbuf, sizeof(tbuf), "%02d%02d%02d", tmv.tm_hour, tmv.tm_min, tmv.tm_sec);

        float snr = cand->score * 0.5f;

        if (!*first) {
            *json += ",";
        }
        *first = 0;
        char buf[256];
        snprintf(buf, sizeof(buf),
                 "{\"time\":\"%s\",\"snr\":%.1f,\"freq\":%.0f,\"dt\":%.2f,\"msg\":\"%s\"}",
                 tbuf, snr, freq_hz, time_sec, text);
        *json += buf;
    }
}

/** 对累计的时隙数据解码，返回 JSON 数组字符串并复位监视器 */
static napi_value Ft8RxDecode(napi_env env, napi_callback_info info)
{
    (void)info;
    std::string json = "[";
    int first = 1;

    if (g_rx_active) {
        const ftx_waterfall_t* wf = &g_mon.wf;
        std::set<std::string> seen;

        // 第一遍：标准门限
        decode_pass(wf, RX_MIN_SCORE, RX_LDPC_ITERATIONS, &seen, &json, &first);
        // 第二遍：深度解码（可选），更弱同步 + 更多 LDPC 迭代
        if (g_deep_mode) {
            decode_pass(wf, RX_MIN_SCORE_DEEP, RX_LDPC_ITERATIONS_DEEP, &seen, &json, &first);
        }

        hashtable_cleanup(10);
        monitor_reset(&g_mon);
    }

    json += "]";
    napi_value result = nullptr;
    napi_create_string_utf8(env, json.c_str(), json.size(), &result);
    return result;
}

/** 开关深度解码（默认开启）：false 时只做标准单遍解码 */
static napi_value Ft8SetDeep(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    bool en = true;
    if (argc >= 1) {
        napi_get_value_bool(env, argv[0], &en);
    }
    g_deep_mode = en;
    return nullptr;
}

// ==================== 模块注册 ====================

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        { "ft8WaveTx", nullptr, Ft8WaveTx, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "ft8RxStart", nullptr, Ft8RxStart, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "ft8RxStop", nullptr, Ft8RxStop, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "ft8RxProcess", nullptr, Ft8RxProcess, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "ft8RxDecode", nullptr, Ft8RxDecode, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "ft8SetDeep", nullptr, Ft8SetDeep, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module ft8Module = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "ft8",
    .nm_priv = ((void*)0),
    .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterFt8Module(void)
{
    napi_module_register(&ft8Module);
}
