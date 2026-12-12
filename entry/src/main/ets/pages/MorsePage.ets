/**
 * 摩尔斯电码训练器（阶段 0 练手项目）
 * 输入文本 -> 转电码 -> 用手机喇叭播放侧音
 */
import { MorseSegment, textToMorse, morseToSegments } from '../common/MorseCode';
import { TonePlayer } from '../audio/TonePlayer';
import { I18n } from '../common/I18n';

@Component
export struct MorsePage {
  @State input: string = 'CQ CQ DE HAM';
  @State morse: string = '';
  @State speedWpm: number = 10;
  @State unitMs: number = 120;
  @State playing: boolean = false;
  private player: TonePlayer = new TonePlayer();

  aboutToAppear(): void {
    this.morse = textToMorse(this.input);
  }

  private async playMorse(): Promise<void> {
    if (this.morse === '' || this.playing) {
      return;
    }
    const segs: MorseSegment[] = morseToSegments(this.morse);
    this.playing = true;
    try {
      await this.player.play(segs, this.unitMs);
    } catch (e) {
      console.error(`[HamLink] 播放失败: ${(e as Error).message}`);
    }
    this.playing = false;
  }

  build() {
    Column({ space: 12 }) {
      TextInput({ text: this.input, placeholder: '输入要转换的文本' })
        .onChange((v: string) => {
          this.input = v;
          this.morse = textToMorse(v);
        })
        .width('100%')

      Row({ space: 8 }) {
        Text('速度').fontSize(14).fontColor($r('app.color.text_secondary'))
        Slider({ value: this.speedWpm, min: 5, max: 25, step: 1 })
          .layoutWeight(1)
          .onChange((v: number) => {
            this.speedWpm = Math.round(v);
            this.unitMs = Math.round(1200 / this.speedWpm);
          })
        Text(`${this.speedWpm} WPM`).fontSize(14).width(64)
      }
      .width('100%')

      Scroll() {
        Column() {
          Text(this.morse === '' ? '（无有效内容）' : this.morse)
            .fontSize(18)
            .fontColor($r('app.color.accent_light2'))
            .width('100%')
            .textAlign(TextAlign.LEFT)
        }
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .edgeEffect(EdgeEffect.Spring)

      Button(this.playing ? '播放中…' : '▶ 播放电码')
        .width('100%')
        .enabled(!this.playing)
        .backgroundColor($r('app.color.accent'))
        .onClick(() => {
          this.playMorse();
        })
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }
}


@Builder
export function MorseBuilder() {
  NavDestination() {
    MorsePage()
  }
  .title(I18n.t('title.morse'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
