package app.hdrpatcher

import android.content.ContentValues
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.util.Base64
import android.webkit.JavascriptInterface
import java.io.OutputStream
import java.util.UUID

class Bridge(private val activity: MainActivity) {
    private class Save(val uri: Uri, val out: OutputStream)

    private val saves = mutableMapOf<String, Save>()
    private val folder = "${Environment.DIRECTORY_MOVIES}/HDR Patcher"

    @JavascriptInterface
    fun begin(name: String, mime: String): String {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, name)
            put(MediaStore.Video.Media.MIME_TYPE, mime)
            put(MediaStore.Video.Media.RELATIVE_PATH, folder)
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val resolver = activity.contentResolver
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = resolver.insert(collection, values) ?: return ""
        val out = resolver.openOutputStream(uri)
        if (out == null) {
            resolver.delete(uri, null, null)
            return ""
        }
        val id = UUID.randomUUID().toString()
        synchronized(saves) { saves[id] = Save(uri, out) }
        return id
    }

    @JavascriptInterface
    fun write(id: String, data: String): Boolean {
        val save = synchronized(saves) { saves[id] } ?: return false
        return try {
            save.out.write(Base64.decode(data, Base64.DEFAULT))
            true
        } catch (e: Exception) {
            false
        }
    }

    @JavascriptInterface
    fun finish(id: String): String {
        val save = synchronized(saves) { saves.remove(id) } ?: return ""
        return try {
            save.out.close()
            val values = ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }
            activity.contentResolver.update(save.uri, values, null, null)
            folder
        } catch (e: Exception) {
            activity.contentResolver.delete(save.uri, null, null)
            ""
        }
    }

    @JavascriptInterface
    fun abort(id: String) {
        val save = synchronized(saves) { saves.remove(id) } ?: return
        runCatching { save.out.close() }
        runCatching { activity.contentResolver.delete(save.uri, null, null) }
    }

    @JavascriptInterface
    fun keepAwake(on: Boolean) = activity.keepAwake(on)

    @JavascriptInterface
    fun sharedName(): String = activity.sharedName()
}
