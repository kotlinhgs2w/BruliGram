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

    init {
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = false
        settings.allowFileAccess = true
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
        pending = JSONObject(gift.toString())
        if (ready) renderPending()
    }

    private fun renderPending() {
        evaluateJavascript("window.renderGift(${pending})", null)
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
