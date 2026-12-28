package app.tomevoice.tomevoice_spike

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import org.json.JSONTokener

/** A normal YouTube IFrame player. The native view only calls its public API. */
class YoutubeVoiceFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val data = args as? Map<*, *> ?: emptyMap<String, Any>()
        val videoId = data["videoId"] as? String ?: ""
        val start = (data["start"] as? Number)?.toInt() ?: 0
        return YoutubeVoiceView(context, messenger, viewId, videoId, start)
    }
}

private class YoutubeVoiceView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    videoId: String,
    start: Int,
) : PlatformView {
    private val channel = MethodChannel(messenger, "anagnost/youtube/$viewId")
    private val handler = Handler(Looper.getMainLooper())
    private var closed = false
    private var last = ""
    private var webError = false
    private var requestedPlay = true
    private var wasVisible = false
    private val origin = "https://${context.packageName.lowercase()}"
    private val web = object : WebView(context) {
        override fun onWindowVisibilityChanged(visibility: Int) {
            super.onWindowVisibilityChanged(visibility)
            if (visibility == View.VISIBLE) {
                wasVisible = true
            } else if (wasVisible && !closed) {
                requestedPlay = false
                evaluateJavascript("window.control && control('pause')", null)
            }
        }
    }
    private val poll = object : Runnable {
        override fun run() {
            if (closed) return
            if (webError) {
                emit(JSONObject().put("error", "load").toString())
            } else {
                web.evaluateJavascript("window.snapshot && JSON.stringify(snapshot())") { result ->
                    if (closed) return@evaluateJavascript
                    val snapshot = runCatching { JSONTokener(result ?: "null").nextValue() as? String }.getOrNull()
                    if (snapshot != null) {
                        val said = JSONObject(snapshot)
                        if (said.optBoolean("tapped")) {
                            // Play in the video itself, after a pause from the page.
                            requestedPlay = true
                        } else if (!requestedPlay && said.optBoolean("wanted", true)) {
                            // Paused before its page was there to be told.
                            web.evaluateJavascript("window.control && control('pause')", null)
                        }
                        emit(snapshot)
                    }
                }
            }
            // Paused, there is little to follow.
            handler.postDelayed(this, if (requestedPlay) 250 else 1000)
        }
    }

    init {
        web.setBackgroundColor(Color.BLACK)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            useWideViewPort = true
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
        }
        web.webViewClient = object : WebViewClient() {
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) webError = true
            }

            // The page's own process went down, or the phone took it back for its
            // memory: the app stays, and its voice goes on.
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                webError = true
                return true
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return false
                val url = request.url
                if (url.scheme == "https" && url.host == Uri.parse(origin).host) return false
                if (request.hasGesture() && (url.scheme == "https" || url.scheme == "http")) {
                    // The player's own links still lead to YouTube/the browser.
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, url).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }
                return true
            }
        }
        channel.setMethodCallHandler { call, result ->
            val command = call.method
            if (command !in setOf("play", "pause", "seek", "rate")) {
                result.notImplemented()
            } else if (closed) {
                result.error("closed", "Video closed", null)
            } else if (webError) {
                // Nothing answers there any more.
                result.success(null)
            } else {
                val value = (call.arguments as? Number)?.toDouble()?.takeIf { it.isFinite() } ?: 0.0
                if (command == "play") {
                    requestedPlay = true
                    handler.removeCallbacks(poll)
                    handler.postDelayed(poll, 250)
                }
                if (command == "pause") requestedPlay = false
                web.evaluateJavascript("window.control && control(${JSONObject.quote(command)}, $value)") {
                    result.success(null)
                }
            }
        }
        if (!videoId.matches(Regex("[A-Za-z0-9_-]{11}"))) {
            webError = true
        } else {
            // YouTube requires an HTTPS Referer containing the installed app ID.
            web.loadDataWithBaseURL("$origin/", html(videoId, start.coerceAtLeast(0)), "text/html", "UTF-8", null)
        }
        handler.post(poll)
    }

    private fun emit(snapshot: String) {
        if (snapshot == last) return
        last = snapshot
        channel.invokeMethod("snapshot", snapshot)
    }

    override fun getView(): View = web

    override fun dispose() {
        closed = true
        handler.removeCallbacks(poll)
        channel.setMethodCallHandler(null)
        web.evaluateJavascript("window.control && control('pause')", null)
        web.stopLoading()
        web.destroy()
    }

    private fun html(id: String, start: Int): String = """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body,#player{margin:0;width:100%;height:100%;background:#000;overflow:hidden}</style>
        </head><body><div id="player"></div>
        <script>
        let player, ready=false, error=null, blocked=false, wanted=true, resting=false, tapped=false;
        let pendingSeek=null, pendingRate=null;
        function control(command, value) {
          tapped=false;
          if(command==='play') { wanted=true; if(ready) player.playVideo(); }
          if(command==='pause') { wanted=false; resting=ready&&player.getPlayerState()===2; if(ready) player.pauseVideo(); }
          if(command==='seek') { if(ready) player.seekTo(value,true); else pendingSeek=value; }
          if(command==='rate') { if(ready) player.setPlaybackRate(value); else pendingRate=value; }
        }
        function onYouTubeIframeAPIReady() {
          player=new YT.Player('player',{
            width:'100%',height:'100%',videoId:${JSONObject.quote(id)},
            playerVars:{playsinline:1,fs:0,start:$start,origin:${JSONObject.quote(origin)},rel:0},
            events:{
              onReady:function(){
                ready=true;
                if(pendingSeek!==null) player.seekTo(pendingSeek,true);
                if(pendingRate!==null) player.setPlaybackRate(pendingRate);
                if(wanted) player.playVideo();
              },
              onError:function(event){error=event.data;},
              onAutoplayBlocked:function(){blocked=true;},
              onStateChange:function(event){
                if(event.data===1) { blocked=false; if(!wanted&&resting) wanted=tapped=true; }
                if(event.data===2) resting=true;
              }
            }
          });
        }
        // Cut off in the middle, the player waits for ever and calls it no
        // error. So when it should play and has stood still for a while, YouTube
        // is asked for an empty page: twice without an answer, and the connection
        // is lost. An ad stands still too, but YouTube answers.
        let at=-1, moved=Date.now(), asked=0, unanswered=0;
        function still() {
          const now=Date.now(), state=player.getPlayerState(), time=player.getCurrentTime();
          if(!wanted||state===2||state===0||time!==at) { at=time; moved=now; unanswered=0; return 0; }
          if(now-moved>8000&&now-asked>5000) {
            asked=now;
            const cut=new AbortController();
            setTimeout(()=>cut.abort(),4000);
            fetch('https://www.youtube.com/generate_204',{mode:'no-cors',cache:'no-store',signal:cut.signal})
              .then(()=>{unanswered=0;},()=>{unanswered++;});
          }
          return Math.floor((now-moved)/1000);
        }
        function snapshot(){
          if(!ready)return {ready,error,wanted};
          return {ready,error,blocked,wanted,tapped,still:still(),lost:unanswered>1,
            state:player.getPlayerState(),time:player.getCurrentTime(),
            duration:player.getDuration(),rate:player.getPlaybackRate(),rates:player.getAvailablePlaybackRates()};
        }
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="error='api'"></script>
        </body></html>
    """.trimIndent()
}
