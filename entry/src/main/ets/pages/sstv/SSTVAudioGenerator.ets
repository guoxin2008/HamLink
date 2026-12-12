// SSTVAudioGenerator.ets - 全模式 SSTV 音频生成器
// 基于 Dayton Paper (N7CXI, 2000) 规范实现
// 参考 1.ets 的可靠代码架构

import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import audio from '@ohos.multimedia.audio';
import { PromptAction } from '@kit.ArkUI';

// ==================== 类型定义 ====================

// 通道数据结构
interface ChannelData {
  gData: Uint8Array; // Green通道
  bData: Uint8Array; // Blue通道
  rData: Uint8Array; // Red通道
}

// YUV 通道数据 (用于 Robot/PD 模式)
interface YUVChannelData {
  yData: Uint8Array;  // 亮度
  ryData: Uint8Array; // R-Y
  byData: Uint8Array; // B-Y
}

// YUV 值结构
interface YUVValues {
  y: number;
  ry: number;
  by: number;
}

// 音调生成结果
interface ToneResult {
  sampleIndex: number;
  endPhase: number;
}

// 扫描线生成结果 - 使用类型别名与 ToneResult 保持一致，避免结构性类型问题
type ScanlineResult = ToneResult

// SSTV 模式定义
interface SSTVMode {
  name: string;
  visCode: number;
  width: number;
  height: number;
  scanSequence: string[]; // 扫描顺序，如 ['G', 'B', 'R']
  colorMode: 'RGB' | 'YUV' | 'Monochrome';
  transmissionTime: number; // 秒
}

// ==================== 模式参数定义 (来自 Dayton Paper) ====================

class SSTVModeParams {
  // Martin M1 模式参数
  static readonly MARTIN_M1: SSTVMode = {
    name: 'Martin M1',
    visCode: 0x2C, // 44
    width: 320,
    height: 256,
    scanSequence: ['G', 'B', 'R'],
    colorMode: 'RGB',
    transmissionTime: 114.3
  };

  static readonly MARTIN_M1_LINES: number = 256;
  static readonly MARTIN_M1_WIDTH: number = 320;
  static readonly MARTIN_M1_SYNC_PULSE_FREQ: number = 1200;
  static readonly MARTIN_M1_SYNC_PORCH_FREQ: number = 1500;
  static readonly MARTIN_M1_SEPARATOR_PULSE_FREQ: number = 1500;
  static readonly MARTIN_M1_SYNC_PULSE_DURATION: number = 4.862;
  static readonly MARTIN_M1_SYNC_PORCH_DURATION: number = 0.572;
  static readonly MARTIN_M1_SEPARATOR_PULSE_DURATION: number = 0.572;
  static readonly MARTIN_M1_CHANNEL_SCAN_DURATION: number = 146.432;

  // Martin M2 模式参数
  static readonly MARTIN_M2: SSTVMode = {
    name: 'Martin M2',
    visCode: 0x28, // 40
    width: 320,
    height: 256,
    scanSequence: ['G', 'B', 'R'],
    colorMode: 'RGB',
    transmissionTime: 58.06
  };

  static readonly MARTIN_M2_CHANNEL_SCAN_DURATION: number = 73.216;

  // Scottie 1 模式参数
  static readonly SCOTTIE_1: SSTVMode = {
    name: 'Scottie 1',
    visCode: 0x3C, // 60
    width: 320,
    height: 256,
    scanSequence: ['G', 'B', 'R'],
    colorMode: 'RGB',
    transmissionTime: 109.6
  };

  static readonly SCOTTIE_1_STARTING_SYNC_DURATION: number = 9.0;
  static readonly SCOTTIE_1_SEPARATOR_DURATION: number = 1.5;
  static readonly SCOTTIE_1_SYNC_DURATION: number = 9.0;
  static readonly SCOTTIE_1_CHANNEL_SCAN_DURATION: number = 138.240;

  // Scottie 2 模式参数
  static readonly SCOTTIE_2: SSTVMode = {
    name: 'Scottie 2',
    visCode: 0x38, // 56
    width: 320,
    height: 256,
    scanSequence: ['G', 'B', 'R'],
    colorMode: 'RGB',
    transmissionTime: 71.1
  };

  static readonly SCOTTIE_2_CHANNEL_SCAN_DURATION: number = 88.064;

  // Scottie DX 模式参数
  static readonly SCOTTIE_DX: SSTVMode = {
    name: 'Scottie DX',
    visCode: 0x4C, // 76
    width: 320,
    height: 256,
    scanSequence: ['G', 'B', 'R'],
    colorMode: 'RGB',
    transmissionTime: 268.9
  };

  static readonly SCOTTIE_DX_CHANNEL_SCAN_DURATION: number = 345.6;

  // Robot 36 模式参数
  static readonly ROBOT_36: SSTVMode = {
    name: 'Robot 36',
    visCode: 0x08, // 8
    width: 320,
    height: 240,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 36
  };

  static readonly ROBOT_36_LINES: number = 240;
  static readonly ROBOT_36_WIDTH: number = 320;
  static readonly ROBOT_36_SYNC_DURATION: number = 9.0;
  static readonly ROBOT_36_PORCH_DURATION: number = 3.0;
  static readonly ROBOT_36_Y_SCAN_DURATION: number = 88.0;
  static readonly ROBOT_36_SEPARATOR_DURATION: number = 4.5;
  static readonly ROBOT_36_COLOR_SCAN_DURATION: number = 44.0;

  // Robot 72 模式参数
  static readonly ROBOT_72: SSTVMode = {
    name: 'Robot 72',
    visCode: 0x0C, // 12
    width: 320,
    height: 240,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 72
  };

  static readonly ROBOT_72_Y_SCAN_DURATION: number = 138.0;
  static readonly ROBOT_72_COLOR_SCAN_DURATION: number = 69.0;

  // Wrasse SC2-180 模式参数
  static readonly WRASSE_SC2_180: SSTVMode = {
    name: 'Wrasse SC2-180',
    visCode: 0x37, // 55
    width: 320,
    height: 256,
    scanSequence: ['R', 'G', 'B'],
    colorMode: 'RGB',
    transmissionTime: 182.0
  };

  static readonly WRASSE_SYNC_DURATION: number = 5.5225;
  static readonly WRASSE_PORCH_DURATION: number = 0.500;
  static readonly WRASSE_CHANNEL_SCAN_DURATION: number = 235.0;

  // PD 模式参数
  static readonly PD_50: SSTVMode = {
    name: 'PD 50',
    visCode: 0x5D, // 93
    width: 320,
    height: 256,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 49.7
  };

  static readonly PD_90: SSTVMode = {
    name: 'PD 90',
    visCode: 0x63, // 99
    width: 320,
    height: 256,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 90.0
  };

  static readonly PD_120: SSTVMode = {
    name: 'PD 120',
    visCode: 0x5F, // 95
    width: 640,
    height: 496,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 126.1
  };

  static readonly PD_160: SSTVMode = {
    name: 'PD 160',
    visCode: 0x62, // 98
    width: 512,
    height: 400,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 160.9
  };

