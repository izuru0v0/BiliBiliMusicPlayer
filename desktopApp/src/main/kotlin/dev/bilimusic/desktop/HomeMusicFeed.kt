package dev.bilimusic.desktop

internal class HomeMusicFeed {
    private val keywords = listOf("原创音乐", "官方MV", "翻唱", "音乐现场", "新歌")
    private val pages = IntArray(keywords.size) { 1 }
    private val exhausted = BooleanArray(keywords.size)
    private val candidates = linkedMapOf<String, BiliVideo>()
    private var cursor = 0

    @Synchronized
    fun collect(
        now: Long, enough: (List<BiliVideo>) -> Boolean,
        fetch: (String, Int) -> BiliPage<BiliVideo>
    ): List<BiliVideo> {
        candidates.entries.removeIf { !isRecent(it.value, now) }
        var requests = 0
        var skipped = 0
        while (!enough(candidates.values.toList()) && requests < 12 && skipped < keywords.size) {
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            val index = cursor % keywords.size
            if (exhausted[index]) {
                cursor++
                skipped++
                continue
            }
            if (requests > 0) Thread.sleep(300)
            val response = fetch(keywords[index], pages[index])
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            pages[index]++
            cursor++
            requests++
            response.items.filter { isRecent(it, now) }.forEach { candidates[it.bvid] = it }
            exhausted[index] = !response.hasMore ||
                (response.items.isNotEmpty() && response.items.all { (it.published ?: Long.MAX_VALUE) < earliestDate(now) })
        }
        while (candidates.size > 400) candidates.remove(candidates.keys.first())
        return candidates.values.toList()
    }

    private fun earliestDate(now: Long): Long = java.time.Instant.ofEpochSecond(now)
        .atZone(java.time.ZoneOffset.UTC).minusYears(3).toEpochSecond()

    fun isRecent(video: BiliVideo, now: Long): Boolean {
        val date = video.published ?: return false
        return date in (earliestDate(now))..(now + 86400)
    }
}
