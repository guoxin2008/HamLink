/**
 * FT8 音频播放器：以 12kHz 采样率流式播放原生层生成的 PCM 波形
 * 支持 abort() 中断当前播放（用于「停止发射」立即停声）
 */
import { audio } from '@kit.AudioKit';

const SAMPLE_RATE: number = 12000;

export class Ft8Player {
  private renderer: audio.AudioRenderer | null = null;
  private busy: boolean = false;
  private aborted: boolean = false;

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

  /** 播放一段完整的 FT8 波形（s16le / 单声道 / 12kHz） */
  async play(pcm: ArrayBuffer): Promise<void> {
    if (this.busy) {
      return;
    }
    const r = await this.ensureRenderer();
    this.busy = true;
    this.aborted = false;
    const total = pcm.byteLength;
    let offset: number = 0;
    try {
      // 拉模式：渲染器请求数据时按序填充 PCM，剩余空间填 0（静音）
      r.on('writeData', (data: ArrayBuffer) => {
        const dst = new Uint8Array(data);
        const avail: number = total - offset;
        const copy: number = Math.min(dst.length, avail);
        if (copy > 0) {
          dst.set(new Uint8Array(pcm, offset, copy));
        }
        for (let i = copy; i < dst.length; i++) {
          dst[i] = 0;
        }
        offset += copy;
        return audio.AudioDataCallbackResult.VALID;
      });
      const durationMs = total / 2 / SAMPLE_RATE * 1000;
      const startAt = Date.now();
      await r.start();
      // 等待缓冲区播完（可被 abort 打断）
      while (true) {
        const elapsed = Date.now() - startAt;
        const remain = durationMs - elapsed + 300;
        if (this.aborted || remain <= 0) {
          break;
        }
        await this.sleep(Math.min(100, remain));
      }
      await r.stop();
    } finally {
      r.off('writeData');
      this.busy = false;
    }
  }

  /** 中断当前播放（play 的等待循环退出并立即停声） */
  async abort(): Promise<void> {
    this.aborted = true;
    if (this.renderer !== null) {
      try {
        await this.renderer.stop();
      } catch (e) {
        // 未在播放时忽略
      }
    }
  }

  async release(): Promise<void> {
    if (this.renderer !== null) {
      await this.renderer.release();
      this.renderer = null;
    }
  }
}