  static readonly PD_180: SSTVMode = {
    name: 'PD 180',
    visCode: 0x60, // 96
    width: 640,
    height: 496,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 187.1
  };

  static readonly PD_240: SSTVMode = {
    name: 'PD 240',
    visCode: 0x61, // 97
    width: 640,
    height: 496,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 248.0
  };

  static readonly PD_290: SSTVMode = {
    name: 'PD 290',
    visCode: 0x5E, // 94
    width: 800,
    height: 616,
    scanSequence: ['Y', 'RY', 'BY'],
    colorMode: 'YUV',
    transmissionTime: 288.7
  };

  static readonly PD_SYNC_DURATION: number = 20.0;
  static readonly PD_PORCH_DURATION: number = 2.080;

  // PD 模式扫描时长
  static readonly PD_SCAN_TIMES: Map<string, number> = new Map([
    ['PD50', 91.520],
    ['PD90', 170.240],
    ['PD120', 121.600],
    ['PD160', 195.584],
    ['PD180', 183.040],
    ['PD240', 244.480],
    ['PD290', 228.800]
  ]);

  // 所有可用模式列表
  static readonly ALL_MODES: SSTVMode[] = [
    SSTVModeParams.MARTIN_M1,
    SSTVModeParams.MARTIN_M2,
    SSTVModeParams.SCOTTIE_1,
    SSTVModeParams.SCOTTIE_2,
    SSTVModeParams.SCOTTIE_DX,
    SSTVModeParams.ROBOT_36,
    SSTVModeParams.ROBOT_72,
    SSTVModeParams.WRASSE_SC2_180,
    SSTVModeParams.PD_50,
    SSTVModeParams.PD_90,
    SSTVModeParams.PD_120,
    SSTVModeParams.PD_160,
    SSTVModeParams.PD_180,
    SSTVModeParams.PD_240,
    SSTVModeParams.PD_290
  ];
}

// ==================== 主组件 ====================

@Component
export struct sstv_full {
  private uiContext: UIContext = this.getUIContext();
  private promptAction: PromptAction = this.uiContext.getPromptAction();

  // 状态变量
  @Consume('index') index: NavPathStack;
  @State selectedImage: image.PixelMap | undefined = undefined;
  @State isGenerating: boolean = false;
  @State statusMessage: string = '准备就绪';
  @State selectedMode: SSTVMode = SSTVModeParams.MARTIN_M1;
  @State progress: number = 0;

  // 模式选择器数据
  private modePickerData: TextCascadePickerRangeContent[] = [
    {
      text: 'Martin',
      children: [{ text: 'M1' }, { text: 'M2' }]
    },
    {
      text: 'Scottie',
      children: [{ text: 'S1' }, { text: 'S2' }, { text: 'DX' }]
    },
    {
      text: 'Wrasse',
      children: [{ text: 'SC2-180' }]
    },
    {
      text: 'Robot',
      children: [{ text: '36' }, { text: '72' }]
    },
    {
      text: 'PD',
      children: [
        { text: '50' },
        { text: '90' },
        { text: '120' },
        { text: '160' },
        { text: '180' },
        { text: '240' },
        { text: '290' }
      ]
    }
  ];
  private modeSelectIndex: number[] = [0, 0]; // 默认选中 Martin M1

  // 模式映射表
  private modeMap: Map<string, SSTVMode> = new Map([
    ['Martin-M1', SSTVModeParams.MARTIN_M1],
    ['Martin-M2', SSTVModeParams.MARTIN_M2],
    ['Scottie-S1', SSTVModeParams.SCOTTIE_1],
    ['Scottie-S2', SSTVModeParams.SCOTTIE_2],
    ['Scottie-DX', SSTVModeParams.SCOTTIE_DX],
    ['Wrasse-SC2-180', SSTVModeParams.WRASSE_SC2_180],
    ['Robot-36', SSTVModeParams.ROBOT_36],
    ['Robot-72', SSTVModeParams.ROBOT_72],
    ['PD-50', SSTVModeParams.PD_50],
    ['PD-90', SSTVModeParams.PD_90],
    ['PD-120', SSTVModeParams.PD_120],
    ['PD-160', SSTVModeParams.PD_160],
    ['PD-180', SSTVModeParams.PD_180],
    ['PD-240', SSTVModeParams.PD_240],
    ['PD-290', SSTVModeParams.PD_290]
  ]);

  // 音频渲染器及相关状态
  private audioRenderer: audio.AudioRenderer | null = null;
  private fullPcmData: ArrayBuffer | null = null;
  private pcmDataOffset: number = 0;
  private isPlaybackComplete: boolean = false;
  private allDataProvided: boolean = false;

  // ==================== 音频初始化 ====================

  private async initAudioRenderer(): Promise<void> {
    try {
      const audioStreamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_44100,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };

      const audioRendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };

      const audioRendererOptions: audio.AudioRendererOptions = {
        streamInfo: audioStreamInfo,
        rendererInfo: audioRendererInfo
      };

