package com.aurascan.aura_scan

import android.os.Handler
import android.os.Looper
import com.github.junrar.Archive
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class MainActivity : FlutterFragmentActivity() {
    private val cbrChannel = "com.aurascan.aura_scan/cbr"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cbrChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "extractRarToZip") {
                    val inputPath = call.argument<String>("inputPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (inputPath.isNullOrEmpty() || outputPath.isNullOrEmpty()) {
                        result.error("INVALID_ARGS", "Rutas de archivo inválidas.", null)
                        return@setMethodCallHandler
                    }

                    executor.execute {
                        try {
                            val extractedCount = extractRarImagesToZip(
                                File(inputPath),
                                File(outputPath)
                            )
                            mainHandler.post {
                                result.success(extractedCount)
                            }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error(
                                    "RAR_ERROR",
                                    e.message ?: "No se pudo descomprimir el archivo .cbr",
                                    null
                                )
                            }
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun extractRarImagesToZip(inputFile: File, outputZip: File): Int {
        var count = 0
        val usedNames = HashSet<String>()

        Archive(inputFile).use { archive ->
            if (archive.isEncrypted) {
                throw IllegalStateException("El archivo .cbr está protegido con contraseña.")
            }

            ZipOutputStream(BufferedOutputStream(FileOutputStream(outputZip))).use { zipOut ->
                zipOut.setLevel(Deflater.NO_COMPRESSION)
                var header = archive.nextFileHeader()
                while (header != null) {
                    if (!header.isDirectory) {
                        val rawName = header.fileName.replace("\\", "/")
                        val lower = rawName.lowercase()
                        val isImage = lower.endsWith(".jpg") ||
                            lower.endsWith(".jpeg") ||
                            lower.endsWith(".png") ||
                            lower.endsWith(".webp")

                        if (isImage && !lower.startsWith("__macosx/") && !lower.contains("/._")) {
                            var entryName = rawName
                            if (usedNames.contains(entryName)) {
                                entryName = "${count}_$rawName"
                            }
                            usedNames.add(entryName)

                            zipOut.putNextEntry(ZipEntry(entryName))
                            archive.extractFile(header, zipOut)
                            zipOut.closeEntry()
                            count++
                        }
                    }
                    header = archive.nextFileHeader()
                }
            }
        }

        if (count == 0) {
            throw IllegalStateException("No se encontraron imágenes (JPG/PNG/WEBP) dentro del .cbr.")
        }
        return count
    }
}
