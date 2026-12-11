/**
 * SSTV 频谱分析器页面
 * 由 router_map.json 按名称 sstvspectrum 推入
 */
import { spectrum_analyzer } from './sstv/SpectrumAnalyzer';

@Builder
export function SstvSpectrumBuilder() {
  spectrum_analyzer()
}
