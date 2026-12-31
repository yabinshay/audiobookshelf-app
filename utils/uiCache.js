import { Capacitor } from '@capacitor/core'
import { AbsFileSystem } from '@/plugins/capacitor/AbsFileSystem'

export const iosUI = () => Capacitor.getPlatform() === 'ios'
export function cacheScope(config) {
  if (!config?.id || !config?.userId || !config?.address) return null
  return JSON.stringify([config.id, config.userId, config.address])
}
export function coverKey(config, item) {
  const scope = cacheScope(config)
  if (!scope || !item?.id || !item.media?.coverPath || item.isLocal) return null
  return JSON.stringify([scope, 'cover', item.id, item.updatedAt || 0])
}
let active = 0
const waiting = []
const pending = new Map()
function pump() {
  while (active < 6 && waiting.length) {
    active++
    const job = waiting.shift()
    job().finally(() => { active--; pump() })
  }
}
export async function coverFromCache(key, url) {
  if (!iosUI() || !key) return null
  try {
    const hit = await AbsFileSystem.cachedCover({ key })
    if (hit?.path) return Capacitor.convertFileSrc(hit.path)
  } catch { return null }
  if (!url || !/^https?:\/\//i.test(url)) return null
  if (pending.has(key)) return pending.get(key)
  const task = new Promise(resolve => {
    waiting.push(async () => {
      try {
        const found = await AbsFileSystem.cachedCover({ key, url })
        resolve(found?.path ? Capacitor.convertFileSrc(found.path) : null)
      } catch { resolve(null) }
    })
    pump()
  })
  pending.set(key, task)
  task.finally(() => pending.delete(key))
  return task
}
function shelfKey(config, libraryId) {
  const scope = cacheScope(config)
  return scope && libraryId ? JSON.stringify([scope, 'shelves', libraryId]) : null
}
export async function saveShelfPreview(config, libraryId, categories, ratio) {
  const key = shelfKey(config, libraryId)
  if (!iosUI() || !key || !Array.isArray(categories)) return
  // Only display metadata, never server tokens, file paths, or API responses.
  const shelves = categories.filter(s => ['book','podcast','episode'].includes(s.type)).slice(0, 12).map(s => ({
    label: String(s.label || '').slice(0, 200),
    labelStringKey: s.labelStringKey,
    entities: (s.entities || []).slice(0, 25).map(item => ({
      id: String(item.id || ''),
      title: String(item.recentEpisode?.title || item.media?.metadata?.title || '').slice(0, 250),
      author: String(item.media?.metadata?.authorName || item.media?.metadata?.author || '').slice(0, 250),
      coverKey: coverKey(config, item)
    }))
  })).filter(s => s.entities.length)
  try {
    await AbsFileSystem.writeUICache({ key, value: JSON.stringify({ shelves, ratio: ratio === 1.6 ? 1.6 : 1, libraryId }) })
    await AbsFileSystem.writeUICache({ key: JSON.stringify([cacheScope(config), "last-library"]), value: JSON.stringify(libraryId) })
  } catch {}
}
export async function readShelfPreview(config, libraryId) {
  if (!iosUI() || !cacheScope(config)) return null
  try {
    if (!libraryId) {
      const pointer = await AbsFileSystem.readUICache({ key: JSON.stringify([cacheScope(config), "last-library"]) })
      libraryId = JSON.parse(pointer.value)
    }
    const key = shelfKey(config, libraryId)
    if (!key) return null
    const result = await AbsFileSystem.readUICache({ key })
    const value = JSON.parse(result.value)
    if (!Array.isArray(value?.shelves) || !value.shelves.length) return null
    return value
  } catch { return null }
}

// Used by image views only, with a generation guard for recycled cards.
export const cachedCoverMixin = {
  data() { return { resolvedCover: null, coverGeneration: 0 } },
  computed: {
    coverRequest() {
      const key = this.localCacheKey
      const url = this.remoteCoverSrc
      return key && url && /^https?:\/\//i.test(url) ? JSON.stringify([key, url]) : null
    },
    cachedImageSrc() {
      if (!this.coverRequest) return this.remoteCoverSrc
      return this.resolvedCover?.request === this.coverRequest ? this.resolvedCover.src : null
    }
  },
  watch: {
    coverRequest: {
      immediate: true,
      async handler(request) {
        const generation = ++this.coverGeneration
        this.resolvedCover = null
        this.imageReady = false
        if (!request) return
        const [key,url] = JSON.parse(request)
        const src = await coverFromCache(key,url)
        if (generation === this.coverGeneration && this.coverRequest === request) {
          this.resolvedCover = { request, src: src || url }
        }
      }
    }
  },
  beforeDestroy() { this.coverGeneration++ },
  methods: {
    fallbackCachedImage() {
      const request = this.coverRequest
      if (!request || !this.resolvedCover) return false
      const url = this.remoteCoverSrc
      if (this.resolvedCover.src === url) return false
      this.resolvedCover = { request, src: url }
      return true
    }
  }
}
