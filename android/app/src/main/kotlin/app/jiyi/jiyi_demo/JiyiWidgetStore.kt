package app.jiyi.jiyi_demo

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors

/** Only selected circle cards and thumbnails; no account tokens or private routes. */
object JiyiWidgetStore {
    val worker = Executors.newSingleThreadExecutor()
    private fun prefs(context: Context) = context.getSharedPreferences("jiyi_widgets", Context.MODE_PRIVATE)
    private fun images(context: Context) = File(context.cacheDir, "widget-cards").apply { mkdirs() }
    fun cards(context: Context): List<JSONObject> = try {
        val rows = JSONArray(prefs(context).getString("cards", "[]"))
        (0 until rows.length()).map { rows.getJSONObject(it) }.take(12)
    } catch (_: Exception) { emptyList() }

    fun scope(context: Context) = prefs(context).getString("scope", "") ?: ""
    @Synchronized fun nextIndex(context: Context, id: Int): Int {
        val count = cards(context).size
        if (count == 0) return 0
        val index = (prefs(context).getInt("index_$id", 0) + 1) % count
        prefs(context).edit().putInt("index_$id", index).apply()
        return index
    }

    @Synchronized fun save(context: Context, input: Map<*, *>) {
        val scope = (input["scope"] as? String).orEmpty().take(300)
        val rows = if (scope.isEmpty()) emptyList<Any>() else (input["cards"] as? List<*>)?.take(12).orEmpty()
        val output = JSONArray()
        val keep = mutableSetOf<String>()
        for (raw in rows) {
            val row = raw as? Map<*, *> ?: continue
            val id = (row["id"] as? String).orEmpty()
            if (!Regex("[A-Za-z0-9_-]{1,150}").matches(id)) continue
            val card = JSONObject().put("id", id).put("title", (row["title"] as? String).orEmpty().take(120))
                .put("author", (row["author"] as? String).orEmpty().take(60))
                .put("summary", (row["summary"] as? String).orEmpty().take(180))
            val path = row["photoPath"] as? String
            if (!path.isNullOrBlank()) {
                try {
                    val source = File(path).canonicalFile
                    val roots = listOfNotNull(context.filesDir, context.getDir("flutter", Context.MODE_PRIVATE), context.cacheDir, context.getExternalFilesDir(null), context.externalCacheDir).map { it.canonicalFile }
                    if (source.isFile && roots.any { source.path.startsWith(it.path + File.separator) }) {
                        val hash = MessageDigest.getInstance("SHA-256").digest("$scope|$id|${source.length()}|${source.lastModified()}".toByteArray())
                            .joinToString("") { "%02x".format(it) }
                        val thumbnail = File(images(context), "$hash.jpg")
                        if (!thumbnail.exists()) {
                            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                            BitmapFactory.decodeFile(source.path, bounds)
                            var sample = 1
                            while (bounds.outWidth / sample > 800 || bounds.outHeight / sample > 800) sample *= 2
                            val decoded = BitmapFactory.decodeFile(source.path, BitmapFactory.Options().apply { inSampleSize = sample })
                            if (decoded != null) {
                                val ratio = minOf(1.0, 480.0 / decoded.width, 320.0 / decoded.height)
                                val small = Bitmap.createScaledBitmap(decoded, maxOf(1, (decoded.width * ratio).toInt()), maxOf(1, (decoded.height * ratio).toInt()), true)
                                val temporary = File(images(context), "$hash.part")
                                temporary.outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 85, it) }
                                if (!temporary.renameTo(thumbnail)) temporary.delete()
                                if (small !== decoded) small.recycle()
                                decoded.recycle()
                            }
                        }
                        if (thumbnail.isFile) { card.put("thumbnail", thumbnail.name); keep.add(thumbnail.name) }
                    }
                } catch (_: Exception) { /* A card is still usable without its photograph. */ }
            }
            output.put(card)
        }
        prefs(context).edit().putString("scope", scope).putString("cards", output.toString())
            .putLong("updated", System.currentTimeMillis()).commit()
        images(context).listFiles()?.filter { it.isFile && it.name !in keep && (it.name.endsWith(".jpg") || it.name.endsWith(".part")) }?.forEach { it.delete() }
    }

    fun thumbnail(context: Context, card: JSONObject): Bitmap? {
        val name = card.optString("thumbnail")
        if (!Regex("[a-f0-9]{64}\\.jpg").matches(name)) return null
        return try { BitmapFactory.decodeFile(File(images(context), name).path) } catch (_: Exception) { null }
    }

    @Synchronized fun clear(context: Context) {
        prefs(context).edit().clear().commit()
        images(context).listFiles()?.forEach { if (it.isFile) it.delete() }
    }

    @Synchronized fun queue(context: Context, destination: String, id: String? = null) {
        if (destination !in setOf("start", "moment", "discover", "route", "widget_start", "widget_moment", "widget_discovery")) return
        if (destination == "route" && cards(context).none { it.optString("id") == id }) return
        val now = System.currentTimeMillis()
        val p = prefs(context)
        if (now - p.getLong("last_action_time", 0) in 0..1000 && p.getString("last_destination", "") == "$destination:$id") return
        val action = JSONObject().put("id", UUID.randomUUID().toString()).put("destination", destination).put("created", now)
        if (id != null) action.put("discoveryId", id).put("scope", scope(context))
        p.edit().putString("pending_action", action.toString()).putLong("last_action_time", now).putString("last_destination", "$destination:$id").commit()
    }

    @Synchronized fun takeAction(context: Context): Map<String, Any?>? {
        val p = prefs(context)
        val raw = p.getString("pending_action", null) ?: return null
        p.edit().remove("pending_action").commit()
        return try {
            val action = JSONObject(raw)
            val age = System.currentTimeMillis() - action.optLong("created")
            if (age !in 0..300_000) null else mapOf("id" to action.optString("id"), "destination" to action.optString("destination"),
                "discoveryId" to action.optString("discoveryId"), "scope" to action.optString("scope"))
        } catch (_: Exception) { null }
    }
}
