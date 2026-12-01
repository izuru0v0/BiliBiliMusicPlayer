package dev.bilimusic.desktop

import dev.bilimusic.core.LyricLine
import java.awt.*
import java.awt.event.MouseAdapter
import java.awt.event.MouseEvent
import java.awt.font.TextLayout
import java.awt.geom.AffineTransform
import java.awt.geom.Area
import java.awt.geom.Rectangle2D
import javax.swing.*
import kotlin.math.min

internal class DesktopLyricsWindow(owner: JFrame) {
    private var line = ""
    private var nextLine = ""
    private var timedLine: LyricLine? = null
    private var upcoming = false
    private var playbackMs = 0L
    private var timingTrack: String? = null
    private var offsetMs = 0L
    private var twoRows = false
    private var fontSize = 30
    private var jojo = false
    private var transitionStart = 0L
    private val transition = Timer(16) { event ->
        if (!dialog.isVisible || transitionProgress() >= 1.0) (event.source as Timer).stop()
        lyrics.repaint()
    }
    private val dialog = JDialog(null as Frame?, "桌面歌词", false)
    private val translucent = dialog.graphicsConfiguration.device.isWindowTranslucencySupported(
        GraphicsDevice.WindowTranslucency.PERPIXEL_TRANSLUCENT
    )
    private data class Glyphs(val text: String, val font: Font, val context: java.awt.font.FontRenderContext, val layout: TextLayout, val outline: Shape)
    private var currentGlyphs: Glyphs? = null
    private var nextGlyphs: Glyphs? = null

    private val lyrics = object : JComponent() {
        override fun paintComponent(graphics: Graphics) {
            if (line.isBlank() && (!twoRows || nextLine.isBlank())) return
            val g = graphics.create() as Graphics2D
            try {
                g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON)
                val stacked = twoRows && nextLine.isNotBlank()
                val progress = transitionProgress()
                val remaining = 1.0 - progress
                val motion = if (jojo) remaining * remaining else 0.0
                drawLine(g, line, if (stacked) height * .29 else height * .5, true, motion, stacked)
                if (stacked) drawLine(g, nextLine, height * .75, false, 0.0, true)
            } finally {
                g.dispose()
            }
        }

