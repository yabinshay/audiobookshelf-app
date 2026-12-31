package com.audiobookshelf.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import com.audiobookshelf.app.data.PlaybackSession
import com.audiobookshelf.app.device.DeviceManager
import com.audiobookshelf.app.managers.DbManager
import com.audiobookshelf.app.player.PlayerNotificationService
import com.bumptech.glide.Glide
import com.bumptech.glide.request.target.CustomTarget
import com.bumptech.glide.request.transition.Transition
import io.paperdb.Paper
import java.util.UUID

// Only the private widget receiver can issue a cold-start command.
object WidgetHistory {
  const val PREVIOUS = "com.audiobookshelf.app.widget.PREVIOUS"
  const val TOGGLE = "com.audiobookshelf.app.widget.TOGGLE"
  const val NEXT = "com.audiobookshelf.app.widget.NEXT"
  val nonce = UUID.randomUUID().toString()
  private fun key(s: PlaybackSession) = "${s.serverConnectionConfigId}:${s.userId}:${s.mediaItemId.ifEmpty { s.localMediaProgressId }}"
  private fun entries(): ArrayList<PlaybackSession> = Paper.book("widget").read("recent") ?: arrayListOf()
  fun record(session: PlaybackSession, promote: Boolean) {
    if (session.mediaItemId.isEmpty() && session.localLibraryItemId.isEmpty()) return
    val list = entries()
    val index = list.indexOfFirst { key(it) == key(session) }
    if (promote || index < 0) {
      if (index >= 0) list.removeAt(index)
      list.add(0, session)
    } else list[index] = session
    Paper.book("widget").write("recent", ArrayList(list.take(40)))
  }
  fun adjacent(current: PlaybackSession, direction: Int): PlaybackSession? {
    val list = entries().filter {
      it.serverConnectionConfigId == current.serverConnectionConfigId && it.userId == current.userId
    }
    val index = list.indexOfFirst { key(it) == key(current) }
    if (list.size < 2 || index < 0) return null
    return list[(index + direction + list.size) % list.size]
  }
}

open class MediaPlayerWidget : AppWidgetProvider() {
  override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
    DbManager.initialize(context)
    DeviceManager.initializeWidgetUpdater(context.applicationContext)
    val service = PlayerNotificationService.widgetService
    val session = service?.getCurrentPlaybackSessionCopy() ?: DeviceManager.deviceData.lastPlaybackSession
    session?.let { WidgetHistory.record(it, false) }
    if (service != null && service.widgetPlaying()) WidgetProgressTicker.start(context, service)
    ids.forEach { updateAppWidget(context, manager, it, session, service?.widgetPlaying() == true, false) }
  }

  override fun onEnabled(context: Context) {
    val manager = AppWidgetManager.getInstance(context)
    onUpdate(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)))
  }

  override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, newOptions: Bundle) {
    onUpdate(context, manager, intArrayOf(id))
  }

  override fun onDeleted(context: Context, appWidgetIds: IntArray) {
    appWidgetIds.forEach { coverGeneration.remove(it) }
    super.onDeleted(context, appWidgetIds)
  }

  override fun onReceive(context: Context, intent: Intent) {
    super.onReceive(context, intent)
    val action = intent.action ?: return
    if (action !in listOf(WidgetHistory.PREVIOUS, WidgetHistory.TOGGLE, WidgetHistory.NEXT)) return
    DbManager.initialize(context)
    val service = PlayerNotificationService.widgetService
    if (service != null && service.currentPlaybackSession != null) {
      service.handleWidgetAction(action)
      return
    }
    val last = DeviceManager.deviceData.lastPlaybackSession
    if (last == null) {
      context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
      return
    }
    if (action == WidgetHistory.TOGGLE) {
      ContextCompat.startForegroundService(context, Intent(context, PlayerNotificationService::class.java)
        .setAction(WidgetHistory.TOGGLE).putExtra("widgetNonce", WidgetHistory.nonce))
    } else {
      WidgetHistory.record(last, false)
      val next = WidgetHistory.adjacent(last, if (action == WidgetHistory.NEXT) 1 else -1) ?: return
      DeviceManager.setLastPlaybackSession(next)
      val manager = AppWidgetManager.getInstance(context)
      onUpdate(context, manager, allMediaWidgetIds(context, manager))
    }
  }
}

class SquareMediaPlayerWidget : MediaPlayerWidget()

internal fun allMediaWidgetIds(context: Context, manager: AppWidgetManager): IntArray =
  manager.getAppWidgetIds(ComponentName(context, MediaPlayerWidget::class.java)) +
  manager.getAppWidgetIds(ComponentName(context, SquareMediaPlayerWidget::class.java))

private fun widgetLayout(context: Context, manager: AppWidgetManager, id: Int): Int =
  if (manager.getAppWidgetInfo(id)?.provider == ComponentName(context, SquareMediaPlayerWidget::class.java))
    R.layout.media_player_widget_square else R.layout.media_player_widget

private val coverCache = object : LruCache<String, Bitmap>(8 * 1024 * 1024) {
  override fun sizeOf(key: String, value: Bitmap): Int = value.allocationByteCount
}

private val coverGeneration = mutableMapOf<Int, Long>()
private var generation = 0L

