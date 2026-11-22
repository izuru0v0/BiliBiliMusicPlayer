package dev.bilimusic.desktop

import dev.bilimusic.core.Track

internal class HeartRecommendations(
    private val seeds: List<Track>,
    excluded: Collection<String>
) {
    private val seenVideos = excluded.map { it.substringBefore("#p=") }.toMutableSet()
    private val seenTitles = seeds.map { titleKey(it.title) }.filter(String::isNotBlank).toMutableSet()
    private val attempted = mutableSetOf<Pair<String, Int>>()
    private var cursor = 0

    fun collect(target: Int, fetch: (Track, Int) -> List<Track>): List<Track> {
        val result = mutableListOf<Track>()
        var requests = 0
        val slots = seeds.size * 3
        var checked = 0
        var completed = 0
        var failure: Exception? = null
        while (result.size < target && requests < 12 && checked < slots) {
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            val slot = cursor++ % slots
            checked++
            val seed = seeds[slot % seeds.size]
            val source = slot / seeds.size
            if (!attempted.add(seed.id to source)) continue
            requests++
            val candidates = try {
                fetch(seed, source).also { completed++ }
            } catch (restricted: BiliRequestRestricted) {
                attempted.remove(seed.id to source)
                throw restricted
            } catch (interrupted: InterruptedException) {
                throw interrupted
            } catch (error: Exception) {
                attempted.remove(seed.id to source)
                failure = error
                emptyList()
            }
            for (track in candidates) {
                val video = track.id.substringBefore("#p=")
                val title = titleKey(track.title)
                if (video in seenVideos || title.isBlank() || title in seenTitles) continue
                seenVideos.add(video)
                seenTitles.add(title)
                result.add(track)
                if (result.size >= target) break
            }
        }
        if (completed == 0 && failure != null) throw failure
        return result
    }

    private fun titleKey(title: String): String = title
        .replace(Regex("""【[^】]*】|《|》|[（(][^）)]*[）)]"""), "")
        .replace(Regex("""(?i)\b(?:live|official|mv|cover|lyrics)\b|翻唱|动态歌词|无损音质|完整版"""), "")
        .replace(Regex("""^\s*(?:P\s*\d+|\d{1,3})[.、:：_\-]?\s*"""), "")
        .lowercase().filter(Char::isLetterOrDigit)
}
