import { describe, expect, test } from 'bun:test'
import { isInvented, liveCommand, soundsLikeRequest } from '../lib/hear.ts'

const ru = (text: string) => ({ text, lang: 'ru' })

describe('live commands', () => {
  test('starts interpretation, with and without a language', () => {
    expect(liveCommand('Слушай и переводи.', 'together')).toEqual({ action: 'translate' })
    expect(liveCommand('Послушай и переводи с иврита', 'together')).toEqual({ action: 'translate', lang: 'he' })
  })
  test('stops', () => {
    for (const s of ['Стоп.', 'Хватит', 'Хватит переводить!', 'Перестань слушать']) expect(liveCommand(s, 'translate')).toEqual({ action: 'stop' })
  })
  test('ordinary sentences are not commands', () => {
    for (const s of ['Переведи эту вывеску', 'Хватит ли нам молока на завтра?', 'Посмотри, что это', 'Мы вместе пойдём в магазин']) {
      expect(liveCommand(s, 'together')).toBeUndefined()
    }
  })
  test('switches from interpretation to watching', () => {
    expect(liveCommand('Давай смотрим вместе', 'translate')).toEqual({ action: 'together' })
  })
})

describe('who is meant', () => {
  test('natural questions go to Claude', () => {
    for (const s of ['Что это такое?', 'Объясни, что передо мной', 'Посмотри туда', 'А что ты видишь', 'Клод, как дела']) expect(soundsLikeRequest(ru(s))).toBe(true)
  })
  test('small talk and other languages are only overheard', () => {
    expect(soundsLikeRequest(ru('Ну мы вчера поехали на море'))).toBe(false)
    expect(soundsLikeRequest({ text: 'מה זה?', lang: 'he' })).toBe(false)
  })
})

test('Whisper inventions are dropped', () => {
  expect(isInvented('Продолжение следует...')).toBe(true)
  expect(isInvented('...')).toBe(true)
  expect(isInvented('Где вход?')).toBe(false)
})
