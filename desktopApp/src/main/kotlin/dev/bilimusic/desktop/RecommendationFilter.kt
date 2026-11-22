package dev.bilimusic.desktop

internal object RecommendationFilter {
    private val nonMusic = Regex(
        "(?i)搞笑|鬼畜|整活|恶搞|盘点|解说|教程|教学|乐评|测评|reaction|挑战|新闻|资讯|热搜|抽象|玩梗"
    )
    private val musicCategory = Regex("(?i)音乐|翻唱|演奏|演唱|MV|VOCALOID|虚拟歌手")
    private val decorations = Regex(
        """(?i)无损音质|高音质|动态歌词|完整版|纯享版|官方MV|官方音频|official\s*(?:music\s*)?(?:video|audio)|lyrics?"""
    )

    fun titleKey(title: String): String {
        val quoted = Regex("《([^》]+)》").find(title)?.groupValues?.get(1)
        return (quoted ?: title)
            .replace(Regex("【(?:无损|高音质|动态歌词|官方|高清|4K|Hi-Res)[^】]*】|[（(][^）)]*[）)]"), "")
            .replace(decorations, "").lowercase().filter(Char::isLetterOrDigit)
    }

    fun isMusic(video: BiliVideo): Boolean {
        val pieces = video.duration.trim().split(':').map { it.toIntOrNull() ?: return false }
        if (pieces.size !in 1..3 || pieces.any { it < 0 } || pieces.drop(1).any { it >= 60 }) return false
        val seconds = pieces.fold(0L) { sum, piece -> sum * 60 + piece }
        if (seconds !in 45L..1200L) return false
        if (nonMusic.containsMatchIn(video.title)) return false
        return video.category.isBlank() || musicCategory.containsMatchIn(video.category)
    }

    fun choose(
        pool: List<BiliVideo>, excluded: Set<String>, seen: Set<String>,
        seenTitles: Set<String>, hidden: Set<String>, blocked: Set<String>, count: Int = 10
    ): List<BiliVideo> {
        val titles = seenTitles.toMutableSet()
        val authors = mutableMapOf<String, Int>()
        return pool.shuffled().distinctBy(BiliVideo::bvid).filter { video ->
            val key = titleKey(video.title)
            if (!isMusic(video) || video.bvid in excluded || video.bvid in seen ||
                video.bvid in hidden || video.author in blocked || key.isBlank() || key in titles) return@filter false
            val authorCount = authors[video.author] ?: 0
            if (video.author.isNotBlank() && authorCount >= 2) return@filter false
            titles.add(key)
            authors[video.author] = authorCount + 1
            true
        }.take(count)
    }
}
