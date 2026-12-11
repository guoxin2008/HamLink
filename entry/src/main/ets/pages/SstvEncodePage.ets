/**
 * SSTV 全模式编码器页面（Martin/Scottie/Robot/Wrasse/Pasokon/PD）
 * 由 router_map.json 按名称 sstvencode 推入
 */
import { sstv_full } from './sstv/SSTVAudioGenerator';

@Builder
export function SstvEncodeBuilder() {
  sstv_full()
}
