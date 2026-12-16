/**
 * Live modes of the glasses: local speech recognition (Whisper on this PC) and what to do with what was heard.
 */

import { existsSync } from 'fs'
import { join } from 'path'
import type { Subprocess } from 'bun'

export type LiveMode = 'together' | 'translate'
export interface Heard { readonly text: string; readonly lang: string }
export type LiveAction =
  | { readonly action: 'stop' | 'together' }
  | { readonly action: 'translate'; readonly lang?: string }

export const OWN_LANGUAGE = 'ru'
const LOCAL = process.env.LOCALAPPDATA ?? ''
/** Python environments that already contain faster-whisper – nothing is installed */
const PYTHONS = [
  process.env.RAYBANCLAUDE_PYTHON ?? '',
  join(LOCAL, 'AI-Video-Editor', 'venv', 'Scripts', 'python.exe'), // brings its own CUDA libraries
  join(LOCAL, 'LocalAI', 'webui-venv', 'Scripts', 'python.exe'),
]
const WORKER = join(import.meta.dir, '..', 'whisper_worker.py')
const IDLE_STOP_MS = 600_000    // frees the graphics card
const REQUEST_TIMEOUT_MS = 90_000 // includes loading the model the first time
const MAX_WAITING = 6

// ── Understanding ────────────────────────────────────────────────────────
const LANGUAGES: readonly (readonly [string, string, string])[] = [
  ['английск', 'en', 'английский'], ['иврит', 'he', 'иврит'], ['еврейск', 'he', 'иврит'], ['арабск', 'ar', 'арабский'],
  ['немецк', 'de', 'немецкий'], ['французск', 'fr', 'французский'], ['испанск', 'es', 'испанский'], ['итальянск', 'it', 'итальянский'],
  ['португальск', 'pt', 'португальский'], ['польск', 'pl', 'польский'], ['турецк', 'tr', 'турецкий'], ['украинск', 'uk', 'украинский'],
  ['китайск', 'zh', 'китайский'], ['японск', 'ja', 'японский'], ['корейск', 'ko', 'корейский'],
]
export const languageName = (code: string): string => LANGUAGES.find(l => l[1] === code)?.[2] ?? code
/** ISO code from the app (allowlist) */
export const cleanLanguage = (raw: unknown): string | undefined => LANGUAGES.find(l => l[1] === raw)?.[1]

const words = (text: string): string[] => text.toLowerCase().replaceAll('ё', 'е').match(/\p{L}+/gu) ?? []
const MAX_COMMAND_WORDS = 10

/** "Слушай и переводи", "смотрим вместе", "хватит переводить" – switches the mode instead of going to Claude */
export function liveCommand(text: string, mode: LiveMode): LiveAction | undefined {
  const w = words(text)
  if (!w.length || w.length > MAX_COMMAND_WORDS) return undefined
  const has = (...stems: string[]): boolean => w.some(x => stems.some(s => x.startsWith(s)))
  // "переводи" (keep going) starts interpretation, "переведи это" is a single question
  const translating = has('перевод')
  if (has('хватит', 'стоп', 'перестань', 'прекрати', 'останови', 'выключи', 'закончи')) {
    if (translating || has('смотре', 'слуша') || w.length <= 2) return { action: 'stop' }
    return undefined
  }
  if (has('смотр') && w.includes('вместе')) return mode === 'together' ? undefined : { action: 'together' }
  if (mode === 'together' && w.some(x => ['слушай', 'послушай', 'включи', 'начни', 'начинай'].includes(x)) && translating) {
    const lang = LANGUAGES.find(l => has(l[0]))?.[1]
    return { action: 'translate', ...(lang ? { lang } : {}) }
  }
  return undefined
}

