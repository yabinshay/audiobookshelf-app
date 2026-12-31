package com.audiobookshelf.app.plugins

import android.graphics.Color
import com.audiobookshelf.app.MainActivity
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.CapacitorPlugin

@CapacitorPlugin(name = "AbsSystemBars")
class AbsSystemBars : Plugin() {
  @PluginMethod
  fun setAppearance(call: PluginCall) {
    val color = try {
      Color.parseColor(call.getString("color") ?: "#FFFFFF")
    } catch (e: IllegalArgumentException) {
      call.reject("Invalid color")
      return
    }
    val light = call.getBoolean("lightBackground") ?: true
    val main = activity as? MainActivity
    if (main == null) {
      call.reject("Activity unavailable")
      return
    }
    main.runOnUiThread {
      main.applySystemBarAppearance(color, light)
      call.resolve()
    }
  }
}
