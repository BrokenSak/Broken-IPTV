package com.brokeniptv.broken_iptv

import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val deviceChannelName = "com.brokeniptv/device"
    private val pipChannelName = "com.brokeniptv/pip"
    private var pipChannel: MethodChannel? = null

    companion object {
        // ⚠️ Un motore solo per tutta la vita del processo. Di suo Flutter lo
        // distrugge con la schermata, che Android può togliere e rifare quando
        // vuole (telefono aperto o chiuso, finestrella tolta) tenendo vivo il
        // processo. Il lettore video invece restava acceso, orfano: occupava il
        // collegamento, e al primo errore di rete del video dopo chiamava un'app
        // che non c'era più — «Callback invoked after it has been deleted» — e
        // si chiudeva tutto. Cinque volte in un pomeriggio, sul Fold.
        private var sharedEngine: FlutterEngine? = null

        // Set from Dart: true only while a video is playing in phone mode, so
        // pressing Home drops into Picture-in-Picture instead of just
        // backgrounding. Never on TV (there PiP makes no sense).
        // Sta qui perché vale anche per la schermata rifatta.
        private var pipAllowed = false

        // Dart lo dice una volta sola, alla schermata di prima. Senza, su quella
        // nuova Indietro chiudeva l'app di colpo, anche dal lettore.
        private var dartHandlesBack = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val back = dartHandlesBack
        super.onCreate(savedInstanceState)
        if (back) setFrameworkHandlesBack(true)
    }

    override fun setFrameworkHandlesBack(frameworkHandlesBack: Boolean) {
        dartHandlesBack = frameworkHandlesBack
        super.setFrameworkHandlesBack(frameworkHandlesBack)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        sharedEngine ?: FlutterEngine(context.applicationContext).also { sharedEngine = it }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    // Chiusa davvero, non rifatta: il motore resta, quindi a Dart va detto.
    override fun onDestroy() {
        if (isFinishing) pipChannel?.invokeMethod("onClosed", null)
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "isTv") {
                    result.success(isRunningOnTv())
                } else {
                    result.notImplemented()
                }
            }

        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pipChannelName)
        pipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setAllowed" -> {
                    pipAllowed = call.arguments as? Boolean ?: false
                    // Android 12+: the reliable path. With gesture navigation
                    // the system swipe-to-home does NOT call onUserLeaveHint,
                    // so auto-PiP has to be declared up-front instead.
                    updateAutoEnter()
                    result.success(null)
                }
                "enter" -> result.success(enterPip())
                "isSupported" -> result.success(pipSupported())
                else -> result.notImplemented()
            }
        }
        if (pipAllowed) updateAutoEnter()
    }

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipParams(autoEnter: Boolean): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    /// Keeps the system's auto-enter flag in sync with [pipAllowed] (API 31+).
    /// Without this, swiping home with gesture navigation just backgrounds the
    /// app instead of floating the video — the reported "PiP doesn't work".
    private fun updateAutoEnter() {
        if (!pipSupported() || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            setPictureInPictureParams(pipParams(pipAllowed))
        } catch (e: Exception) {
            // Activity not in a state that accepts params: ignore.
        }
    }

    private fun enterPip(): Boolean {
        if (!pipSupported()) return false
        // Already floating: nothing to do (and re-entering would throw).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) return true
        return try {
            // enterPictureInPictureMode returns false when the system refuses
            // (e.g. the per-app PiP permission is off in Settings) — report it
            // to Dart instead of failing silently.
            enterPictureInPictureMode(pipParams(pipAllowed))
        } catch (e: Exception) {
            false
        }
    }

    // Home / recent-apps with the 3-button navigation, and on API < 31.
    // On API 31+ with gestures the system handles it via setAutoEnterEnabled.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipAllowed && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            enterPip()
        }
    }

    // Tell Dart so the player can drop its controls overlay while in the tiny
    // PiP window (and restore normal behaviour on the way out).
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }

    private fun isRunningOnTv(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val viaUiModeManager = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
        val viaConfiguration =
            (resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION
        return viaUiModeManager || viaConfiguration
    }
}