const QUESTION = new Set(['что', 'кто', 'где', 'куда', 'откуда', 'когда', 'как', 'какой', 'какая', 'какое', 'какие', 'почему', 'зачем', 'сколько',
  'чей', 'можно', 'стоит', 'объясни', 'расскажи', 'посмотри', 'глянь', 'прочитай', 'прочти', 'переведи', 'подскажи', 'скажи', 'опиши', 'найди', 'посоветуй', 'помоги', 'видишь'])
const NAME = /^(клод|клауд|claude|джарвис|jarvis)/
/** Could this be meant for Claude? Then it goes out at once, with the current picture. Claude makes the final decision. */
export function soundsLikeRequest({ text, lang }: Heard): boolean {
  const w = words(text)
  if (w.some(x => NAME.test(x))) return true
  return lang === OWN_LANGUAGE && (/\?\s*$/.test(text) || w.slice(0, 3).some(x => QUESTION.has(x)))
}

/** Whisper invents these on noise and silence */
const INVENTED = /продолжение следует|субтитры|редактор субтитров|спасибо за просмотр|подписывайтесь|thanks for watching|amara\.org/i
export const isInvented = (text: string): boolean => !words(text).length || INVENTED.test(text)

// ── Whisper process ──────────────────────────────────────────────────────
interface Answer { id?: number; ready?: string; text?: string; lang?: string; error?: string }

export class Whisper {
  private proc?: Subprocess<'pipe', 'pipe', 'ignore'>
  private readonly waiting = new Map<number, (h: Heard | undefined) => void>()
  private nextId = 0
  private idle?: ReturnType<typeof setTimeout>
  constructor(private readonly log: (line: string) => void) {}

  static python(): string | undefined { return PYTHONS.find(p => p && existsSync(p)) }

  /** Loads the model ahead of the first sentence */
  start(): boolean {
    clearTimeout(this.idle)
    this.idle = setTimeout(() => this.stop(), IDLE_STOP_MS)
    this.idle.unref()
    if (this.proc) return true
    const python = Whisper.python()
    if (!python) return false
    const proc = Bun.spawn([python, '-I', WORKER], { stdin: 'pipe', stdout: 'pipe', stderr: 'ignore', windowsHide: true })
    this.proc = proc
    void this.read(proc)
    return true
  }

  stop(): void {
    this.proc?.kill()
    this.proc = undefined
    this.waiting.forEach(done => done(undefined))
    this.waiting.clear()
  }

  /** undefined = nothing understood */
  async hear(pcmBase64: string, lang?: string): Promise<Heard | undefined> {
    if (!this.start() || !this.proc || this.waiting.size >= MAX_WAITING) return undefined
    const id = ++this.nextId
    const answer = new Promise<Heard | undefined>(resolve => {
      const timer = setTimeout(() => { this.waiting.delete(id); resolve(undefined) }, REQUEST_TIMEOUT_MS)
      this.waiting.set(id, h => { clearTimeout(timer); resolve(h) })
    })
    this.proc.stdin.write(`${JSON.stringify({ id, pcm: pcmBase64, lang })}\n`)
    this.proc.stdin.flush()
    return answer
  }

  private async read(proc: Subprocess<'pipe', 'pipe', 'ignore'>): Promise<void> {
    const decoder = new TextDecoder()
    let rest = ''
    for await (const chunk of proc.stdout) {
      rest += decoder.decode(chunk, { stream: true })
      const lines = rest.split('\n')
      rest = lines.pop() ?? ''
      for (const line of lines) this.answer(JSON.parse(line) as Answer)
    }
    if (this.proc === proc) {
      this.log('👂 Whisper has ended')
      this.stop()
    }
  }

  private answer(a: Answer): void {
    if (a.ready) this.log(`👂 Whisper ready (${a.ready})`)
    if (a.error) this.log(`👂 Whisper: ${a.error}`)
    if (a.id === undefined) return
    const done = this.waiting.get(a.id)
    this.waiting.delete(a.id)
    done?.(a.text && !isInvented(a.text) ? { text: a.text, lang: a.lang ?? '' } : undefined)
  }
}
