package dev.bilimusic.desktop

import dev.bilimusic.core.LyricLine
import dev.bilimusic.core.nextLyricIndex

internal data class DesktopLyricFrame(
    val text: String,
    val nextText: String,
    val timedLine: LyricLine?,
    val upcoming: Boolean
)

internal fun desktopLyricFrame(lines: List<LyricLine>, positionMs: Long): DesktopLyricFrame {
    val nextIndex = lines.nextLyricIndex(positionMs)
    val current = lines.getOrNull(nextIndex - 1)
    val upcoming = current == null || current.text.isBlank()
    val index = if (upcoming) {
        (nextIndex until lines.size).firstOrNull { lines[it].text.isNotBlank() }
            ?: lines.indexOfLast { it.text.isNotBlank() }
    } else nextIndex - 1
    val selected = lines.getOrNull(index)
    val next = ((index + 1) until lines.size).firstOrNull { lines[it].text.isNotBlank() }
    return DesktopLyricFrame(
        selected?.text.orEmpty(), next?.let { lines[it].text }.orEmpty(),
        if (upcoming) null else current, upcoming && selected != null
    )
}
