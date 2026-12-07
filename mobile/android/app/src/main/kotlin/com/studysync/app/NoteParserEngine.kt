package com.studysync.app

import android.database.sqlite.SQLiteDatabase
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.util.Base64
import android.util.Xml
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.StringReader
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.zip.ZipFile
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object NoteParserEngine {

    private data class BBox(
        val minX: Double,
        val minY: Double,
        val maxX: Double,
        val maxY: Double
    ) {
        fun overlapsOrNear(other: BBox, margin: Double = 24.0): Boolean {
            return !(maxX + margin < other.minX ||
                other.maxX + margin < minX ||
                maxY + margin < other.minY ||
                other.maxY + margin < minY)
        }

        fun union(other: BBox): BBox {
            return BBox(
                minX = min(minX, other.minX),
                minY = min(minY, other.minY),
                maxX = max(maxX, other.maxX),
                maxY = max(maxY, other.maxY)
            )
        }
    }

    private data class RawAnn(
        val role: String,
        val colorArgb: Long,
        val hueDeg: Double,
        val saturation: Double,
        val value: Double,
        val bbox: BBox,
        var strokeCount: Int = 1,
        val textHint: String? = null,
        val timestampIso: String? = null
    )

    fun parseFileToJson(
        file: File,
        cacheDir: File,
        overrideTitle: String? = null,
        stableKey: String? = null
    ): String {
        val ext = file.extension.lowercase(Locale.ROOT)
        return when (ext) {
            "nsa" -> parseNoteshelf(file, cacheDir, overrideTitle, stableKey)
            "pdf" -> parsePdf(file, sourceFormat = "pdf", overrideTitle = overrideTitle, stableKey = stableKey)
            "goodnotes" -> parseGoodnotes(file, cacheDir, overrideTitle, stableKey)
            else -> throw IllegalArgumentException("Desteklenmeyen not uzantısı: .$ext")
        }
    }

    private fun parseNoteshelf(
        file: File,
        cacheDir: File,
        overrideTitle: String? = null,
        stableKey: String? = null
    ): String {
        val warnings = JSONArray()
        val pagesOut = JSONArray()
        var docTitle = file.nameWithoutExtension
        var notebookId = sha256(file.name).take(16)
        var courseName: String? = null

        ZipFile(file).use { zip ->
            val entries = zip.entries().toList()
            val entryByLower = entries.associateBy { it.name.lowercase(Locale.ROOT) }

            val docEntry = entries.firstOrNull {
                val lower = it.name.lowercase(Locale.ROOT)
                lower == "document.plist" || lower.endsWith("/document.plist")
            }

            var docDict: Map<String, Any?> = emptyMap()
            if (docEntry != null) {
                val rawDoc = zip.getInputStream(docEntry).readBytes()
                val header = String(rawDoc.take(8).toByteArray(), Charsets.US_ASCII)
                if (header.startsWith("bplist")) {
                    warnings.put("Document.plist binary formatında; sayfalar Annotations üzerinden tarandı.")
                } else {
                    val parsed = parseXmlPlist(rawDoc.toString(Charsets.UTF_8))
                    if (parsed is Map<*, *>) {
                        @Suppress("UNCHECKED_CAST")
                        docDict = parsed as Map<String, Any?>
                    }
                }
            } else {
                warnings.put("Document.plist arşiv içinde bulunamadı; Annotations tarandı.")
            }

            (docDict["uuid"] ?: docDict["id"])?.toString()?.takeIf { it.isNotBlank() }?.let {
                notebookId = it
            }
            (docDict["title"] ?: docDict["name"])?.toString()?.takeIf { it.isNotBlank() }?.let {
                docTitle = it
            }
            (docDict["courseName"] ?: docDict["course"])?.toString()?.takeIf { it.isNotBlank() }?.let {
                courseName = it
            }
            overrideTitle?.trim()?.takeIf { it.isNotEmpty() }?.let {
                docTitle = it
            }
            stableKey?.trim()?.takeIf { it.isNotEmpty() }?.let {
                notebookId = sha256(it).take(16)
            }

            val templateHashes = mutableMapOf<String, String>()
            for (entry in entries) {
                val lower = entry.name.lowercase(Locale.ROOT)
                if ((lower.startsWith("templates/") || lower.contains("/templates/")) && !entry.isDirectory) {
                    val digest = sha256Bytes(zip.getInputStream(entry).readBytes())
                    val base = File(lower).name
                    templateHashes[base] = digest
                    templateHashes[File(lower).nameWithoutExtension] = digest
                }
            }
            val defaultTemplateHash = if (templateHashes.isEmpty()) {
                ""
            } else {
                sha256(templateHashes.values.sorted().joinToString("|"))
            }

            @Suppress("UNCHECKED_CAST")
            val rawPagesList = (docDict["pages"] ?: docDict["Pages"]) as? List<Any?>
            val pageMetas = mutableListOf<Map<String, Any?>>()
            if (!rawPagesList.isNullOrEmpty()) {
                for (item in rawPagesList) {
                    when (item) {
                        is String -> pageMetas.add(mapOf("uuid" to item))
                        is Map<*, *> -> {
                            @Suppress("UNCHECKED_CAST")
                            pageMetas.add(item as Map<String, Any?>)
                        }
                    }
                }
            } else {
                entries.filter {
                    val l = it.name.lowercase(Locale.ROOT)
                    (l.startsWith("annotations/") || l.contains("/annotations/")) && !it.isDirectory
                }.sortedBy { it.name }.forEach { e ->
                    val stem = File(e.name).nameWithoutExtension
                    if (stem.isNotBlank()) {
                        pageMetas.add(mapOf("uuid" to stem))
                    }
                }
            }

            pageMetas.forEachIndexed { idx, meta ->
                val pageId = (meta["uuid"] ?: meta["id"] ?: meta["pageId"] ?: "page-${idx + 1}").toString()
                val lastUpdatedIso = parseTimestampIso(meta["lastUpdated"] ?: meta["modifiedDate"] ?: meta["updatedAt"])
                val explicitSession = (meta["sessionDate"] ?: meta["session_date"])?.toString()
                val sessionDate = explicitSession ?: lastUpdatedIso?.take(10)
                val tplKey = (meta["template"] ?: meta["templateName"] ?: "").toString().lowercase(Locale.ROOT)
                val tplHash = templateHashes[tplKey] ?: defaultTemplateHash

                val recognitionText = readRecognitionText(zip, entries, pageId)
                val annotations = readAnnotationsFromZip(zip, entryByLower, entries, pageId, cacheDir, warnings)

                val annArray = JSONArray()
                for (ann in annotations) {
                    annArray.put(
                        JSONObject().apply {
                            put("role", ann.role)
                            put("color_argb", ann.colorArgb)
                            put("hue_deg", ann.hueDeg)
                            put("saturation", ann.saturation)
                            put("value", ann.value)
                            put(
                                "bbox",
                                JSONObject().apply {
                                    put("min_x", ann.bbox.minX)
                                    put("min_y", ann.bbox.minY)
                                    put("max_x", ann.bbox.maxX)
                                    put("max_y", ann.bbox.maxY)
                                }
                            )
                            put("stroke_count", ann.strokeCount)
                            if (ann.textHint != null) put("text_hint", ann.textHint)
                            if (ann.timestampIso != null) put("timestamp", ann.timestampIso)
                        }
                    )
                }

                val hashSeed = "$pageId|$recognitionText|$tplHash|${lastUpdatedIso ?: ""}|${annArray}"
                pagesOut.put(
                    JSONObject().apply {
                        put("page_id", pageId)
                        put("page_index", idx + 1)
                        if (lastUpdatedIso != null) put("last_updated", lastUpdatedIso)
                        if (sessionDate != null) put("session_date", sessionDate)
                        put("text_content", recognitionText)
                        put("template_hash", tplHash)
                        put("annotations", annArray)
                        put("content_hash", sha256(hashSeed))
                    }
                )
            }
        }

        return JSONObject().apply {
            put("notebook_id", notebookId)
            put("title", docTitle)
            put("source_path", file.absolutePath)
            put("source_format", "noteshelf")
            if (courseName != null) put("course_name", courseName)
            put("pages", pagesOut)
            put("parse_warnings", warnings)
        }.toString()
    }

    private fun parsePdf(
        file: File,
        sourceFormat: String,
        overrideTitle: String? = null,
        stableKey: String? = null
    ): String {
        val warnings = JSONArray()
        val pagesOut = JSONArray()
        val mtimeIso = epochMsToIso(file.lastModified())
        val sessionDate = mtimeIso.take(10)
        val fileDigest = sha256Bytes(file.readBytes()).take(16)
        val effectiveTitle = overrideTitle?.trim()?.takeIf { it.isNotEmpty() } ?: file.nameWithoutExtension
        val effectiveId = if (!stableKey.isNullOrBlank()) {
            sha256(stableKey.trim()).take(16)
        } else {
            sha256(file.name).take(16)
        }
        val displayName = if (!overrideTitle.isNullOrBlank()) "${overrideTitle.trim()}.pdf" else file.name

        var pfd: ParcelFileDescriptor? = null
        var renderer: PdfRenderer? = null
        try {
            pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            renderer = PdfRenderer(pfd)
            val count = renderer.pageCount
            val maxRendered = min(count, 5)
            if (count > 5) {
                warnings.put("PDF $count sayfa içeriyor; hızlı işleme için ilk 5 sayfanın görseli üretildi.")
            }
            for (i in 0 until count) {
                var imgB64: String? = null
                if (i < maxRendered) {
                    val page = renderer.openPage(i)
                    try {
                        val scale = min(2.0f, 1280.0f / max(page.width, page.height).coerceAtLeast(1))
                        val w = (page.width * scale).roundToInt().coerceAtLeast(1)
                        val h = (page.height * scale).roundToInt().coerceAtLeast(1)
                        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        val canvas = Canvas(bitmap)
                        canvas.drawColor(Color.WHITE)
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val baos = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 78, baos)
                        bitmap.recycle()
                        imgB64 = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                    } finally {
                        page.close()
                    }
                }
                val pageId = "$effectiveTitle-p${i + 1}"
                val pageHash = sha256("$pageId|$fileDigest|${imgB64?.take(64) ?: ""}")
                pagesOut.put(
                    JSONObject().apply {
                        put("page_id", pageId)
                        put("page_index", i + 1)
                        put("last_updated", mtimeIso)
                        put("session_date", sessionDate)
                        put("text_content", "PDF Sayfa ${i + 1} ($displayName)")
                        put("template_hash", fileDigest)
                        put("annotations", JSONArray())
                        if (imgB64 != null) put("image_bytes_b64", imgB64)
                        put("content_hash", pageHash)
                    }
                )
            }
        } catch (e: Exception) {
            warnings.put("PdfRenderer hatası: ${e.message}")
            pagesOut.put(
                JSONObject().apply {
                    put("page_id", "$effectiveTitle-p1")
                    put("page_index", 1)
                    put("last_updated", mtimeIso)
                    put("session_date", sessionDate)
                    put("text_content", "PDF belgesi: $displayName")
                    put("template_hash", fileDigest)
                    put("annotations", JSONArray())
                    put("content_hash", sha256("$displayName|$fileDigest"))
                }
            )
        } finally {
            try {
                renderer?.close()
            } catch (_: Exception) {
            }
            try {
                pfd?.close()
            } catch (_: Exception) {
            }
        }

        return JSONObject().apply {
            put("notebook_id", effectiveId)
            put("title", effectiveTitle)
            put("source_path", file.absolutePath)
            put("source_format", sourceFormat)
            put("pages", pagesOut)
            put("parse_warnings", warnings)
        }.toString()
    }

    private fun parseGoodnotes(
        file: File,
        cacheDir: File,
        overrideTitle: String? = null,
        stableKey: String? = null
    ): String {
        val mtimeIso = epochMsToIso(file.lastModified())
        val sessionDate = mtimeIso.take(10)
        val warnings = JSONArray()
        val effectiveTitle = overrideTitle?.trim()?.takeIf { it.isNotEmpty() } ?: file.nameWithoutExtension
        val effectiveId = if (!stableKey.isNullOrBlank()) {
            sha256(stableKey.trim()).take(16)
        } else {
            sha256(file.name).take(16)
        }
        val displayName = if (!overrideTitle.isNullOrBlank()) "${overrideTitle.trim()}.goodnotes" else file.name

        try {
            ZipFile(file).use { zip ->
                val pdfEntry = zip.entries().toList().firstOrNull {
                    !it.isDirectory && it.name.lowercase(Locale.ROOT).endsWith(".pdf")
                }
                if (pdfEntry != null) {
                    val tmpPdf = File.createTempFile("gn_embedded_", ".pdf", cacheDir)
                    try {
                        zip.getInputStream(pdfEntry).use { input ->
                            FileOutputStream(tmpPdf).use { output -> input.copyTo(output) }
                        }
                        if (file.lastModified() > 0L) {
                            try {
                                tmpPdf.setLastModified(file.lastModified())
                            } catch (_: Exception) {
                            }
                        }
                        val parsed = JSONObject(
                            parsePdf(
                                tmpPdf,
                                sourceFormat = "goodnotes",
                                overrideTitle = effectiveTitle,
                                stableKey = stableKey ?: file.name
                            )
                        )
                        parsed.put("title", effectiveTitle)
                        parsed.put("source_path", file.absolutePath)
                        parsed.put("notebook_id", effectiveId)
                        return parsed.toString()
                    } finally {
                        tmpPdf.delete()
                    }
                }
            }
        } catch (_: Exception) {
        }

        warnings.put("Goodnotes içinde gömülü PDF bulunamadı; Goodnotes'tan PDF dışa aktarımı önerilir.")
        val pagesOut = JSONArray().put(
            JSONObject().apply {
                put("page_id", "$effectiveTitle-p1")
                put("page_index", 1)
                put("last_updated", mtimeIso)
                put("session_date", sessionDate)
                put("text_content", "Goodnotes defteri: $displayName")
                put("template_hash", effectiveId)
                put("annotations", JSONArray())
                put("content_hash", sha256("$displayName|$mtimeIso"))
            }
        )
        return JSONObject().apply {
            put("notebook_id", effectiveId)
            put("title", effectiveTitle)
            put("source_path", file.absolutePath)
            put("source_format", "goodnotes")
            put("pages", pagesOut)
            put("parse_warnings", warnings)
        }.toString()
    }

    private fun readRecognitionText(
        zip: ZipFile,
        entries: List<java.util.zip.ZipEntry>,
        pageId: String
    ): String {
        val pidLower = pageId.lowercase(Locale.ROOT)
        val matched = entries.firstOrNull {
            val base = File(it.name).name.lowercase(Locale.ROOT)
            base == "recognitioninfo_$pidLower.plist" ||
                (base.contains("recognitioninfo") && base.contains(pidLower))
        } ?: return ""

        val bytes = zip.getInputStream(matched).readBytes()
        val header = String(bytes.take(8).toByteArray(), Charsets.US_ASCII)
        if (header.startsWith("bplist")) return ""

        val parsed = parseXmlPlist(bytes.toString(Charsets.UTF_8)) ?: return ""
        val collected = mutableListOf<String>()
        collectTextStrings(parsed, "", collected)
        return collected.distinct().joinToString("\n")
    }

    private fun collectTextStrings(obj: Any?, parentKey: String, out: MutableList<String>) {
        val textKeys = setOf(
            "text", "recognizedtext", "recognitiontext", "string",
            "content", "value", "lines", "words", "items", "candidates"
        )
        when (obj) {
            is String -> {
                val trimmed = obj.trim()
                if (trimmed.isNotEmpty() && (parentKey.isEmpty() || parentKey.lowercase(Locale.ROOT) in textKeys)) {
                    out.add(trimmed)
                }
            }
            is List<*> -> obj.forEach { collectTextStrings(it, parentKey, out) }
            is Map<*, *> -> obj.forEach { (k, v) ->
                val key = k?.toString() ?: ""
                if (v is String) {
                    if (key.lowercase(Locale.ROOT) in textKeys && v.trim().isNotEmpty()) {
                        out.add(v.trim())
                    }
                } else {
                    collectTextStrings(v, key, out)
                }
            }
        }
    }

    private fun readAnnotationsFromZip(
        zip: ZipFile,
        entryByLower: Map<String, java.util.zip.ZipEntry>,
        entries: List<java.util.zip.ZipEntry>,
        pageId: String,
        cacheDir: File,
        warnings: JSONArray
    ): List<RawAnn> {
        val candidates = listOf(
            "annotations/$pageId",
            "annotations/$pageId.sqlite",
            "annotations/$pageId.db"
        ).map { it.lowercase(Locale.ROOT) }

        val entry = candidates.firstNotNullOfOrNull { entryByLower[it] }
            ?: entries.firstOrNull {
                val l = it.name.lowercase(Locale.ROOT)
                l.contains("/annotations/") && File(l).nameWithoutExtension == pageId.lowercase(Locale.ROOT)
            }
            ?: return emptyList()

        val bytes = zip.getInputStream(entry).readBytes()
        if (bytes.isEmpty()) return emptyList()

        val tmpDb = File.createTempFile("nsa_ann_", ".sqlite", cacheDir)
        return try {
            tmpDb.writeBytes(bytes)
            val db = SQLiteDatabase.openDatabase(tmpDb.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
            db.use { extractAnnotationsFromDb(it) }
        } catch (e: Exception) {
            warnings.put("${entry.name} SQLite okuma hatası: ${e.message}")
            emptyList()
        } finally {
            tmpDb.delete()
        }
    }

    private fun extractAnnotationsFromDb(db: SQLiteDatabase): List<RawAnn> {
        val tables = mutableListOf<String>()
        db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'", null).use { cursor ->
            while (cursor.moveToNext()) {
                tables.add(cursor.getString(0))
            }
        }
        if (tables.isEmpty()) return emptyList()

        val lowerMap = tables.associateBy { it.lowercase(Locale.ROOT) }
        val preferred = listOf("annotation", "annotations", "zannotation", "strokes", "stroke")
        val targetTable = preferred.firstNotNullOfOrNull { lowerMap[it] } ?: tables.first()

        val colMap = mutableMapOf<String, Int>()
        db.rawQuery("PRAGMA table_info(\"$targetTable\")", null).use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1).lowercase(Locale.ROOT)
                colMap[name] = colMap.size
            }
        }

        val colorCol = listOf("strokecolor", "stroke_color", "color", "zcolor", "argb")
            .firstOrNull { it in colMap } ?: return emptyList()

        val rawList = mutableListOf<RawAnn>()
        db.rawQuery("SELECT * FROM \"$targetTable\"", null).use { cursor ->
            val colNames = cursor.columnNames.map { it.lowercase(Locale.ROOT) }
            val colorIdx = colNames.indexOf(colorCol)
            if (colorIdx < 0) return emptyList()

            val minXIdx = colNames.indexOfFirst { it == "minx" || it == "min_x" }
            val minYIdx = colNames.indexOfFirst { it == "miny" || it == "min_y" }
            val maxXIdx = colNames.indexOfFirst { it == "maxx" || it == "max_x" }
            val maxYIdx = colNames.indexOfFirst { it == "maxy" || it == "max_y" }
            val xIdx = colNames.indexOf("x")
            val yIdx = colNames.indexOf("y")
            val wIdx = colNames.indexOf("width")
            val hIdx = colNames.indexOf("height")
            val hintIdx = colNames.indexOfFirst {
                it in setOf("texthint", "text_hint", "text", "label", "note")
            }
            val tsIdx = colNames.indexOfFirst {
                it in setOf("lastupdated", "last_updated", "timestamp", "createdat", "updated_at")
            }

            while (cursor.moveToNext()) {
                if (cursor.isNull(colorIdx)) continue
                val colorSigned = cursor.getLong(colorIdx)
                val unsigned = colorSigned and 0xFFFFFFFFL
                val alpha = ((unsigned shr 24) and 0xFFL).toInt()
                val r = ((unsigned shr 16) and 0xFFL).toInt()
                val g = ((unsigned shr 8) and 0xFFL).toInt()
                val b = (unsigned and 0xFFL).toInt()

                val hsv = FloatArray(3)
                Color.RGBToHSV(r, g, b, hsv)
                val hue = hsv[0].toDouble()
                val sat = hsv[1].toDouble()
                val value = hsv[2].toDouble()

                val role = classifyHsv(alpha, hue, sat, value)
                if (role == "NORMAL") continue

                val bbox = when {
                    minXIdx >= 0 && minYIdx >= 0 && maxXIdx >= 0 && maxYIdx >= 0 -> BBox(
                        cursor.getDouble(minXIdx),
                        cursor.getDouble(minYIdx),
                        cursor.getDouble(maxXIdx),
                        cursor.getDouble(maxYIdx)
                    )
                    xIdx >= 0 && yIdx >= 0 && wIdx >= 0 && hIdx >= 0 -> {
                        val x = cursor.getDouble(xIdx)
                        val y = cursor.getDouble(yIdx)
                        BBox(x, y, x + max(0.0, cursor.getDouble(wIdx)), y + max(0.0, cursor.getDouble(hIdx)))
                    }
                    else -> BBox(0.0, 0.0, 0.0, 0.0)
                }

                val hint = if (hintIdx >= 0 && !cursor.isNull(hintIdx)) {
                    cursor.getString(hintIdx)?.trim()?.takeIf { it.isNotEmpty() }
                } else {
                    null
                }
                val tsIso = if (tsIdx >= 0 && !cursor.isNull(tsIdx)) {
                    parseTimestampIso(cursor.getDouble(tsIdx))
                } else {
                    null
                }

                rawList.add(
                    RawAnn(
                        role = role,
                        colorArgb = unsigned,
                        hueDeg = (hue * 100.0).roundToInt() / 100.0,
                        saturation = (sat * 10000.0).roundToInt() / 10000.0,
                        value = (value * 10000.0).roundToInt() / 10000.0,
                        bbox = bbox,
                        strokeCount = 1,
                        textHint = hint,
                        timestampIso = tsIso
                    )
                )
            }
        }

        return clusterAnnotations(rawList)
    }

    private fun classifyHsv(alpha: Int, hue: Double, sat: Double, value: Double): String {
        if (alpha < 25) return "NORMAL"
        if (sat >= 0.22 && value >= 0.18 && hue in 80.0..165.0) return "HOMEWORK_TASK"
        if (sat >= 0.30 && value >= 0.20 && (hue <= 28.0 || hue >= 340.0)) return "CONFUSED_EXPLAIN"
        if (sat >= 0.25 && value >= 0.45 && hue in 35.0..75.0) return "EXAM_IMPORTANT"
        if (sat >= 0.25 && value >= 0.20 && hue in 195.0..255.0) return "FORMULA_THEOREM"
        return "NORMAL"
    }

    private fun clusterAnnotations(raw: List<RawAnn>, margin: Double = 24.0): List<RawAnn> {
        if (raw.isEmpty()) return emptyList()
        val clusters = mutableListOf<RawAnn>()
        for (item in raw) {
            val matching = clusters.indices.filter { idx ->
                clusters[idx].role == item.role && clusters[idx].bbox.overlapsOrNear(item.bbox, margin)
            }
            if (matching.isEmpty()) {
                clusters.add(item.copy())
                continue
            }
            var box = item.bbox
            var count = item.strokeCount
            val hints = mutableListOf<String>()
            if (item.textHint != null) hints.add(item.textHint)
            var ts = item.timestampIso
            val base = clusters[matching.first()]

            for (idx in matching) {
                val c = clusters[idx]
                box = box.union(c.bbox)
                count += c.strokeCount
                if (c.textHint != null && c.textHint !in hints) hints.add(c.textHint)
                if (c.timestampIso != null && (ts == null || c.timestampIso > ts)) ts = c.timestampIso
            }

            matching.sortedDescending().forEach { clusters.removeAt(it) }
            clusters.add(
                base.copy(
                    bbox = box,
                    strokeCount = count,
                    textHint = hints.takeIf { it.isNotEmpty() }?.joinToString("; "),
                    timestampIso = ts
                )
            )
        }
        return clusters.sortedWith(compareBy({ it.bbox.minY }, { it.bbox.minX }, { it.role }))
    }

    private fun parseXmlPlist(xmlText: String): Any? {
        return try {
            val parser = Xml.newPullParser()
            parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false)
            parser.setInput(StringReader(xmlText))
            var event = parser.eventType
            while (event != XmlPullParser.END_DOCUMENT) {
                if (event == XmlPullParser.START_TAG) {
                    val tag = parser.name
                    if (tag != "plist") {
                        return readPlistNode(parser, tag)
                    }
                }
                event = parser.next()
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun readPlistNode(parser: XmlPullParser, tag: String): Any? {
        return when (tag) {
            "dict" -> {
                val map = linkedMapOf<String, Any?>()
                var currentKey: String? = null
                while (true) {
                    val ev = parser.next()
                    if (ev == XmlPullParser.END_DOCUMENT || (ev == XmlPullParser.END_TAG && parser.name == "dict")) {
                        break
                    }
                    if (ev == XmlPullParser.START_TAG) {
                        if (parser.name == "key") {
                            currentKey = parser.nextText()
                        } else if (currentKey != null) {
                            map[currentKey] = readPlistNode(parser, parser.name)
                            currentKey = null
                        }
                    }
                }
                map
            }
            "array" -> {
                val list = mutableListOf<Any?>()
                while (true) {
                    val ev = parser.next()
                    if (ev == XmlPullParser.END_DOCUMENT || (ev == XmlPullParser.END_TAG && parser.name == "array")) {
                        break
                    }
                    if (ev == XmlPullParser.START_TAG) {
                        list.add(readPlistNode(parser, parser.name))
                    }
                }
                list
            }
            "string", "date" -> parser.nextText()
            "integer" -> parser.nextText().toLongOrNull() ?: 0L
            "real" -> parser.nextText().toDoubleOrNull() ?: 0.0
            "true" -> {
                skipTag(parser, "true")
                true
            }
            "false" -> {
                skipTag(parser, "false")
                false
            }
            else -> {
                skipTag(parser, tag)
                null
            }
        }
    }

    private fun skipTag(parser: XmlPullParser, tag: String) {
        while (true) {
            val ev = parser.next()
            if (ev == XmlPullParser.END_DOCUMENT || (ev == XmlPullParser.END_TAG && parser.name == tag)) {
                break
            }
        }
    }

    private fun parseTimestampIso(raw: Any?): String? {
        return when (raw) {
            null -> null
            is Number -> {
                val ms = if (raw.toDouble() > 1e12) raw.toLong() else (raw.toDouble() * 1000.0).toLong()
                epochMsToIso(ms)
            }
            is String -> raw.trim().takeIf { it.isNotEmpty() }
            else -> null
        }
    }

    private fun epochMsToIso(ms: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date(ms))
    }

    private fun sha256(text: String): String = sha256Bytes(text.toByteArray(Charsets.UTF_8))

    private fun sha256Bytes(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.joinToString("") { "%02x".format(it) }
    }
}