        private fun drawLine(g: Graphics2D, words: String, y: Double, active: Boolean, motion: Double, stacked: Boolean) {
                if (words.isBlank()) return
                val size = (if (active) fontSize else (fontSize * .78).toInt()).coerceAtLeast(12)
                val font = Font(desktopFont, if (jojo && active) Font.BOLD or Font.ITALIC else Font.BOLD, size)
                val cached = if (active) currentGlyphs else nextGlyphs
                val glyphs = cached?.takeIf {
                    it.text == words && it.font == font &&
                        it.context == g.fontRenderContext
                } ?: TextLayout(words, font, g.fontRenderContext).let {
                    Glyphs(words, font, g.fontRenderContext, it, it.getOutline(null))
                }
                if (active) currentGlyphs = glyphs else nextGlyphs = glyphs
                val text = glyphs.layout
                val bounds = text.bounds
                val scale = min(1.0 + motion * .14, min(
                    (width - 52).coerceAtLeast(1) / bounds.width.coerceAtLeast(1.0),
                    ((if (stacked) height * .43 else height * .85) - 8).coerceAtLeast(1.0) /
                        bounds.height.coerceAtLeast(1.0),
                ))
                val transform = AffineTransform.getTranslateInstance(width / 2.0 - 17 * motion, y + 7 * motion).apply {
                    rotate(-.10 * motion)
                    shear(-.12 * motion, 0.0)
                    scale(scale, scale)
                    translate(-bounds.centerX, -bounds.centerY)
                }
                val outline = transform.createTransformedShape(glyphs.outline)
                if (jojo && active) {
                    val shadow = AffineTransform.getTranslateInstance(3 + 6 * motion, 3 + 3 * motion)
                    g.color = Color(161, 51, 216)
                    g.fill(shadow.createTransformedShape(outline))
                }
                g.stroke = BasicStroke(if (jojo && active) 5f else 4f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND)
                g.color = Color(0, 0, 0, 220)
                g.draw(outline)
                g.color = when {
                    !active || upcoming -> Color(208, 205, 195)
                    jojo -> Color(255, 214, 74)
                    else -> Color.WHITE
                }
                g.fill(outline)
                if (active && !upcoming) {
                    var completed = 0
                    var start = 0
                    val fill = Area()
                    for (word in timedLine?.words.orEmpty()) {
                        val end = start + word.text.length
                        if (end > text.characterCount || playbackMs < word.startMs) break
                        val progress = ((playbackMs - word.startMs).toDouble() /
                            word.durationMs.coerceAtLeast(1)).coerceIn(0.0, 1.0)
                        if (progress == 1.0 && start == completed) {
                            completed = end
                        } else if (progress > 0.0 && end > start) {
                            val syllable = Area(text.getLogicalHighlightShape(start, end))
                            val b = syllable.bounds2D
                            syllable.intersect(Area(Rectangle2D.Double(b.x, b.y, b.width * progress, b.height)))
                            fill.add(syllable)
                        }
                        start = end
                    }
                    if (completed > 0) fill.add(Area(text.getLogicalHighlightShape(0, completed)))
                    if (!fill.isEmpty) {
                        val highlight = g.create() as Graphics2D
                        try {
                            highlight.clip(transform.createTransformedShape(fill))
                            highlight.color = if (jojo) Color(216, 140, 255) else accent
                            highlight.fill(outline)
                        } finally { highlight.dispose() }
                    }
                }
        }
    }
    private val grip = JLabel("◢").apply {
        foreground = Color.WHITE
        cursor = Cursor.getPredefinedCursor(Cursor.SE_RESIZE_CURSOR)
        toolTipText = "拖动调整大小"
    }
    private val offsetButton = control("+30.0 秒").apply {
        text = "0.0 秒"
        toolTipText = "重置歌词时间"
        addActionListener { setOffset(0) }
    }
    private val controls = JPanel(FlowLayout(FlowLayout.RIGHT, 5, 3)).apply {
        isOpaque = false
        add(control("A−").apply {
            toolTipText = "缩小歌词"
            addActionListener { changeSize(-2) }
        })
        add(control("A+").apply {
            toolTipText = "放大歌词"
            addActionListener { changeSize(2) }
        })
        add(control("单行").apply {
            toolTipText = "切换单行或双行歌词"
            addActionListener {
                twoRows = !twoRows
                text = if (twoRows) "双行" else "单行"
                lyrics.repaint()
            }
        })
        add(control("延后").apply {
            toolTipText = "歌词延后 0.5 秒"
            addActionListener { setOffset(offsetMs - 500) }
        })
        add(offsetButton)
        add(control("提前").apply {
            toolTipText = "歌词提前 0.5 秒"
            addActionListener { setOffset(offsetMs + 500) }
        })
        add(control("取消置顶").apply {
            addActionListener {
                dialog.isAlwaysOnTop = !dialog.isAlwaysOnTop
                text = if (dialog.isAlwaysOnTop) "取消置顶" else "置顶"
            }
        })
        add(control("×").apply {
            toolTipText = "关闭桌面歌词"
            addActionListener { dialog.isVisible = false }
        })
        if (translucent) add(grip)
    }

    private fun control(label: String) = HoverButton(label).apply {
        background = panelColor
        foreground = accent
        font = Font(desktopFont, Font.BOLD, 13)
        border = BorderFactory.createEmptyBorder(3, 10, 3, 10)
        val metrics = getFontMetrics(font)
        preferredSize = Dimension(maxOf(44, metrics.stringWidth(label) + 26), 30)
    }
    private val surface = object : JPanel(BorderLayout()) {
        override fun paintComponent(graphics: Graphics) {
            super.paintComponent(graphics)
            if (translucent) {
                graphics.color = Color(0, 0, 0, 1)
                graphics.fillRect(0, 0, width, height)
            }
        }
    }

    init {
        dialog.isUndecorated = translucent
        if (translucent) dialog.background = Color(0, 0, 0, 0)
        surface.isOpaque = !translucent
        surface.background = Color(25, 25, 27)
        val toolbar = JPanel(BorderLayout()).apply {
            isOpaque = false
            preferredSize = Dimension(1, 36)
            add(controls, BorderLayout.EAST)
        }
        surface.add(toolbar, BorderLayout.NORTH)
        surface.add(lyrics, BorderLayout.CENTER)
        controls.isVisible = !translucent
        if (translucent) {
            val hover = object : MouseAdapter() {
                override fun mouseEntered(event: MouseEvent) { controls.isVisible = true }
                override fun mouseExited(event: MouseEvent) {
                    val point = SwingUtilities.convertPoint(event.component, event.point, surface)
                    if (!surface.contains(point)) controls.isVisible = false
                }
            }
            (listOf(surface, toolbar, controls, lyrics) + controls.components).forEach {
                it.addMouseListener(hover)
            }
            val move = dragHandler { origin, dx, dy ->
                dialog.setLocation(origin.x + dx, origin.y + dy)
            }
            listOf(lyrics, toolbar).forEach {
                it.addMouseListener(move)
                it.addMouseMotionListener(move)
            }
            val resize = dragHandler { origin, dx, dy ->
                dialog.setSize(
                    (origin.width + dx).coerceAtLeast(dialog.minimumSize.width),
                    (origin.height + dy).coerceAtLeast(dialog.minimumSize.height)
                )
            }
            grip.addMouseListener(resize)
            grip.addMouseMotionListener(resize)
        }
        dialog.contentPane = surface
        dialog.isAlwaysOnTop = true
        dialog.isResizable = true
        dialog.defaultCloseOperation = WindowConstants.HIDE_ON_CLOSE
        dialog.minimumSize = Dimension(maxOf(320, controls.preferredSize.width + 16), 116)
        dialog.setSize(700, 140)
        dialog.setLocationRelativeTo(owner)
    }

    val isVisible: Boolean get() = dialog.isVisible

    fun toggle() {
        controls.components.filterIsInstance<JButton>().forEach {
            it.background = panelColor
            it.foreground = accent
        }
        dialog.isVisible = !dialog.isVisible
    }
    fun dispose() {
        transition.stop()
        dialog.dispose()
    }

    fun update(line: String, jojoStyle: Boolean, nextLine: String = "") {
        if (this.line == line && this.nextLine == nextLine && jojo == jojoStyle) return
        if (jojoStyle && line.isNotBlank() && (this.line != line || !jojo)) {
            transitionStart = System.nanoTime()
            transition.restart()
        }
        this.line = line
        this.nextLine = nextLine
        jojo = jojoStyle
        lyrics.repaint()
    }

    fun showUpcoming(value: Boolean) {
        if (upcoming == value) return
        upcoming = value
        lyrics.repaint()
    }

    fun updateTiming(line: LyricLine?, positionMs: Long) {
        val needsRepaint = timedLine != line || (line?.words?.isNotEmpty() == true && playbackMs != positionMs)
        timedLine = line
        playbackMs = positionMs
        if (needsRepaint) lyrics.repaint()
    }

    fun adjustedPosition(trackId: String?, positionMs: Long): Long {
        if (timingTrack != trackId) {
            timingTrack = trackId
            setOffset(0)
        }
        return positionMs + offsetMs
    }

    private fun setOffset(value: Long) {
        offsetMs = value.coerceIn(-30_000, 30_000)
        val sign = if (offsetMs > 0) "+" else ""
        offsetButton.text = String.format(java.util.Locale.ROOT, "%s%.1f 秒", sign, offsetMs / 1000.0)
    }

    private fun transitionProgress(): Double =
        ((System.nanoTime() - transitionStart) / 240_000_000.0).coerceIn(0.0, 1.0)

    private fun changeSize(delta: Int) {
        fontSize = (fontSize + delta).coerceIn(14, 54)
        lyrics.repaint()
    }

    private fun dragHandler(move: (Rectangle, Int, Int) -> Unit) = object : MouseAdapter() {
        private var pressedAt: Point? = null
        private var origin = Rectangle()

        override fun mousePressed(event: MouseEvent) {
            if (!SwingUtilities.isLeftMouseButton(event)) return
            pressedAt = event.locationOnScreen
            origin = dialog.bounds
        }

        override fun mouseDragged(event: MouseEvent) {
            val start = pressedAt ?: return
            move(origin, event.xOnScreen - start.x, event.yOnScreen - start.y)
        }

        override fun mouseReleased(event: MouseEvent) { pressedAt = null }
    }
}
