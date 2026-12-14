package app.orbit.messenger

import android.content.Context
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import org.json.JSONObject

private class GiftArtworkView(context: Context) : WebView(context) {
    private var ready = false
    private var pending = JSONObject()
    private var pendingSticker: Int? = null

    init {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = false
        settings.allowFileAccess = true
        // The artwork page loads its bundled gifts.js from android_asset.
        settings.allowFileAccessFromFileURLs = true
        settings.allowUniversalAccessFromFileURLs = false
        settings.allowContentAccess = false
        setBackgroundColor(android.graphics.Color.TRANSPARENT)
        isVerticalScrollBarEnabled = false
        isHorizontalScrollBarEnabled = false
        webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView?, url: String?) {
                ready = true
                renderPending()
            }
        }
        loadUrl("file:///android_asset/gift_preview.html")
    }

    fun showGift(gift: JSONObject) {
        pendingSticker = null
        pending = JSONObject(gift.toString())
        if (ready) renderPending()
    }

    fun showSticker(id: Int) {
        pendingSticker = id.coerceIn(0, 11)
        if (ready) renderPending()
    }

    private fun renderPending() {
        val sticker = pendingSticker
        if (sticker != null) evaluateJavascript("window.renderSticker($sticker)", null)
        else evaluateJavascript("window.renderGift(${pending})", null)
    }
}

@Composable
fun GiftArtwork(gift: JSONObject, modifier: Modifier = Modifier) {
    AndroidView(
        modifier = modifier,
        factory = { context -> GiftArtworkView(context).also { it.showGift(gift) } },
        update = { it.showGift(gift) }
    )
}

@Composable
fun StickerArtwork(stickerId: Int, modifier: Modifier = Modifier) {
    AndroidView(
        modifier = modifier,
        factory = { context -> GiftArtworkView(context).also { it.showSticker(stickerId) } },
        update = { it.showSticker(stickerId) }
    )
}
