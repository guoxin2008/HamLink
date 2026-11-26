/**
 * 音频播放器：用 AudioRenderer 直接生成 PCM 正弦波播放摩尔斯电码
 *
 * 学习提示：这条「按采样率生成 PCM 并写入音频流」的管线，
 * 正是将来做 FT8 编解码（阶段 2）要复用的底层能力。
 */
import { audio } from '@kit.AudioKit';
import { MorseSegment } from '../common/MorseCode';

const SAMPLE_RATE: number = 8000;   // 采样率 8kHz，后续 FT8 也用低采样率
const TONE_FREQ: number = 600;      // 标准侧音 600Hz
const AMP: number = 16000;          // 16bit 音频振幅

export class TonePlayer {
  private renderer: audio.AudioRenderer | null = null;
  private busy: boolean = false;

  private async ensureRenderer(): Promise<audio.AudioRenderer> {
    if (this.renderer === null) {
      const opts: audio.AudioRendererOptions = {
        streamInfo: {
          samplingRate: SAMPLE_RATE,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        rendererInfo: {
          usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
          rendererFlags: 0
        }
      };
      this.renderer = await audio.createAudioRenderer(opts);
    }
    return this.renderer;
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }

  /**
   * 播放一段摩尔斯电码
   * @param segments 摩尔斯音频序列
   * @param unitMs 一个时间单位的毫秒数（WPM 速度 = 1200/unitMs）
   */
  async play(segments: MorseSegment[], unitMs: number): Promise<void> {
    if (this.busy) {
      return;
    }
    // 预生成完整波形（音调 + 静音间隙）
    let totalSamples: number = 0;
    for (const seg of segments) {
      totalSamples += Math.floor(seg.units * unitMs * SAMPLE_RATE / 1000);
    }
    if (totalSamples <= 0) {
      return;
    }
    const r = await this.ensureRenderer();
    this.busy = true;
    const pcm = new Int16Array(totalSamples);
    let pos: number = 0;
    for (const seg of segments) {
      const count: number = Math.floor(seg.units * unitMs * SAMPLE_RATE / 1000);
      if (seg.on) {
        for (let i = 0; i < count; i++) {
          pcm[pos + i] = Math.round(AMP * Math.sin(2 * Math.PI * TONE_FREQ * i / SAMPLE_RATE));
        }
      }
      pos += count;
    }
    let offset: number = 0;
    try {
      // 拉模式：渲染器请求数据时按序填充 PCM，剩余空间填 0（静音）
      r.on('writeData', (data: ArrayBuffer) => {
        const dst = new Uint8Array(data);
        const avail: number = pcm.byteLength - offset;
        const copy: number = Math.min(dst.length, avail);
        if (copy > 0) {
          dst.set(new Uint8Array(pcm.buffer, offset, copy));
        }
        for (let i = copy; i < dst.length; i++) {
          dst[i] = 0;
        }
        offset += copy;
        return audio.AudioDataCallbackResult.VALID;
      });
      await r.start();
      // 等待全部样本播放完（留 200ms 缓冲余量）
      await this.sleep(totalSamples / SAMPLE_RATE * 1000 + 200);
      await r.stop();
    } finally {
      r.off('writeData');
      this.busy = false;
    }
  }

  async release(): Promise<void> {
    if (this.renderer !== null) {
      await this.renderer.release();
      this.renderer = null;
    }
  }
}
