/**
 * Input validation at the system boundary (app → server). Allowlist instead of blocklist.
 */

import {
  HEIC_BRAND_END, HEIC_BRAND_START, HTTP_PAYLOAD_TOO_LARGE, HTTP_UNSUPPORTED_MEDIA, JPEG_MAGIC_HEX,
  MAX_IMAGE_BYTES, MAX_IMAGE_MB, MAX_MODE_NAME_CHARS, MAX_PORT, MAX_TEXT_CHARS, MIN_IMAGE_HEADER_BYTES,
  MAX_FRAMES, MIN_PORT, PNG_MAGIC_HEX,
} from './constants.ts'
import { CONTROL_CHARS, HEIC_BRAND, MESSAGE_ID, MODE_NAME_DISALLOWED } from './patterns.ts'

/** Error with an HTTP status whose text may safely be sent to the client. */
export class HttpError extends Error {
  constructor(public readonly status: number, message: string) {
    super(message)
    this.name = 'HttpError'
  }
}

export const SOURCES = ['iphone', 'rayban'] as const
export type Source = (typeof SOURCES)[number]
const DEFAULT_SOURCE: Source = 'iphone'

export type ImageExt = '.jpg' | '.png' | '.heic'

export function isSource(raw: unknown): raw is Source {
  return SOURCES.some(s => s === raw)
}

export function cleanText(raw: unknown, max: number = MAX_TEXT_CHARS): string {
  if (typeof raw !== 'string') return ''
  return raw.replace(CONTROL_CHARS, '').trim().slice(0, max)
}

export function cleanSource(raw: unknown): Source {
  return isSource(raw) ? raw : DEFAULT_SOURCE
}

export function cleanId(raw: unknown, fallback: () => string): string {
  return typeof raw === 'string' && MESSAGE_ID.test(raw) ? raw : fallback()
}

/** Number of frames in the contact sheet (1 = ordinary photo). */
export function cleanFrames(raw: unknown): number {
  const n = Number(raw)
  return Number.isInteger(n) && n >= 1 && n <= MAX_FRAMES ? n : 1
}

export function isValidId(raw: unknown): raw is string {
  return typeof raw === 'string' && MESSAGE_ID.test(raw)
}

export function cleanModeName(raw: unknown): string {
  return cleanText(raw, MAX_MODE_NAME_CHARS).replace(MODE_NAME_DISALLOWED, '').trim()
}

export function parsePort(raw: string | undefined, fallback: number): number {
  const n = Number(raw)
  return Number.isInteger(n) && n >= MIN_PORT && n <= MAX_PORT ? n : fallback
}

/** Determines the image format from the magic bytes – the file name is never trusted. */
export function imageExt(buf: Uint8Array): ImageExt | null {
  if (buf.length < MIN_IMAGE_HEADER_BYTES) return null
  const head = Buffer.from(buf.subarray(0, HEIC_BRAND_END))
  const hex = head.toString('hex')
  if (hex.startsWith(JPEG_MAGIC_HEX)) return '.jpg'
  if (hex.startsWith(PNG_MAGIC_HEX)) return '.png'
  if (HEIC_BRAND.test(head.subarray(HEIC_BRAND_START).toString('latin1'))) return '.heic'
  return null
}

/** Checks the size and format of an image and returns the matching file extension. */
export function requireImage(buf: Uint8Array): ImageExt {
  if (buf.length > MAX_IMAGE_BYTES) throw new HttpError(HTTP_PAYLOAD_TOO_LARGE, `Image is too large (max. ${MAX_IMAGE_MB} MB)`)
  const ext = imageExt(buf)
  if (!ext) throw new HttpError(HTTP_UNSUPPORTED_MEDIA, 'Only JPEG, PNG or HEIC images are allowed')
  return ext
}
