package dev.bilimusic.core

data class LyricWord(val startMs: Long, val durationMs: Long, val text: String)
data class LyricLine(val timeMs: Long, val text: String, val words: List<LyricWord> = emptyList())

private val yrcLine = Regex("""^\[(\d{1,10}),\d{1,10}]""")
private val yrcWord = Regex("""\((\d{1,10}),(\d{1,10}),\d+\)""")

fun parseYrc(source: String): List<LyricLine> = source.lineSequence().mapNotNull { line ->
    val head = yrcLine.find(line) ?: return@mapNotNull null
    val body = line.substring(head.range.last + 1)
    val stamps = yrcWord.findAll(body).toList()
    val words = stamps.mapIndexedNotNull { index, stamp ->
        val end = stamps.getOrNull(index + 1)?.range?.first ?: body.length
        val text = body.substring(stamp.range.last + 1, end)
        if (text.isEmpty()) return@mapIndexedNotNull null
        LyricWord(stamp.groupValues[1].toLong(), stamp.groupValues[2].toLong(), text)
    }
    if (words.none { it.text.isNotBlank() }) return@mapNotNull null
    LyricLine(head.groupValues[1].toLong(), words.joinToString("") { it.text }, words)
}.sortedBy { it.timeMs }.toList()

private val lrcTime = Regex("""\[(\d{1,6}):([0-5]?\d)(?:[.:](\d{1,3}))?]""")
private val lrcOffset = Regex("""\[offset:([+-]?\d{1,9})]""", RegexOption.IGNORE_CASE)

fun parseLrc(source: String): List<LyricLine> {
    val offset = lrcOffset.find(source)?.groupValues?.get(1)?.toLongOrNull() ?: 0L
    return source.lineSequence().flatMap { line ->
        val times = lrcTime.findAll(line).toList()
        val words = line.substring((times.lastOrNull()?.range?.last ?: -1) + 1).trim()
        times.asSequence().map { stamp ->
            val (_, minutes, seconds, fraction) = stamp.groupValues
            val time = minutes.toLong() * 60_000 + seconds.toLong() * 1_000 +
                fraction.padEnd(3, '0').toLong()
            LyricLine((time + offset).coerceAtLeast(0), words)
        }
    }.sortedBy { it.timeMs }.toList().dropLastWhile { it.text.isBlank() }
}

fun List<LyricLine>.lyricAt(positionMs: Long): String =
    getOrNull(nextLyricIndex(positionMs) - 1)?.text.orEmpty()

fun List<LyricLine>.nextLyricIndex(positionMs: Long): Int {
    var low = 0
    var high = size
    while (low < high) {
        val middle = low + (high - low) / 2
        if (this[middle].timeMs <= positionMs) low = middle + 1 else high = middle
    }
    return low
}
