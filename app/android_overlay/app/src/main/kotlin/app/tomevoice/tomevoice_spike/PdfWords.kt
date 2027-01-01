package app.tomevoice.tomevoice_spike

import android.content.Context
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.font.PDType3Font
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.File
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The words of a PDF's page and where each of them is, so the page view can
 * light the sentence being read on the page itself. PDFBox again, as for the
 * text (PdfText.kt): the letters are the ones the book's text was made from,
 * and the Dart side (page_words.dart) finds its sentences among them.
 *
 * Output contract: "words", one to a line, in the order the page's file has
 * them; "boxes", four numbers for each (left, top, right, bottom) in
 * ten-thousandths of the page as PdfRenderer shows it: its crop box, turned
 * as the page is. A page with no letters (a scan) gives no words.
 *
 * One document is kept open at a time, as its pages are asked for one after
 * another; the activity runs every call on one worker thread.
 */
object PdfWords {
    private var openFile: Triple<String, Long, Long>? = null
    private var doc: PDDocument? = null

    @Synchronized
    fun of(ctx: Context, path: String, index: Int): Map<String, Any> {
        // The file first: PDFBox finds its lists of letters only once open()
        // has shown it the app's assets. A stripper made before that, in an
        // app just started, failed, and every PDF after it until the next start.
        val d = open(ctx, path)
        val stripper = WordStripper()
        if (index in 0 until d.numberOfPages) {
            stripper.startPage = index + 1
            stripper.endPage = index + 1
            stripper.getText(d)
        }
        return mapOf(
            "words" to stripper.words.joinToString("\n"),
            "boxes" to stripper.boxes.toIntArray()
        )
    }

    private fun open(ctx: Context, path: String): PDDocument {
        val file = File(path)
        // The file may be put in the place of another (a book taken in again).
        val key = Triple(path, file.length(), file.lastModified())
        doc?.let { if (openFile == key) return it }
        close()
        PDFBoxResourceLoader.init(ctx.applicationContext)
        val d = PDDocument.load(file)
        doc = d
        openFile = key
        return d
    }

    @Synchronized
    fun close() {
        try {
            doc?.close()
        } catch (_: Exception) {
            // Gone already.
        }
        doc = null
        openFile = null
    }
}

private class WordStripper : PDFTextStripper() {
    val words = ArrayList<String>()
    val boxes = ArrayList<Int>()

    // The page as it is shown.
    private var width = 1f
    private var height = 1f
    private var turned = 0

    /** A word as it is gathered: its letters and the box round them, in points. */
    private class Word {
        val text = StringBuilder()
        var left = Float.MAX_VALUE
        var bottom = Float.MAX_VALUE
        var right = -Float.MAX_VALUE
        var top = -Float.MAX_VALUE

        fun take(x: Float, y: Float) {
            left = min(left, x)
            right = max(right, x)
            bottom = min(bottom, y)
            top = max(top, y)
        }

        fun take(other: Word) {
            text.append(other.text)
            take(other.left, other.bottom)
            take(other.right, other.top)
        }
    }

    override fun startPage(page: PDPage?) {
        super.startPage(page)
        val box = page?.cropBox ?: return
        width = max(1f, box.width)
        height = max(1f, box.height)
        turned = Math.floorMod(page.rotation, 360)
    }

    override fun writeString(text: String?, textPositions: MutableList<TextPosition>?) {
        val found = gather(textPositions ?: return)
        if (found.isEmpty()) return
        if (text == null || text.none { leftward(it) }) {
            for (w in found) add(w.text.toString(), w)
            return
        }
        // Written from right to left: PDFBox has put the letters in the order
        // they are read in, and the glyphs are still in the order they are
        // printed in. Word for word from the other end, or all of them
        // together when the two do not agree.
        val said = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (said.size == found.size) {
            for (i in said.indices) add(said[i], found[found.size - 1 - i])
        } else {
            val all = Word()
            for (w in found) all.take(w)
            add(said.joinToString(""), all)
        }
    }

    /** The glyphs of [positions] as words: parted by a space, or by room for one. */
    private fun gather(positions: List<TextPosition>): List<Word> {
        val out = ArrayList<Word>()
        var word = Word()
        var start = 0f
        var end = 0f
        var base = 0f
        for (p in positions) {
            val letters = p.unicode.orEmpty().filter { !it.isWhitespace() && !it.isISOControl() }
            if (letters.isEmpty()) {
                if (word.text.isNotEmpty()) out.add(word)
                word = Word()
                continue
            }
            val x = p.xDirAdj
            val to = x + p.widthDirAdj
            val y = p.yDirAdj
            val em = emOf(p)
            if (word.text.isNotEmpty() &&
                (max(x - end, start - to) > em * WORD_GAP_EMS || kotlin.math.abs(y - base) > em * LINE_EMS)
            ) {
                out.add(word)
                word = Word()
            }
            start = x
            end = to
            base = y
            word.text.append(letters)
            round(p, em, word)
        }
        if (word.text.isNotEmpty()) out.add(word)
        return out
    }

    /**
     * The size of [p]'s type, in points. A font whose glyphs are drawings
     * (Type 3) says nothing of it: about what its height makes likely.
     */
    private fun emOf(p: TextPosition): Float {
        if (p.font !is PDType3Font) return p.yScale
        return if (p.heightDir > 0f) p.heightDir * 1.7f else p.widthDirAdj * 1.8f
    }

    /** Takes the glyph [p], from under its baseline to over its capitals, into [word]. */
    private fun round(p: TextPosition, em: Float, word: Word) {
        val m = p.textMatrix
        // Up from the baseline, whichever way the line runs.
        val ux = m.getValue(1, 0)
        val uy = m.getValue(1, 1)
        val length = hypot(ux, uy)
        val x = if (length > 0f) ux / length * em else 0f
        val y = if (length > 0f) uy / length * em else em
        for ((fromX, fromY) in arrayOf(m.translateX to m.translateY, p.endX to p.endY)) {
            word.take(fromX - x * BELOW, fromY - y * BELOW)
            word.take(fromX + x * ABOVE, fromY + y * ABOVE)
        }
    }

    private fun add(text: String, word: Word) {
        // From the page's points, up from its foot, to the page as shown.
        val (ax, ay) = shown(word.left, word.bottom)
        val (bx, by) = shown(word.right, word.top)
        words.add(text)
        boxes.add(part(min(ax, bx)))
        boxes.add(part(min(ay, by)))
        boxes.add(part(max(ax, bx)))
        boxes.add(part(max(ay, by)))
    }

    private fun shown(x: Float, y: Float): Pair<Float, Float> = when (turned) {
        90 -> y / height to x / width
        180 -> 1 - x / width to y / height
        270 -> 1 - y / height to 1 - x / width
        else -> x / width to 1 - y / height
    }

    private fun part(v: Float) = if (v.isNaN()) 0 else (v.coerceIn(0f, 1f) * 10_000).roundToInt()

    private companion object {
        /** Room between two glyphs that parts two words, in ems. */
        const val WORD_GAP_EMS = 0.3f

        /** How far a glyph's baseline may be from the one before it in a word, in ems. */
        const val LINE_EMS = 0.8f

        /** How far under and over its baseline a word is lit, in ems. */
        const val BELOW = 0.24f
        const val ABOVE = 0.78f

        fun leftward(c: Char) = when (Character.getDirectionality(c)) {
            Character.DIRECTIONALITY_RIGHT_TO_LEFT,
            Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC -> true
            else -> false
        }
    }
}
