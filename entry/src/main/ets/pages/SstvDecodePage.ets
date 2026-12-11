/**
 * SSTV 解码器页面
 * 由 router_map.json 按名称 sstvdecode 推入
 */
import { sstv_decoder } from './sstv/SSTVDecoder';

@Builder
export function SstvDecodeBuilder() {
  sstv_decoder()
}