      this.audioRenderer = await audio.createAudioRenderer(audioRendererOptions);
      this.statusMessage = '音频设备就绪';
    } catch (err) {
      console.error('初始化音频渲染器失败:', err);
      this.statusMessage = '音频初始化失败';
    }
  }

  // ==================== 图片选择 ====================

  async getPictureFromAlbum(): Promise<void> {
    try {
      this.statusMessage = '正在选择图片...';

      const PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      PhotoSelectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      PhotoSelectOptions.maxSelectNumber = 1;

      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const photoSelectResult: photoAccessHelper.PhotoSelectResult = await photoPicker.select(PhotoSelectOptions);

      if (photoSelectResult.photoUris.length === 0) {
        throw new Error('未选择图片');
      }

      const imageUri: string = photoSelectResult.photoUris[0];

      const file = fs.openSync(imageUri, fs.OpenMode.READ_ONLY);
      const fileSize: number = fs.statSync(file.fd).size;
      const buffer: ArrayBuffer = new ArrayBuffer(fileSize);
      fs.readSync(file.fd, buffer);
      fs.closeSync(file);

      const imageSource = image.createImageSource(buffer);
      this.selectedImage = await imageSource.createPixelMap({
        desiredSize: { width: this.selectedMode.width, height: this.selectedMode.height }
      });

      this.statusMessage = '图片已选择，准备生成音频';
    } catch (error) {
      console.error("选择图片失败:", error);
      this.promptAction.showToast({ message: '选择图片失败', duration: 2000 });
      this.statusMessage = '选择图片失败';
    }
  }

  // ==================== 频率查找表 ====================

  private createFrequencyLUT(): number[] {
    const lut: number[] = [];
    for (let i = 0; i < 256; i++) {
      lut[i] = Math.round(1500 + (i * 800 / 255));
    }
    return lut;
  }

  // ==================== 核心音频生成函数 (来自 1.ets) ====================

  private generateTone(
    frequency: number,
    durationMs: number,
    sampleRate: number,
    outputBuffer: DataView,
    sampleOffset: number,
    startPhase: number = 0
  ): ToneResult {
    const samples = Math.round(durationMs * sampleRate / 1000);
    const angularFreq = 2 * Math.PI * frequency;
    const sampleInterval = 1 / sampleRate;
    const amplitude = 0.6 * 32767;

    let phase = startPhase;
    let currentSample = sampleOffset;

    for (let i = 0; i < samples; i++) {
      const bufferIndex = currentSample * 2;
      if (bufferIndex + 1 >= outputBuffer.byteLength) {
        console.warn(`[SSTV] 音调生成警告：缓冲区即将满`);
        break;
      }

      const sampleValue = amplitude * Math.sin(phase);
      outputBuffer.setInt16(bufferIndex, sampleValue, true);

      phase += angularFreq * sampleInterval;
      if (phase > 2 * Math.PI) {
        phase -= 2 * Math.PI;
      }
      currentSample++;
    }

    return {
      sampleIndex: currentSample,
      endPhase: phase
    };
  }

  private generateScanlineExact(
    pixels: Uint8Array,
    totalDurationMs: number,
    sampleRate: number,
    outputBuffer: DataView,
    sampleOffset: number,
    frequencyLUT: number[],
    startPhase: number = 0
  ): ScanlineResult {
    const samplesTotal = Math.round(totalDurationMs * sampleRate / 1000);
    const amplitude = 0.6 * 32767;
    const sampleInterval = 1 / sampleRate;
    const pixelCount = pixels.length;

    let phase = startPhase;
    let currentSample = sampleOffset;
    let samplesGenerated = 0;

    for (let i = 0; i < pixelCount; i++) {
      const idealSamples = (i + 1) * samplesTotal / pixelCount;
      const currentSamples = Math.round(idealSamples - samplesGenerated);
      if (currentSamples <= 0) continue;

      const pixelValue = pixels[i];
      const freq = frequencyLUT[Math.max(0, Math.min(255, pixelValue))];
      const angularFreq = 2 * Math.PI * freq;

      for (let j = 0; j < currentSamples; j++) {
        const bufferIndex = currentSample * 2;
        if (bufferIndex + 1 >= outputBuffer.byteLength) break;

        const sampleValue = amplitude * Math.sin(phase);
        outputBuffer.setInt16(bufferIndex, sampleValue, true);

        phase += angularFreq * sampleInterval;
        if (phase > 2 * Math.PI) phase -= 2 * Math.PI;

        currentSample++;
        samplesGenerated++;
      }
    }

    if (samplesGenerated < samplesTotal) {
      const remaining = samplesTotal - samplesGenerated;
      const lastFreq = frequencyLUT[Math.max(0, Math.min(255, pixels[pixelCount - 1]))];
      const angularFreq = 2 * Math.PI * lastFreq;
      for (let j = 0; j < remaining; j++) {
        const bufferIndex = currentSample * 2;
        if (bufferIndex + 1 >= outputBuffer.byteLength) break;

        const sampleValue = amplitude * Math.sin(phase);
        outputBuffer.setInt16(bufferIndex, sampleValue, true);

        phase += angularFreq * sampleInterval;
        if (phase > 2 * Math.PI) phase -= 2 * Math.PI;

        currentSample++;
        samplesGenerated++;
      }
    }

    return {
      sampleIndex: currentSample,
      endPhase: phase
    };
  }

  // ==================== 像素数据处理 ====================

  private async getPixelData(pixelMap: image.PixelMap): Promise<Uint8Array> {
    try {
      const imageInfo = await pixelMap.getImageInfo();
      const imageWidth: number = imageInfo.size.width;
      const imageHeight: number = imageInfo.size.height;
      const pixelBytes = new Uint8Array(imageWidth * imageHeight * 4);

      await pixelMap.readPixelsToBuffer(pixelBytes.buffer);

      console.log(`[SSTV] 图像尺寸: ${imageWidth}x${imageHeight}`);
      return pixelBytes;
    } catch (error) {
      console.error(`[SSTV] 获取像素数据失败: ${(error as Error).message}`);
      return new Uint8Array();
    }
  }

  private extractChannelsRGB(
    pixelBytes: Uint8Array,
    imgWidth: number,
    targetWidth: number,
    targetHeight: number
  ): ChannelData {
    const gData: Uint8Array = new Uint8Array(targetWidth * targetHeight);
    const bData: Uint8Array = new Uint8Array(targetWidth * targetHeight);
    const rData: Uint8Array = new Uint8Array(targetWidth * targetHeight);

    for (let y = 0; y < targetHeight; y++) {
      for (let x = 0; x < targetWidth; x++) {
        const offset = (y * imgWidth + x) * 4;
        if (offset + 2 < pixelBytes.length) {
          rData[y * targetWidth + x] = pixelBytes[offset];
          gData[y * targetWidth + x] = pixelBytes[offset + 1];
          bData[y * targetWidth + x] = pixelBytes[offset + 2];
        }
      }
    }

    const result: ChannelData = { gData: gData, bData: bData, rData: rData };
    return result;
  }

  // RGB 转 YUV (用于 Robot/PD 模式)
  private convertRGBtoYUV(r: number, g: number, b: number): YUVValues {
    // ITU BT. Rec. 601 标准
    const y = 16.0 + (0.003906 * ((65.738 * r) + (129.057 * g) + (25.064 * b)));
    const ry = 128.0 + (0.003906 * ((112.439 * r) + (-94.154 * g) + (-18.285 * b)));
    const by = 128.0 + (0.003906 * ((-37.945 * r) + (-74.494 * g) + (112.439 * b)));

    const yVal = Math.max(0, Math.min(255, y));
    const ryVal = Math.max(0, Math.min(255, ry));
    const byVal = Math.max(0, Math.min(255, by));

    const result: YUVValues = { y: yVal, ry: ryVal, by: byVal };
    return result;
  }

  private extractChannelsYUV(
    pixelBytes: Uint8Array,
    imgWidth: number,
    imgHeight: number,
    targetWidth: number,
    targetHeight: number,
    halfWidthChroma: boolean = false
  ): YUVChannelData {
    const yData: Uint8Array = new Uint8Array(targetWidth * targetHeight);
    // 色差通道可能是半宽度（PD/Robot 模式）
    const chromaWidth = halfWidthChroma ? Math.ceil(targetWidth / 2) : targetWidth;
    const ryData: Uint8Array = new Uint8Array(chromaWidth * targetHeight);
    const byData: Uint8Array = new Uint8Array(chromaWidth * targetHeight);

    for (let y = 0; y < targetHeight; y++) {
      for (let x = 0; x < targetWidth; x++) {
        const offset = (y * imgWidth + x) * 4;
        if (offset + 2 < pixelBytes.length) {
          const r = pixelBytes[offset];
          const g = pixelBytes[offset + 1];
          const b = pixelBytes[offset + 2];

          const yuv = this.convertRGBtoYUV(r, g, b);
          yData[y * targetWidth + x] = yuv.y;

          // 色差通道：如果是半宽度模式，每两个像素取一个值
          if (halfWidthChroma) {
            if (x % 2 === 0) {
              const chromaX = x / 2;
              ryData[y * chromaWidth + chromaX] = yuv.ry;
              byData[y * chromaWidth + chromaX] = yuv.by;
            }
          } else {
            ryData[y * targetWidth + x] = yuv.ry;
            byData[y * targetWidth + x] = yuv.by;
          }
        }
      }
    }

    return { yData, ryData, byData };
  }

  // ==================== VIS 头生成 ====================

  private generateVISHeader(
    visCode: number,
    sampleRate: number,
    outputBuffer: DataView,
    sampleOffset: number,
    startPhase: number = 0
  ): ToneResult {
    let sampleIndex = sampleOffset;
    let currentPhase = startPhase;
    let toneResult: ToneResult;

    // 1900Hz @ 300ms (Leader tone)
    toneResult = this.generateTone(1900, 300, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1200Hz @ 10ms (Break)
    toneResult = this.generateTone(1200, 10, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1900Hz @ 300ms (Leader tone)
    toneResult = this.generateTone(1900, 300, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1200Hz @ 30ms (VIS start bit)
    toneResult = this.generateTone(1200, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 7-bit VIS 数据 (LSB first)
    const vis7bitData = visCode & 0x7F;
    let parityCount = 0;

    for (let i = 0; i < 7; i++) {
      parityCount += (vis7bitData >> i) & 1;
    }

    for (let i = 0; i < 7; i++) {
      const bit: number = (vis7bitData >> i) & 1;
      const freq: number = bit ? 1300 : 1100;
      toneResult = this.generateTone(freq, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
      sampleIndex = toneResult.sampleIndex;
      currentPhase = toneResult.endPhase;
    }

    // 偶校验位
    const parityBit = parityCount % 2 === 0 ? 1 : 0;
    const parityFreq = parityBit ? 1300 : 1100;
    toneResult = this.generateTone(parityFreq, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // VIS 停止位
    toneResult = this.generateTone(1200, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    return { sampleIndex, endPhase: currentPhase };
  }

  // ==================== Martin M1/M2 模式生成 ====================

  private async generateMartinAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    const isM2 = mode.name === 'Martin M2';
    const scanDuration = isM2
      ? SSTVModeParams.MARTIN_M2_CHANNEL_SCAN_DURATION
      : SSTVModeParams.MARTIN_M1_CHANNEL_SCAN_DURATION;

    const visDurationMs = 910;
    const lineDurationMs =
      SSTVModeParams.MARTIN_M1_SYNC_PULSE_DURATION +
      SSTVModeParams.MARTIN_M1_SYNC_PORCH_DURATION +
      scanDuration +
      SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION +
      scanDuration +
      SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION +
      scanDuration +
      SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION;

    const totalDurationMs = visDurationMs + lineDurationMs * SSTVModeParams.MARTIN_M1_LINES;
    const totalSamples = Math.round(totalDurationMs * sampleRate / 1000);

    const buffer: ArrayBuffer = new ArrayBuffer(totalSamples * 2);
    const view: DataView = new DataView(buffer);

    const pixelBytes: Uint8Array = await this.getPixelData(pixelMap);
    const imageInfo = await pixelMap.getImageInfo();

    const channelData: ChannelData = this.extractChannelsRGB(
      pixelBytes,
      imageInfo.size.width,
      mode.width,
      mode.height
    );

    const frequencyLUT: number[] = this.createFrequencyLUT();

    // 生成 VIS 头
    let result = this.generateVISHeader(mode.visCode, sampleRate, view, 0, 0);
    let sampleIndex = result.sampleIndex;
    let currentPhase = result.endPhase;

    // 逐行生成
    for (let line = 0; line < mode.height; line++) {
      if (line % 20 === 0) {
        this.progress = Math.floor((line / mode.height) * 100);
        console.log(`[SSTV] ${mode.name} 处理行:${line}/${mode.height}`);
      }

      // 同步脉冲
      result = this.generateTone(
        SSTVModeParams.MARTIN_M1_SYNC_PULSE_FREQ,
        SSTVModeParams.MARTIN_M1_SYNC_PULSE_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 同步前沿
      result = this.generateTone(
        SSTVModeParams.MARTIN_M1_SYNC_PORCH_FREQ,
        SSTVModeParams.MARTIN_M1_SYNC_PORCH_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Green 扫描
      const gLineSlice = channelData.gData.slice(line * mode.width, (line + 1) * mode.width);
      const gLine = new Uint8Array(gLineSlice);
      result = this.generateScanlineExact(gLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 分隔脉冲
      result = this.generateTone(
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_FREQ,
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Blue 扫描
      const bLineSlice = channelData.bData.slice(line * mode.width, (line + 1) * mode.width);
      const bLine = new Uint8Array(bLineSlice);
      result = this.generateScanlineExact(bLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 分隔脉冲
      result = this.generateTone(
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_FREQ,
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Red 扫描
      const rLineSlice = channelData.rData.slice(line * mode.width, (line + 1) * mode.width);
      const rLine = new Uint8Array(rLineSlice);
      result = this.generateScanlineExact(rLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 分隔脉冲
      result = this.generateTone(
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_FREQ,
        SSTVModeParams.MARTIN_M1_SEPARATOR_PULSE_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;
    }

    this.progress = 100;
    return buffer;
  }

  // ==================== Scottie 1/2/DX 模式生成 ====================

  private async generateScottieAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    let scanDuration: number;
    switch (mode.name) {
      case 'Scottie 1':
        scanDuration = SSTVModeParams.SCOTTIE_1_CHANNEL_SCAN_DURATION;
        break;
      case 'Scottie 2':
        scanDuration = SSTVModeParams.SCOTTIE_2_CHANNEL_SCAN_DURATION;
        break;
      case 'Scottie DX':
        scanDuration = SSTVModeParams.SCOTTIE_DX_CHANNEL_SCAN_DURATION;
        break;
      default:
        scanDuration = SSTVModeParams.SCOTTIE_1_CHANNEL_SCAN_DURATION;
    }

    const visDurationMs = 910;
    const lineDurationMs =
      SSTVModeParams.SCOTTIE_1_STARTING_SYNC_DURATION +
      SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION +
      scanDuration +
      SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION +
      scanDuration +
      SSTVModeParams.SCOTTIE_1_SYNC_DURATION +
      SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION +
      scanDuration;

    const totalDurationMs = visDurationMs + lineDurationMs * mode.height;
    const totalSamples = Math.round(totalDurationMs * sampleRate / 1000);

    const buffer: ArrayBuffer = new ArrayBuffer(totalSamples * 2);
    const view: DataView = new DataView(buffer);

    const pixelBytes: Uint8Array = await this.getPixelData(pixelMap);
    const imageInfo = await pixelMap.getImageInfo();

    const channelData: ChannelData = this.extractChannelsRGB(
      pixelBytes,
      imageInfo.size.width,
      mode.width,
      mode.height
    );

    const frequencyLUT: number[] = this.createFrequencyLUT();

    // 生成 VIS 头
    let result = this.generateVISHeader(mode.visCode, sampleRate, view, 0, 0);
    let sampleIndex = result.sampleIndex;
    let currentPhase = result.endPhase;

    // 逐行生成
    for (let line = 0; line < mode.height; line++) {
      if (line % 20 === 0) {
        this.progress = Math.floor((line / mode.height) * 100);
        console.log(`[SSTV] ${mode.name} 处理行:${line}/${mode.height}`);
      }

      // 第一行有特殊的起始同步脉冲
      if (line === 0) {
        result = this.generateTone(
          1200, SSTVModeParams.SCOTTIE_1_STARTING_SYNC_DURATION,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;
      }

      // 分隔脉冲
      result = this.generateTone(
        1500, SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Green 扫描
      const gLineSlice2 = channelData.gData.slice(line * mode.width, (line + 1) * mode.width);
      const gLine2 = new Uint8Array(gLineSlice2);
      result = this.generateScanlineExact(gLine2, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 分隔脉冲
      result = this.generateTone(
        1500, SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Blue 扫描
      const bLineSlice2 = channelData.bData.slice(line * mode.width, (line + 1) * mode.width);
      const bLine2 = new Uint8Array(bLineSlice2);
      result = this.generateScanlineExact(bLine2, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 同步脉冲 (Scottie 特有：在 Blue 和 Red 之间)
      result = this.generateTone(
        1200, SSTVModeParams.SCOTTIE_1_SYNC_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 同步前沿
      result = this.generateTone(
        1500, SSTVModeParams.SCOTTIE_1_SEPARATOR_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Red 扫描
      const rLineSlice2 = channelData.rData.slice(line * mode.width, (line + 1) * mode.width);
      const rLine2 = new Uint8Array(rLineSlice2);
      result = this.generateScanlineExact(rLine2, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;
    }

    this.progress = 100;
    return buffer;
  }

  // ==================== Wrasse SC2-180 模式生成 ====================
  // Wrasse 使用特殊的头部格式，不是标准 VIS 头

  private generateWrasseHeader(
    sampleRate: number,
    outputBuffer: DataView,
    sampleOffset: number,
    startPhase: number = 0
  ): ToneResult {
    let sampleIndex = sampleOffset;
    let currentPhase = startPhase;
    let toneResult: ToneResult;

    // Wrasse 头部: 1900Hz @ 100ms (启动音)
    toneResult = this.generateTone(1900, 100, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1200Hz @ 10ms (Break)
    toneResult = this.generateTone(1200, 10, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1900Hz @ 100ms (启动音重复)
    toneResult = this.generateTone(1900, 100, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // 1200Hz @ 30ms (VIS 起始位)
    toneResult = this.generateTone(1200, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // VIS 代码 0x37 (55) - LSB 先传
    // 0x37 = 0b0110111
    const visCode = 0x37;
    let parityCount = 0;
    for (let i = 0; i < 7; i++) {
      parityCount += (visCode >> i) & 1;
    }

    for (let i = 0; i < 7; i++) {
      const bit = (visCode >> i) & 1;
      const freq = bit ? 1300 : 1100;
      toneResult = this.generateTone(freq, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
      sampleIndex = toneResult.sampleIndex;
      currentPhase = toneResult.endPhase;
    }

    // 偶校验位
    const parityBit = parityCount % 2 === 0 ? 1 : 0;
    const parityFreq = parityBit ? 1300 : 1100;
    toneResult = this.generateTone(parityFreq, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    // VIS 停止位
    toneResult = this.generateTone(1200, 30, sampleRate, outputBuffer, sampleIndex, currentPhase);
    sampleIndex = toneResult.sampleIndex;
    currentPhase = toneResult.endPhase;

    return { sampleIndex, endPhase: currentPhase };
  }

  private async generateWrasseAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    // Wrasse SC2-180: 320x256，但扫描线结构特殊
    // 根据 Dayton Paper，Wrasse 实际使用 320x256 的分辨率
    const wrasseWidth = 320;
    const wrasseHeight = 256;

    const headerDurationMs = 500; // Wrasse 头部约 500ms
    const lineDurationMs =
      SSTVModeParams.WRASSE_SYNC_DURATION +
      SSTVModeParams.WRASSE_PORCH_DURATION +
      3 * SSTVModeParams.WRASSE_CHANNEL_SCAN_DURATION;

    const totalDurationMs = headerDurationMs + lineDurationMs * wrasseHeight;
    const totalSamples = Math.round(totalDurationMs * sampleRate / 1000);

    const buffer: ArrayBuffer = new ArrayBuffer(totalSamples * 2);
    const view: DataView = new DataView(buffer);

    const pixelBytes: Uint8Array = await this.getPixelData(pixelMap);
    const imageInfo = await pixelMap.getImageInfo();

    // 使用 Wrasse 特定的分辨率进行通道提取
    const channelData: ChannelData = this.extractChannelsRGB(
      pixelBytes,
      imageInfo.size.width,
      wrasseWidth,
      wrasseHeight
    );

    const frequencyLUT: number[] = this.createFrequencyLUT();

    // 生成 Wrasse 特殊头部
    let result = this.generateWrasseHeader(sampleRate, view, 0, 0);
    let sampleIndex = result.sampleIndex;
    let currentPhase = result.endPhase;

    // 逐行生成
    for (let line = 0; line < wrasseHeight; line++) {
      if (line % 20 === 0) {
        this.progress = Math.floor((line / wrasseHeight) * 100);
        console.log(`[SSTV] ${mode.name} 处理行:${line}/${wrasseHeight}`);
      }

      // 同步脉冲
      result = this.generateTone(
        1200, SSTVModeParams.WRASSE_SYNC_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // 前沿
      result = this.generateTone(
        1500, SSTVModeParams.WRASSE_PORCH_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Red 扫描 (Wrasse 顺序是 R->G->B)
      const rLineSlice3 = channelData.rData.slice(line * wrasseWidth, (line + 1) * wrasseWidth);
      const rLine3 = new Uint8Array(rLineSlice3);
      result = this.generateScanlineExact(rLine3, SSTVModeParams.WRASSE_CHANNEL_SCAN_DURATION, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Green 扫描
      const gLineSlice3 = channelData.gData.slice(line * wrasseWidth, (line + 1) * wrasseWidth);
      const gLine3 = new Uint8Array(gLineSlice3);
      result = this.generateScanlineExact(gLine3, SSTVModeParams.WRASSE_CHANNEL_SCAN_DURATION, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // Blue 扫描
      const bLineSlice3 = channelData.bData.slice(line * wrasseWidth, (line + 1) * wrasseWidth);
      const bLine3 = new Uint8Array(bLineSlice3);
      result = this.generateScanlineExact(bLine3, SSTVModeParams.WRASSE_CHANNEL_SCAN_DURATION, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;
    }

    this.progress = 100;
    return buffer;
  }

  // ==================== Robot 36/72 模式生成 ====================
  // Robot 模式使用 YUV 色彩空间
  // Robot 36: 偶数行 Y+R-Y, 奇数行 Y+B-Y (色差隔行交替)
  // Robot 72: 每行 Y+R-Y+B-Y
  //
  // 根据 Dayton Paper，Robot 36 的时序:
  // 偶数行: Sync(9ms,1200) -> Porch(3ms,1500) -> Y(88ms) -> Sep(4.5ms,1500) -> Porch(1.5ms,1900) -> R-Y(44ms)
  // 奇数行: Sync(9ms,1200) -> Porch(3ms,1500) -> Y(88ms) -> Sep(4.5ms,2300) -> Porch(1.5ms,1900) -> B-Y(44ms)
  //
  // Robot 72 的时序:
  // Sync(9ms,1200) -> Porch(3ms,1500) -> Y(138ms) -> Sep(4.5ms,1500) -> Porch(1.5ms,1900) -> R-Y(69ms) -> Sep(4.5ms,2300) -> Porch(1.5ms,1500) -> B-Y(69ms)

  private async generateRobotAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    const isRobot36 = mode.name === 'Robot 36';
    const yScanDuration = isRobot36
      ? SSTVModeParams.ROBOT_36_Y_SCAN_DURATION
      : SSTVModeParams.ROBOT_72_Y_SCAN_DURATION;
    const colorScanDuration = isRobot36
      ? SSTVModeParams.ROBOT_36_COLOR_SCAN_DURATION
      : SSTVModeParams.ROBOT_72_COLOR_SCAN_DURATION;

    const visDurationMs = 910;

    const totalDurationMs = visDurationMs + mode.transmissionTime * 1000;
    const totalSamples = Math.round(totalDurationMs * sampleRate / 1000);

    const buffer: ArrayBuffer = new ArrayBuffer(totalSamples * 2);
    const view: DataView = new DataView(buffer);

    const pixelBytes: Uint8Array = await this.getPixelData(pixelMap);
    const imageInfo = await pixelMap.getImageInfo();

    // Robot 模式使用半宽度色差通道
    const chromaWidth = Math.ceil(mode.width / 2);
    const channelData: YUVChannelData = this.extractChannelsYUV(
      pixelBytes,
      imageInfo.size.width,
      imageInfo.size.height,
      mode.width,
      mode.height,
      true // 使用半宽度色差
    );

    const frequencyLUT: number[] = this.createFrequencyLUT();

    // 生成 VIS 头
    let result = this.generateVISHeader(mode.visCode, sampleRate, view, 0, 0);
    let sampleIndex = result.sampleIndex;
    let currentPhase = result.endPhase;

    // 逐行生成
    for (let line = 0; line < mode.height; line++) {
      if (line % 20 === 0) {
        this.progress = Math.floor((line / mode.height) * 100);
        console.log(`[SSTV] ${mode.name} 处理行:${line}/${mode.height}`);
      }

      // (1) 同步脉冲 9ms @ 1200Hz
      result = this.generateTone(
        1200, SSTVModeParams.ROBOT_36_SYNC_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (2) 前沿 Porch 3ms @ 1500Hz
      result = this.generateTone(
        1500, SSTVModeParams.ROBOT_36_PORCH_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (3) Y (亮度) 扫描 - 全行宽度
      const yLineSlice = channelData.yData.slice(line * mode.width, (line + 1) * mode.width);
      const yLine = new Uint8Array(yLineSlice);
      result = this.generateScanlineExact(yLine, yScanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      if (isRobot36) {
        // Robot 36: 偶数行和奇数行有不同的分隔脉冲频率
        const isEvenLine = (line % 2) === 0;

        // (4) 分隔脉冲 - 偶数行 1500Hz，奇数行 2300Hz
        const separatorFreq = isEvenLine ? 1500 : 2300;
        result = this.generateTone(
          separatorFreq, SSTVModeParams.ROBOT_36_SEPARATOR_DURATION,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (5) Porch 1.5ms @ 1900Hz
        result = this.generateTone(
          1900, 1.5,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (6) 色差扫描 - 偶数行 R-Y，奇数行 B-Y
        if (isEvenLine) {
          // 偶数行: R-Y 扫描 (使用当前行和下一行的平均)
          const ryLineSlice = channelData.ryData.slice(line * chromaWidth, (line + 1) * chromaWidth);
          const ryLine = new Uint8Array(ryLineSlice);
          result = this.generateScanlineExact(ryLine, colorScanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
        } else {
          // 奇数行: B-Y 扫描
          const byLineSlice = channelData.byData.slice(line * chromaWidth, (line + 1) * chromaWidth);
          const byLine = new Uint8Array(byLineSlice);
          result = this.generateScanlineExact(byLine, colorScanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
        }
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;
      } else {
        // Robot 72: 每行都发 R-Y 和 B-Y
        // (4) 分隔脉冲 4.5ms @ 1500Hz
        result = this.generateTone(
          1500, SSTVModeParams.ROBOT_36_SEPARATOR_DURATION,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (5) Porch 1.5ms @ 1900Hz
        result = this.generateTone(
          1900, 1.5,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (6) R-Y 扫描
        const ryLineSlice = channelData.ryData.slice(line * chromaWidth, (line + 1) * chromaWidth);
        const ryLine = new Uint8Array(ryLineSlice);
        result = this.generateScanlineExact(ryLine, colorScanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (7) 分隔脉冲 4.5ms @ 2300Hz
        result = this.generateTone(
          2300, SSTVModeParams.ROBOT_36_SEPARATOR_DURATION,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (8) Porch 1.5ms @ 1500Hz
        result = this.generateTone(
          1500, 1.5,
          sampleRate, view, sampleIndex, currentPhase
        );
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;

        // (9) B-Y 扫描
        const byLineSlice = channelData.byData.slice(line * chromaWidth, (line + 1) * chromaWidth);
        const byLine = new Uint8Array(byLineSlice);
        result = this.generateScanlineExact(byLine, colorScanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
        sampleIndex = result.sampleIndex;
        currentPhase = result.endPhase;
      }
    }

    this.progress = 100;
    return buffer;
  }

  // ==================== PD 模式生成 ====================
  // PD 模式使用 YUV 色彩空间
  // 根据 Dayton Paper: 两行一组，结构为:
  // Sync(20ms,1200) + Porch(2.08ms,1500) + Y(奇数行) + R-Y(两行平均) + B-Y(两行平均) + Y(偶数行)
  //
  // 注意: PD 模式的 Y/R-Y/B-Y 扫描时长是相同的 (与 Robot 不同)
  // 色差通道是半宽度，但扫描时长与 Y 相同

  private async generatePDAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    // 根据模式确定 Y/R-Y/B-Y 扫描时长
    // 根据 Dayton Paper，所有 PD 模式的 Y/R-Y/B-Y 扫描时长相同
    let scanDuration: number;
    switch (mode.name) {
      case 'PD 50': scanDuration = 91.520; break;
      case 'PD 90': scanDuration = 170.240; break;
      case 'PD 120': scanDuration = 121.600; break;
      case 'PD 160': scanDuration = 195.584; break;
      case 'PD 180': scanDuration = 183.040; break;
      case 'PD 240': scanDuration = 244.480; break;
      case 'PD 290': scanDuration = 228.800; break;
      default: scanDuration = 170.240;
    }

    const visDurationMs = 910;
    // PD 模式: 两行一组
    // 结构: Sync(20ms)+Porch(2.08ms)+Y(91.52ms)+R-Y(91.52ms)+B-Y(91.52ms)+Y(91.52ms)
    const twoLineDurationMs =
      SSTVModeParams.PD_SYNC_DURATION +      // 20ms
      SSTVModeParams.PD_PORCH_DURATION +     // 2.08ms
      scanDuration + // Y (odd line)
      scanDuration + // R-Y (averaged for two lines)
      scanDuration + // B-Y (averaged for two lines)
      scanDuration;  // Y (even line)

    // 总行数必须是偶数
    const effectiveHeight = Math.floor(mode.height / 2) * 2;
    const totalDurationMs = visDurationMs + twoLineDurationMs * (effectiveHeight / 2);
    const totalSamples = Math.round(totalDurationMs * sampleRate / 1000);

    console.log(`[SSTV] PD 模式: ${mode.name}, 扫描时长: ${scanDuration}ms, 总行数: ${effectiveHeight}, 总时长: ${totalDurationMs}ms`);

    const buffer: ArrayBuffer = new ArrayBuffer(totalSamples * 2);
    const view: DataView = new DataView(buffer);

    const pixelBytes: Uint8Array = await this.getPixelData(pixelMap);
    const imageInfo = await pixelMap.getImageInfo();

    // PD 模式使用半宽度色差通道
    const chromaWidth = Math.ceil(mode.width / 2);
    const channelData: YUVChannelData = this.extractChannelsYUV(
      pixelBytes,
      imageInfo.size.width,
      imageInfo.size.height,
      mode.width,
      mode.height,
      true // 使用半宽度色差
    );

    const frequencyLUT: number[] = this.createFrequencyLUT();

    // 生成 VIS 头
    let result = this.generateVISHeader(mode.visCode, sampleRate, view, 0, 0);
    let sampleIndex = result.sampleIndex;
    let currentPhase = result.endPhase;

    // PD 模式: 两行一组处理
    for (let linePair = 0; linePair < effectiveHeight / 2; linePair++) {
      const oddLine = linePair * 2; // 奇数行 (0-indexed)
      const evenLine = oddLine + 1; // 偶数行

      if (linePair % 10 === 0) {
        this.progress = Math.floor((linePair * 2 / effectiveHeight) * 100);
        console.log(`[SSTV] ${mode.name} 处理行组:${linePair}/${effectiveHeight / 2}`);
      }

      // (1) 同步脉冲 20ms @ 1200Hz
      result = this.generateTone(
        1200, SSTVModeParams.PD_SYNC_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (2) 前沿 porch 2.08ms @ 1500Hz
      result = this.generateTone(
        1500, SSTVModeParams.PD_PORCH_DURATION,
        sampleRate, view, sampleIndex, currentPhase
      );
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (3) Y 扫描 - 奇数行 (全宽度)
      const yOddSlice = channelData.yData.slice(oddLine * mode.width, (oddLine + 1) * mode.width);
      const yOddLine = new Uint8Array(yOddSlice);
      result = this.generateScanlineExact(yOddLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (4) R-Y 扫描 - 两行平均 (半宽度)
      // 计算两行 R-Y 的平均值
      const ryAvgLine = new Uint8Array(chromaWidth);
      for (let x = 0; x < chromaWidth; x++) {
        const ryOdd = channelData.ryData[oddLine * chromaWidth + x];
        const ryEven = channelData.ryData[evenLine * chromaWidth + x];
        ryAvgLine[x] = Math.round((ryOdd + ryEven) / 2);
      }
      result = this.generateScanlineExact(ryAvgLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (5) B-Y 扫描 - 两行平均 (半宽度)
      // 计算两行 B-Y 的平均值
      const byAvgLine = new Uint8Array(chromaWidth);
      for (let x = 0; x < chromaWidth; x++) {
        const byOdd = channelData.byData[oddLine * chromaWidth + x];
        const byEven = channelData.byData[evenLine * chromaWidth + x];
        byAvgLine[x] = Math.round((byOdd + byEven) / 2);
      }
      result = this.generateScanlineExact(byAvgLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;

      // (6) Y 扫描 - 偶数行 (全宽度)
      const yEvenSlice = channelData.yData.slice(evenLine * mode.width, (evenLine + 1) * mode.width);
      const yEvenLine = new Uint8Array(yEvenSlice);
      result = this.generateScanlineExact(yEvenLine, scanDuration, sampleRate, view, sampleIndex, frequencyLUT, currentPhase);
      sampleIndex = result.sampleIndex;
      currentPhase = result.endPhase;
    }

    this.progress = 100;
    return buffer;
  }

  // ==================== 主音频生成分发 ====================

  private async generateSSTVAudio(
    pixelMap: image.PixelMap,
    mode: SSTVMode,
    sampleRate: number = 44100
  ): Promise<ArrayBuffer> {
    console.log(`[SSTV] 开始生成 ${mode.name} 音频`);

    switch (mode.colorMode) {
      case 'RGB':
        if (mode.name.startsWith('Martin')) {
          return this.generateMartinAudio(pixelMap, mode, sampleRate);
        } else if (mode.name.startsWith('Scottie')) {
          return this.generateScottieAudio(pixelMap, mode, sampleRate);
        } else if (mode.name.startsWith('Wrasse')) {
          return this.generateWrasseAudio(pixelMap, mode, sampleRate);
        }
        break;
      case 'YUV':
        if (mode.name.startsWith('Robot')) {
          return this.generateRobotAudio(pixelMap, mode, sampleRate);
        } else if (mode.name.startsWith('PD')) {
          return this.generatePDAudio(pixelMap, mode, sampleRate);
        }
        break;
    }

    return new ArrayBuffer(0);
  }

  // ==================== 音频播放控制 ====================

  private writeDataCallback = (buffer: ArrayBuffer): audio.AudioDataCallbackResult => {
    if (!this.fullPcmData || this.isPlaybackComplete) {
      return audio.AudioDataCallbackResult.INVALID;
    }

    const outputView: DataView = new DataView(buffer);
    const remainingData: number = this.fullPcmData.byteLength - this.pcmDataOffset;
    const bytesToCopy: number = Math.min(remainingData, buffer.byteLength);

    if (bytesToCopy > 0) {
      const sourceUint8: Uint8Array = new Uint8Array(this.fullPcmData, this.pcmDataOffset, bytesToCopy);
      const outputUint8: Uint8Array = new Uint8Array(buffer);
      outputUint8.set(sourceUint8);

      this.pcmDataOffset += bytesToCopy;

      // 根据播放进度更新进度条
      if (this.fullPcmData.byteLength > 0) {
        this.progress = Math.floor((this.pcmDataOffset / this.fullPcmData.byteLength) * 100);
      }

      if (this.pcmDataOffset >= this.fullPcmData.byteLength) {
        this.allDataProvided = true;
      }

      return audio.AudioDataCallbackResult.VALID;
    } else if (this.allDataProvided && !this.isPlaybackComplete) {
      // 使用 setTimeout 避免在回调中直接调用异步函数
      setTimeout(() => {
        this.finishPlayback();
      }, 0);
      return audio.AudioDataCallbackResult.INVALID;
    }

    for (let i = 0; i < buffer.byteLength; i += 2) {
      outputView.setInt16(i, 0, true);
    }

    return audio.AudioDataCallbackResult.VALID;
  };

  private async finishPlayback(): Promise<void> {
    // 防止重复调用
    if (this.isPlaybackComplete) {
      return;
    }

    this.isPlaybackComplete = true;
    this.isGenerating = false;
    this.allDataProvided = false;
    this.statusMessage = '播放完成';
    this.progress = 100;

    // 停止音频渲染器
    if (this.audioRenderer) {
      this.audioRenderer.off('writeData');
      try {
        await this.audioRenderer.stop();
      } catch (err) {
        console.log('[SSTV] 停止音频渲染器时出错:', err);
      }
    }

    this.fullPcmData = null;
    this.pcmDataOffset = 0;
  }

  private async startAudioPlayback(): Promise<void> {
    if (!this.selectedImage) {
      this.promptAction.showToast({ message: '请先选择图片', duration: 2000 });
      return;
    }

    if (!this.audioRenderer) {
      await this.initAudioRenderer();
    }

    try {
      this.statusMessage = `生成 ${this.selectedMode.name} 音频中...`;
      this.isGenerating = true;
      this.progress = 0;

      this.fullPcmData = await this.generateSSTVAudio(this.selectedImage, this.selectedMode);

      if (this.fullPcmData.byteLength === 0) {
        this.isGenerating = false;
        this.statusMessage = '生成失败';
        return;
      }

      this.pcmDataOffset = 0;
      this.isPlaybackComplete = false;

      this.audioRenderer!.on('writeData', this.writeDataCallback);

      await this.audioRenderer!.start();
      this.statusMessage = `播放 ${this.selectedMode.name} 音频中...`;
    } catch (error) {
      console.error("生成或播放失败:", error);
      this.statusMessage = '生成或播放失败';
      this.isGenerating = false;
    }
  }

  private async stopAudioPlayback(): Promise<void> {
    if (this.audioRenderer && this.isGenerating) {
      await this.audioRenderer.stop();
      this.finishPlayback();
    }
  }

  private async releaseResources(): Promise<void> {
    await this.stopAudioPlayback();
    if (this.audioRenderer) {
      await this.audioRenderer.release();
      this.audioRenderer = null;
    }
  }

  aboutToDisappear(): void {
    this.releaseResources();
  }

  // ==================== UI 构建 ====================

  @Builder
  ModeSelector() {
    Column({ space: 12 }) {
      // 模式选择按钮行
      Row({ space: 12 }) {
        // 当前模式显示
        Column({ space: 4 }) {
          Text('当前模式')
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
          Text(this.selectedMode.name)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_primary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        // 选择模式按钮
        Button('选择模式')
          .width('35%')
          .height(48)
          .backgroundColor($r('sys.color.comp_background_secondary'))
          .fontColor($r('sys.color.font_primary'))
          .borderRadius(8)
          .onClick(() => {
            this.getUIContext().showTextPickerDialog({
              range: this.modePickerData,
              selected: this.modeSelectIndex,
              onAccept: (value: TextPickerResult) => {
                this.modeSelectIndex = value.index as number[];
                const category = value.value[0];
                const subMode = value.value[1];
                const key = `${category}-${subMode}`;
                const mode = this.modeMap.get(key);
                if (mode) {
                  this.selectedMode = mode;
                  this.statusMessage = '已选择: ' + mode.name + ' (' + mode.transmissionTime + '秒)';
                }
              }
            });
          })
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.comp_background_primary'))
      .borderRadius(12)

      // 模式参数信息
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('分辨率:')
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
            .width(60)
          Text(`${this.selectedMode.width}×${this.selectedMode.height}`)
            .fontSize(12)
            .fontColor($r('sys.color.font_primary'))
            .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('传输时间:')
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
            .width(60)
          Text(`约 ${this.selectedMode.transmissionTime} 秒`)
            .fontSize(12)
            .fontColor($r('sys.color.font_primary'))
            .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 8 }) {
          Text('色彩模式:')
            .fontSize(12)
            .fontColor($r('sys.color.font_secondary'))
            .width(60)
          Text(this.selectedMode.colorMode)
            .fontSize(12)
            .fontColor($r('sys.color.font_primary'))
            .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('sys.color.background_secondary'))
      .borderRadius(8)
    }
    .width('100%')
  }

  @Builder
  ImagePreview() {
    Column({ space: 12 }) {
      Text('图片预览')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))

      if (this.selectedImage) {
        Column({ space: 12 }) {
          Image(this.selectedImage)
            .width('100%')
            .height(200)
            .backgroundColor(Color.Gray)
            .objectFit(ImageFit.Contain)
            .borderRadius(8)

          // 重新选择图片按钮
          Button('重新选择图片')
            .width(140)
            .height(36)
            .fontSize(14)
            .type(ButtonType.Capsule)
            .backgroundColor($r('sys.color.background_secondary'))
            .fontColor($r('sys.color.font_primary'))
            .onClick(() => {
              this.getPictureFromAlbum();
            })
        }
        .width('100%')
      } else {
        Column({ space: 16 }) {
          Column() {
            Text('未选择图片')
              .fontSize(16)
              .fontColor($r('sys.color.font_secondary'))
              .margin({ bottom: 8 })
            Text('请选择一张图片转换为SSTV音频信号')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
          }
          .width('100%')
          .height(120)
          .justifyContent(FlexAlign.Center)

          // 选择图片按钮 - 放在未选择图片区域的中心
          Button('选择图片')
            .width(160)
            .height(44)
            .fontSize(16)
            .type(ButtonType.Capsule)
            .backgroundColor('#4CAF50')
            .onClick(() => {
              this.getPictureFromAlbum();
            })
        }
        .width('100%')
        .height(200)
        .backgroundColor($r('sys.color.background_secondary'))
        .borderRadius(8)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('sys.color.comp_background_primary'))
    .borderRadius(12)
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 16 }) {
          // 页面标题
          Text('SSTV 音频生成器')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .margin({ top: 20 })

          // 模式选择器
          this.ModeSelector()

          // 图片预览
          this.ImagePreview()

          // 进度条
          if (this.isGenerating) {
            Progress({ value: this.progress, total: 100 })
              .width('90%')
              .height(8)
              .color('#4CAF50')
          }

          // 状态显示
          Text(this.statusMessage)
            .fontSize(14)
            .fontColor($r('sys.color.font_secondary'))

          // 控制按钮 - 生成音频
          Button(this.isGenerating ? '停止生成' : '生成 SSTV 音频')
            .width('80%')
            .height(48)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .type(ButtonType.Capsule)
            .backgroundColor(this.isGenerating ? '#F44336' : '#4CAF50')
            .enabled(!!this.selectedImage)
            .onClick(() => {
              if (this.isGenerating) {
                this.stopAudioPlayback();
              } else {
                this.startAudioPlayback();
              }
            })

          // 说明文字
          Text('说明：选择 SSTV 模式和图片后，点击"生成音频"将图片转换为 SSTV 音频信号。')
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .width('90%')
            .textAlign(TextAlign.Center)
            .margin({ bottom: 20 })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('sys.color.background_primary'))
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .hideTitleBar(true)
  }
}
