/**
 * libft8.so 的 TypeScript 类型声明
 * 原生实现见 entry/src/main/cpp/ft8_napi.cpp
 */

// ==================== 发送侧 ====================

/**
 * 把 FT8 报文编码为 79 个音频符号（0-7）
 * @param message FT8 报文，如 "CQ AB1CD FN42"
 * @returns 79 个符号数值的数组；报文无法打包时返回 null
 */
export const ft8Tones: (message: string) => number[] | null;

/**
 * 把 FT8 报文合成为可播放的音频波形
 * @param message FT8 报文
 * @param baseFreqHz 音频基频（符号 0 对应的频率，一般 400~1500Hz）
 * @returns 15 秒 / 12000Hz / 16bit / 单声道 PCM 的 ArrayBuffer；失败返回 null
 */
export const ft8Wave: (message: string, baseFreqHz: number) => ArrayBuffer | null;

// ==================== 接收侧（状态机） ====================

/**
 * 初始化 FT8 接收监视器（分析 200~3000Hz）
 * 每次开始接收前调用一次
 */
export const ft8RxStart: () => boolean;

/** 停止接收并释放监视器资源 */
export const ft8RxStop: () => void;

/**
 * 喂入一帧音频（1920 样本 = 0.16 秒，s16le 单声道 12kHz）
 * @param pcm 3840 字节的 PCM 数据块
 * @returns 最新一帧瀑布图行（449 字节，覆盖 200~3000Hz，每 bin 6.25Hz）；数据不足返回 null
 */
export const ft8RxProcess: (pcm: ArrayBuffer) => ArrayBuffer | null;

/**
 * 对已累计的时隙数据解码（约 15 秒），返回 JSON 数组字符串后自动复位：
 * [{"time":"161500","snr":16.5,"freq":800,"dt":1.36,"msg":"CQ AB1CD FN42"}]
 */
export const ft8RxDecode: () => string;

// ==================== LoTW 签名 ====================

/**
 * 解析 .p12 证书文件，提取呼号和有效期信息
 * @param p12Base64 .p12 文件的 base64 编码
 * @param password .p12 密码
 * @returns JSON: {"valid":true,"callsign":"BG1ABC","validFrom":"...","validTo":"..."}
 */
export const lotwGetCertInfo: (p12Base64: string, password: string) => string;

/**
 * 对 QSO 列表进行 RSA SHA-1 签名，生成 LoTW TQ8 文件
 * @param p12Base64 .p12 文件的 base64 编码
 * @param password .p12 密码
 * @param stationJson 本台信息 JSON: {"callsign":"BG1ABC","dxcc":318,"grid":"OM89wx","ituZone":44,"cqZone":24}
 * @param qsosJson QSO 数组 JSON: [{"call":"JA1ABC","band":"20m","mode":"FT8","freq":"14.074","date":"2026-11-25","time":"08:30:00"}]
 * @returns base64 编码的 gzip TQ8 数据（空字符串表示失败）
 */
export const lotwSignTq8: (p12Base64: string, password: string, stationJson: string, qsosJson: string) => string;