internal fun updateAppWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, playbackSession: PlaybackSession?, isPlaying: Boolean, isAppClosed: Boolean) {
  val playing = isPlaying && !isAppClosed
  val layout = widgetLayout(context, appWidgetManager, appWidgetId)
  val views = RemoteViews(context.packageName, layout)
  val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
  val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK), flags)
  views.setOnClickPendingIntent(android.R.id.background, open)
  fun button(id: Int, action: String, icon: Int, description: Int) {
    val pending = PendingIntent.getBroadcast(context, 0, Intent(context, MediaPlayerWidget::class.java).setAction(action), flags)
    views.setOnClickPendingIntent(id, pending)
    views.setImageViewResource(id, icon)
    views.setContentDescription(id, context.getString(description))
  }
  button(R.id.widgetRewindButton, WidgetHistory.PREVIOUS, if (playing) R.drawable.widget_chapter_prev else R.drawable.widget_book_prev,
    if (playing) R.string.widget_previous_chapter else R.string.widget_previous_book)
  button(R.id.widgetPlayPauseButton, WidgetHistory.TOGGLE, if (playing) R.drawable.widget_pause else R.drawable.widget_play,
    if (playing) R.string.widget_pause else R.string.widget_play)
  button(R.id.widgetFastForwardButton, WidgetHistory.NEXT, if (playing) R.drawable.widget_chapter_next else R.drawable.widget_book_next,
    if (playing) R.string.widget_next_chapter else R.string.widget_next_book)
  views.setTextViewText(R.id.widgetMediaTitle, playbackSession?.displayTitle ?: "Audiobookshelf")
  val chapter = playbackSession?.getChapterForTime(playbackSession.currentTimeMs)?.title
  views.setTextViewText(R.id.widgetArtistText, if (playing) chapter ?: playbackSession?.displayAuthor.orEmpty()
    else playbackSession?.displayAuthor ?: context.getString(R.string.widget_open_app))
  val progress = playbackSession?.progress?.takeIf { it.isFinite() } ?: 0.0
  views.setProgressBar(R.id.widgetProgress, 1000, (progress.coerceIn(0.0, 1.0) * 1000).toInt(), false)
  val ticket = ++generation
  coverGeneration[appWidgetId] = ticket
  val uri = runCatching { playbackSession?.getCoverUri(context) }.getOrNull()?.takeUnless { it.scheme == "android.resource" }
  // Keep the currently cached cover visible when play/pause or chapter state changes.
  val cached = uri?.let { coverCache.get(it.toString()) }
  if (cached != null) views.setImageViewBitmap(R.id.widgetAlbumArt, cached)
  else views.setImageViewResource(R.id.widgetAlbumArt, R.drawable.widget_art_fallback)
  appWidgetManager.updateAppWidget(appWidgetId, views)
  if (uri == null || cached != null) return
  val glide = Glide.with(context.applicationContext)
  glide.asBitmap().load(uri).override(448, 448).centerCrop().into(object : CustomTarget<Bitmap>() {
    override fun onResourceReady(resource: Bitmap, transition: Transition<in Bitmap>?) {
      if (coverGeneration[appWidgetId] == ticket) {
        val bitmap = resource.copy(Bitmap.Config.ARGB_8888, false) ?: resource
        if (bitmap !== resource) coverCache.put(uri.toString(), bitmap)
        val partial = RemoteViews(context.packageName, layout)
        partial.setImageViewBitmap(R.id.widgetAlbumArt, bitmap)
        appWidgetManager.partiallyUpdateAppWidget(appWidgetId, partial)
      }
      // RemoteViews has marshalled the bitmap before releasing the request.
      android.os.Handler(android.os.Looper.getMainLooper()).post { glide.clear(this) }
    }
    override fun onLoadCleared(placeholder: Drawable?) {}
    override fun onLoadFailed(errorDrawable: Drawable?) {
      android.os.Handler(android.os.Looper.getMainLooper()).post { glide.clear(this) }
    }
  })
}

/** Update progress without repainting the artwork or replacing click listeners. */
internal object WidgetProgressTicker {
  private val handler = Handler(Looper.getMainLooper())
  private var task: Runnable? = null

  fun stop() {
    task?.let { handler.removeCallbacks(it) }
    task = null
  }

  fun start(context: Context, service: PlayerNotificationService) {
    stop()
    val app = context.applicationContext
    val refresh = object : Runnable {
      override fun run() {
        if (PlayerNotificationService.widgetService !== service || !service.widgetPlaying() || PlayerNotificationService.isClosed) {
          stop()
          return
        }
        val manager = AppWidgetManager.getInstance(app)
        val ids = allMediaWidgetIds(app, manager)
        if (ids.isEmpty()) { stop(); return }
        val session = service.getCurrentPlaybackSessionCopy()
        if (session != null && service.currentPlayer.mediaItemCount > 0) {
          session.currentTime = service.getCurrentTimeSeconds()
          val progress = session.progress.takeIf { it.isFinite() } ?: 0.0
          for (id in ids) {
            val views = RemoteViews(app.packageName, widgetLayout(app, manager, id))
            views.setProgressBar(R.id.widgetProgress, 1000, (progress.coerceIn(0.0, 1.0) * 1000).toInt(), false)
            views.setTextViewText(R.id.widgetArtistText, session.getChapterForTime(session.currentTimeMs)?.title ?: session.displayAuthor.orEmpty())
            manager.partiallyUpdateAppWidget(id, views)
          }
        }
        handler.postDelayed(this, 30000L)
      }
    }
    task = refresh
    handler.postDelayed(refresh, 30000L)
  }
}
