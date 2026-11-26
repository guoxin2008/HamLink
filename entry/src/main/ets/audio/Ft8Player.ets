/**
 * FT8 音频播放器：以 12kHz 采样率流式播放原生层生成的 PCM 波形
 */
import { audio } from '@kit.AudioKit';

const SAMPLE_RATE: number = 12000;

export class Ft8Player {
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

  /** 播放一段完整的 FT8 波形（s16le / 单声道 / 12kHz） */
  async play(pcm: ArrayBuffer): Promise<void> {
    if (this.busy) {
      return;
    }
    const r = await this.ensureRenderer();
    this.busy = true;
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
      // 等待缓冲区播完
      const elapsed = Date.now() - startAt;
      const remain = durationMs - elapsed + 300;
      if (remain > 0) {
        await this.sleep(remain);
      }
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
