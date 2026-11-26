/**
 * 摩尔斯电码字典与编解码逻辑
 * 这是 HamLink 的第一个纯逻辑模块，没有 UI，方便单测
 */

export const MORSE_MAP: Record<string, string> = {
  'A': '.-', 'B': '-...', 'C': '-.-.', 'D': '-..', 'E': '.',
  'F': '..-.', 'G': '--.', 'H': '....', 'I': '..', 'J': '.---',
  'K': '-.-', 'L': '.-..', 'M': '--', 'N': '-.', 'O': '---',
  'P': '.--.', 'Q': '--.-', 'R': '.-.', 'S': '...', 'T': '-',
  'U': '..-', 'V': '...-', 'W': '.--', 'X': '-..-', 'Y': '-.--',
  'Z': '--..',
  '0': '-----', '1': '.----', '2': '..---', '3': '...--', '4': '....-',
  '5': '.....', '6': '-....', '7': '--...', '8': '---..', '9': '----.',
  '.': '.-.-.-', ',': '--..--', '?': '..--..', '/': '-..-.',
  '=': '-...-', '-': '-....-', ':': '---...'
};

/** 一段音频：on=发单音，off=静默；units=时长单位数 */
export interface MorseSegment {
  on: boolean;
  units: number;
}

/** 文本 -> 摩尔斯字符串，词间用 / 分隔 */
export function textToMorse(text: string): string {
  const upper = text.toUpperCase();
  const out: string[] = [];
  let word = '';
  for (let i = 0; i < upper.length; i++) {
    const c = upper.charAt(i);
    if (c === ' ') {
      if (word.length > 0) {
        const parts: string[] = [];
        for (let j = 0; j < word.length; j++) {
          const code = MORSE_MAP[word.charAt(j)];
          if (code !== undefined) {
            parts.push(code);
          }
        }
        if (parts.length > 0) {
          out.push(parts.join(' '));
        }
        word = '';
      }
    } else {
      word += c;
    }
  }
  // 处理最后一个词
  if (word.length > 0) {
    const parts: string[] = [];
    for (let j = 0; j < word.length; j++) {
      const code = MORSE_MAP[word.charAt(j)];
      if (code !== undefined) {
        parts.push(code);
      }
    }
    if (parts.length > 0) {
      out.push(parts.join(' '));
    }
  }
  return out.join(' / ');
}

function pushSeg(segs: MorseSegment[], on: boolean, units: number): void {
  const s: MorseSegment = { on: on, units: units };
  segs.push(s);
}

/** 摩尔斯字符串 -> 音频播放序列（点=1单位，划=3单位，符间1，字间3，词间7） */
export function morseToSegments(morse: string): MorseSegment[] {
  const segs: MorseSegment[] = [];
  for (let i = 0; i < morse.length; i++) {
    const ch = morse.charAt(i);
    if (ch === '.') {
      pushSeg(segs, true, 1);
      pushSeg(segs, false, 1);
    } else if (ch === '-') {
      pushSeg(segs, true, 3);
      pushSeg(segs, false, 1);
    } else if (ch === ' ') {
      // 符间已补 1 个单位，再补 2 个凑满字间 3 单位
      pushSeg(segs, false, 2);
    } else if (ch === '/') {
      // 词间 7 单位（前面的静默已贡献一部分）
      pushSeg(segs, false, 4);
    }
  }
  return segs;
}
