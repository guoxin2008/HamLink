/**
 * 通用网络请求与数据提取工具
 * 支持 GET / POST JSON / PUT（文本/ADIF）/ 表单 POST
 * 以及 XML 标签提取（HamQTH/QRZ XML API 用）
 * 以及域名 DNS 解析（netSocket 仅支持 IP 直连，不支持域名）
 */
import { http, connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 域名解析为 IPv4 地址（Socket 连接前置步骤）
 * 已是 IPv4 字面量则原样返回；解析失败抛错
 */
export async function resolveHost(host: string): Promise<string> {
  if (/^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host)) {
    return host;
  }
  const addrs = await connection.getAddressesByName(host);
  if (addrs.length === 0 || addrs[0].address === '') {
    throw new Error('DNS 解析失败: ' + host);
  }
  return addrs[0].address;
}

/** Socket 连接失败错误消息友好化（RBN / DX Cluster 等共用） */
export function friendlyNetError(err: Error): string {
  const msg = err.message;
  if (msg.includes('Operation in progress') || msg.includes('timed out') || msg.includes('Timeout')) {
    return '连接失败: 服务器不可达或网络受限，请检查网络后重试';
  }
  return '连接失败: ' + msg;
}

export function httpGet(url: string, timeoutMs: number = 10000): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const client = http.createHttp();
    client.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs
    }).then((resp: http.HttpResponse) => {
      client.destroy();
      if (resp.responseCode >= 400) {
        reject(new Error(`HTTP ${resp.responseCode}`));
      } else if (typeof resp.result === 'string') {
        resolve(resp.result);
      } else {
        reject(new Error(`HTTP 状态码异常: ${resp.responseCode}`));
      }
    }).catch((err: BusinessError) => {
      client.destroy();
      reject(new Error(`网络请求失败: ${err.message}`));
    });
  });
}

/** POST JSON 请求（Wavelog 等 API 用） */
export function httpPostJson(url: string, body: string, timeoutMs: number = 15000): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const client = http.createHttp();
    client.request(url, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/json' },
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs
    }).then((resp: http.HttpResponse) => {
      client.destroy();
      if (resp.responseCode >= 400) {
        reject(new Error(`HTTP ${resp.responseCode}`));
      } else if (typeof resp.result === 'string') {
        resolve(resp.result);
      } else {
        reject(new Error(`HTTP 状态码异常: ${resp.responseCode}`));
      }
    }).catch((err: BusinessError) => {
      client.destroy();
      reject(new Error(`网络请求失败: ${err.message}`));
    });
  });
}

/** PUT 文本/ADIF 请求（ClubLog 上传用），支持自定义 header */
export function httpPut(url: string, body: string, headers: Record<string, string> = {}, timeoutMs: number = 20000): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    const client = http.createHttp();
    const header: Record<string, string> = { 'Content-Type': 'application/octet-stream' };
    for (const key of Object.keys(headers)) {
      header[key] = headers[key];
    }
    client.request(url, {
      method: http.RequestMethod.PUT,
      header: header,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs
    }).then((resp: http.HttpResponse) => {
      client.destroy();
      if (typeof resp.result === 'string') {
        resolve(resp.result);
      } else {
        resolve(resp.responseCode.toString());
      }
    }).catch((err: BusinessError) => {
      client.destroy();
      reject(new Error(`网络请求失败: ${err.message}`));
    });
  });
}

/** 从 XML 字符串中提取 <tag>xxx</tag> 的值，找不到返回空串 */
export function extractTag(xml: string, tag: string): string {
  const re = new RegExp('<' + tag + '>([\\s\\S]*?)</' + tag + '>');
  const m = re.exec(xml);
  if (m !== null && m.length > 1) {
    return m[1].trim();
  }
  return '';
}

/** 提取 XML 中所有匹配标签的值（数组） */
export function extractAllTags(xml: string, tag: string): string[] {
  const results: string[] = [];
  const re = new RegExp('<' + tag + '>([\\s\\S]*?)</' + tag + '>', 'g');
  let m: RegExpExecArray | null;
  while ((m = re.exec(xml)) !== null) {
    results.push(m[1].trim());
  }
  return results;
}
