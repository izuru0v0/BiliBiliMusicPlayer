package dev.bilimusic.desktop

import dev.bilimusic.core.LyricLine
import dev.bilimusic.core.parseLrc
import dev.bilimusic.core.parseYrc
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs

internal class OnlineLyrics {
    private val cache = object : LinkedHashMap<Triple<String, String, Int>, List<LyricLine>>(64, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Triple<String, String, Int>, List<LyricLine>>) =
            size > 128
    }

    fun find(title: String, creator: String, duration: Int): List<LyricLine> {
        val key = Triple(title, creator, duration)
        synchronized(cache) { cache[key] }?.let { return it }
        val names = searchNames(title)
        val aliases = names.map(::normalize).filter(String::isNotBlank).toSet()
        val contributors = (names + creator).map(::normalize).toSet()
        val candidates = names.take(4)
        var successfulSearch = false
        var lastError: Exception? = null
        fun lookup(fetch: () -> List<LyricLine>?): List<LyricLine>? = try {
            fetch().also { successfulSearch = true }
        } catch (failure: Exception) {
            lastError = failure
            null
        }
        for (query in candidates) {
            if (Thread.currentThread().isInterrupted) return emptyList()
            val best = lookup { netease(query, aliases, contributors, duration) } ?: lookup {
            val results = JSONArray(request("https://lrclib.net/api/search?q=${encode(query)}"))
            val best = (0 until results.length()).mapNotNull { index ->
                val entry = results.optJSONObject(index) ?: return@mapNotNull null
                if (normalize(entry.optString("trackName")) !in aliases || entry.isNull("syncedLyrics"))
                    return@mapNotNull null
                val difference = abs(entry.optDouble("duration", -1.0) - duration)
                if (difference > tolerance(duration)) return@mapNotNull null
                val lyrics = parseLrc(entry.optString("syncedLyrics"))
                if (lyrics.none { it.text.isNotBlank() }) return@mapNotNull null
                val score = difference + if (normalize(entry.optString("artistName")) in contributors) 0 else 12
                score to lyrics
            }.minByOrNull { it.first }?.second
            best
            }
            if (best != null) {
                synchronized(cache) { cache[key] = best }
                return best
            }
        }
        if (!successfulSearch) lastError?.let { throw it }
        return emptyList()
    }

    private fun netease(query: String, aliases: Set<String>, contributors: Set<String>, duration: Int): List<LyricLine>? {
        val base = "https://music.163.com"
        val response = JSONObject(request("$base/api/search/get?s=${encode(query)}&type=1&limit=30", base))
        check(response.optInt("code") == 200)
        val songs = response.optJSONObject("result")?.optJSONArray("songs") ?: return null
        val candidates = (0 until songs.length()).mapNotNull { index ->
            val song = songs.optJSONObject(index) ?: return@mapNotNull null
            if (normalize(song.optString("name")) !in aliases) return@mapNotNull null
            val difference = abs(song.optLong("duration", -1000) / 1000.0 - duration)
            if (difference > tolerance(duration)) return@mapNotNull null
            val artists = song.optJSONArray("artists") ?: JSONArray()
            val artistMatched = (0 until artists.length()).any {
                normalize(artists.optJSONObject(it)?.optString("name").orEmpty()) in contributors
            }
            song.getLong("id") to (difference + if (artistMatched) 0 else 12)
        }.sortedBy { it.second }.take(3)
        for ((id, _) in candidates) {
            if (Thread.currentThread().isInterrupted) return null
            val timed = runCatching {
                val response = JSONObject(request("$base/api/song/lyric/v1?id=$id&lv=1&yv=1", base))
                parseYrc(response.optJSONObject("yrc")?.optString("lyric").orEmpty())
            }.getOrDefault(emptyList())
            if (timed.isNotEmpty()) return timed
            val lines = runCatching {
                val response = JSONObject(request("$base/api/song/lyric?id=$id&lv=1", base))
                check(response.optInt("code") == 200)
                parseLrc(response.optJSONObject("lrc")?.optString("lyric").orEmpty())
            }.getOrElse { failure ->
                if (Thread.currentThread().isInterrupted) throw failure
                emptyList()
            }
            if (lines.any { it.text.isNotBlank() }) return lines
        }
        return null
    }

    private fun request(url: String, referer: String? = null): String {
        val connection = URI(url).toURL().openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 4_000
            connection.readTimeout = 4_000
            connection.setRequestProperty("User-Agent", "BiliMusic (lyrics lookup)")
            referer?.let { connection.setRequestProperty("Referer", "$it/") }
            return connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            connection.disconnect()
        }
    }

    private fun encode(value: String) = URLEncoder.encode(value, "UTF-8")
    private fun tolerance(duration: Int) = (duration * .04).coerceIn(6.0, 12.0)
    private fun normalize(value: String) = cleanName(value).lowercase().filter(Char::isLetterOrDigit)

    private fun cleanName(value: String): String = value
        .replace(Regex("""(?i)[（(](?:official\s*(?:audio|video)|lyrics?|歌词版|动态歌词|无损音质|高音质|高清|完整版|纯享版)[）)]"""), " ")
        .replace(Regex("""(?i)【(?:无损|高音质|高清|动态歌词|歌词|4k|hi-res|mv|official)[^】]*】"""), " ")
        .replace(Regex("""(?i)^\s*(?:p\s*\d+\s*[.、:：_\-]?|\d{1,3}\s*[.、:：_\-])\s*"""), "")
        .trim()

    private fun searchNames(title: String): List<String> {
        val cleaned = cleanName(title)
        val quoted = songTitle.findAll(cleaned).map { cleanName(it.groupValues[1]) }.toList()
        val bracketed = Regex("""【([^】]+)】""").findAll(cleaned)
            .map { cleanName(it.groupValues[1]) }.filter {
                it.length in 2..30 && !Regex("(?i)无损|音质|歌词|合集|精选|playlist|hi-res").containsMatchIn(it)
            }.toList()
        val parts = titleSeparator.split(cleaned).map(::cleanName)
        return (quoted + bracketed + parts + cleaned).filter(String::isNotBlank).distinct()
    }

    private companion object {
        val decorations = Regex("""【[^】]*】""")
        val songTitle = Regex("""《([^》]+)》""")
        val titleSeparator = Regex("""\s*[-–—|｜]\s*|\s+/\s+""")
    }
}
