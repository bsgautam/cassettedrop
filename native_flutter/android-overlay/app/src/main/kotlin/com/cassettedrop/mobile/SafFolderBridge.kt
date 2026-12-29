package com.cassettedrop.mobile

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.StatFs
import android.provider.DocumentsContract
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/** Local-only SAF receive destination. Never obtains all-files permission or maps a tree URI to a raw path.
 *  All callbacks are for the private in-app MethodChannel; peer metadata never selects a document URI.
 *  The controller must ask explicitly before passing unknownCapacityConfirmed for an exact transfer.
 */
internal class SafFolderBridge(private val activity: Activity) {
    companion object {
        const val PICK_REQUEST = 6104
        private const val LIMIT = 2L * 1024 * 1024 * 1024
        private const val READ_WRITE = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        // AOSP local storage provider only, deliberately not arbitrary Drive/cloud/virtual providers.
        private const val LOCAL_AUTHORITY = "com.android.externalstorage.documents"
    }
    private val prefs = activity.getSharedPreferences("cassettedrop_receive_folder_v1", android.content.Context.MODE_PRIVATE)
    private val resolver get() = activity.contentResolver
    private val worker = Executors.newSingleThreadExecutor()
    private var picking: MethodChannel.Result? = null
    private val changingFolder = AtomicBoolean(false)
    private val active = AtomicReference<SaveOp?>(null)
    private val destroyed = AtomicBoolean(false)
    private class SaveOp(val id: String) {
        val state = java.util.concurrent.atomic.AtomicInteger(0) // 0 active, 1 canceled, 2 committing, 3 committed
        val canceled get() = state.get() == 1
    }
    private data class Selection(val uri: Uri, val generation: String)
    private data class Folder(val selection: Selection, val name: String)
    private fun current(): Selection? {
        val raw = prefs.getString("tree", null) ?: return null
        val generation = prefs.getString("generation", null) ?: return null
        return Selection(Uri.parse(raw), generation)
    }
    private fun requireLocalTree(uri: Uri) {
        if (uri.scheme != "content" || uri.authority != LOCAL_AUTHORITY ||
            !DocumentsContract.isTreeUri(uri)) throw SecurityException("Unsupported local folder.")
        // Enforce system-owned provider, not only an authority string. Android system/AOSP variants
        // which lack this provider fall back to existing explicit default Downloads selection.
        val provider = activity.packageManager.resolveContentProvider(LOCAL_AUTHORITY, 0)
            ?: throw SecurityException("Local folder provider unavailable.")
        val flags = provider.applicationInfo.flags
        if ((flags and (android.content.pm.ApplicationInfo.FLAG_SYSTEM or android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) == 0)
            throw SecurityException("Local folder provider unavailable.")
    }
    private fun hasGrant(uri: Uri): Boolean =
        resolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission && it.isWritePermission }
    private fun docUri(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
    private fun inspect(selection: Selection): Folder {
        requireLocalTree(selection.uri)
        if (!hasGrant(selection.uri)) throw SecurityException("Folder permission revoked.")
        val uri = docUri(selection.uri)
        val c = resolver.query(uri, arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_FLAGS), null, null, null)
            ?: throw IOException("Folder unavailable.")
        c.use {
            if (!it.moveToFirst() || it.getString(1) != DocumentsContract.Document.MIME_TYPE_DIR ||
                (it.getLong(2) and DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE.toLong()) == 0L)
                throw IOException("Folder is not writable.")
            return Folder(selection, it.getString(0)?.take(160) ?: "Selected local folder")
        }
    }
    private fun describe(): Map<String, Any?> {
        val s = current() ?: return mapOf("selected" to false, "valid" to true,
            "location" to "Downloads/CassetteDrop")
        return try {
            val f = inspect(s)
            mapOf("selected" to true, "valid" to true, "location" to f.name, "generation" to s.generation,
                "destinationFreeBytes" to null, "destinationMaxFileBytes" to null,
                "destinationVolumeId" to null, "localProvider" to true,
                "temporaryFreeBytes" to StatFs(activity.cacheDir.absolutePath).availableBytes,
                // SAF tree access does not grant general root metadata/physical filesystem knowledge.
                // Never infer remaining bytes or file size limit from an opaque document ID.
                "capacityKnown" to false)
        } catch (_: Exception) {
            mapOf("selected" to true, "valid" to false, "location" to "Previously selected folder (unavailable)",
                "generation" to s.generation, "localProvider" to false, "capacityKnown" to false)
        }
    }
    private fun reply(result: MethodChannel.Result, change: Boolean = false, task: () -> Any?) {
        worker.execute {
            try { val value = task(); activity.runOnUiThread { if (!destroyed.get()) result.success(value) } }
            catch (_: Exception) { activity.runOnUiThread { if (!destroyed.get())
                result.error("FOLDER_FAILED", "Selected folder unavailable or storage operation failed. Choose again or explicitly reset.", null) } }
            finally { if (change) changingFolder.set(false) }
        }
    }
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "chooseReceiveFolder" -> {
                if (picking != null || active.get() != null || !changingFolder.compareAndSet(false,true)) {
                    result.error("BUSY", "Finish the current transfer or picker first.", null); return true
                }
                picking = result
                try {
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(READ_WRITE or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                    }, PICK_REQUEST)
                } catch (_: Exception) {
                    picking = null; changingFolder.set(false); result.error("PICK_FAILED", "Could not open local folder picker.", null)
                }
            }
            "getReceiveFolder" -> reply(result) { describe() }
            "resetReceiveFolder" -> {
                if (picking != null || active.get() != null || !changingFolder.compareAndSet(false,true)) result.error("BUSY", "Finish the current transfer first.", null)
                else reply(result, change = true) {
                    val old = current()
                    if (!prefs.edit().remove("tree").remove("generation").commit()) throw IOException("Could not reset.")
                    if (old != null) try { resolver.releasePersistableUriPermission(old.uri, READ_WRITE) } catch (_: Exception) {}
                    describe()
                }
            }
            "saveVerifiedFolder" -> {
                val id = call.argument<String>("id")
                val generation = call.argument<String>("generation")
                val path = call.argument<String>("path")
                val name = call.argument<String>("name")
                val raw = call.argument<Any>("size")
                val size = when (raw) { is Long -> raw; is Int -> raw.toLong(); else -> -1L }
                // Require manual accept + exact-folder unknown-capacity confirmation in V1.
                // Automatic saves to an unknown SAF destination are intentionally refused.
                val manual = call.argument<Boolean>("manual") == true
                val confirmed = call.argument<Boolean>("unknownCapacityConfirmed") == true
                if (id == null || !id.matches(Regex("^[A-Za-z0-9_-]{8,128}$")) ||
                    generation == null || path == null || name == null || name.length > 512 ||
                    size < 0 || size > LIMIT || !manual || !confirmed) {
                    result.error("INVALID_ARGUMENT", "Custom-folder save requires manual confirmation and a file at most 2 GiB.", null)
                    return true
                }
                val op = SaveOp(id)
                if (picking != null || changingFolder.get() || !active.compareAndSet(null, op)) {
                    result.error("BUSY", "Another folder operation is active.", null); return true
                }
                worker.execute {
                    try {
                        val saved = save(op, generation, path, name, size)
                        activity.runOnUiThread { if (!destroyed.get()) result.success(saved) }
                    } catch (_: Exception) {
                        activity.runOnUiThread { if (!destroyed.get()) result.error("SAVE_FAILED",
                            "Custom folder save did not complete. No alternative folder was used. A provider failure may require checking for a partial file.", null) }
                    } finally { active.compareAndSet(op, null) }
                }
            }
            "cancelReceiveFolderSave" -> {
                val op = active.get()
                val id = call.argument<String>("id")
                val accepted = op != null && op.id == id && op.state.compareAndSet(0,1)
                result.success(accepted)
            }
            else -> return false
        }
        return true
    }
    fun onPickerResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val pending = picking ?: return true
        picking = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) { changingFolder.set(false); pending.success(null); return true }
        val uri = data.data!!
        // The picker returned the grant flags; never manufacture additional permissions.
        val returned = data.flags and READ_WRITE
        if (returned != READ_WRITE) { changingFolder.set(false); pending.error("GRANT_FAILED", "The folder needs read and write permission.", null); return true }
        reply(pending, change = true) {
            requireLocalTree(uri)
            val old = current()
            val alreadyHeld = hasGrant(uri)
            try {
                resolver.takePersistableUriPermission(uri, returned)
                val s = Selection(uri, UUID.randomUUID().toString())
                inspect(s)
                if (!prefs.edit().putString("tree", uri.toString()).putString("generation", s.generation).commit())
                    throw IOException("Could not remember folder.")
                if (old != null && old.uri != uri)
                    try { resolver.releasePersistableUriPermission(old.uri, READ_WRITE) } catch (_: Exception) {}
                describe()
            } catch (error: Exception) {
                if (!alreadyHeld && old?.uri != uri) try { resolver.releasePersistableUriPermission(uri, returned) } catch (_: Exception) {}
                throw error
            }
        }
        return true
    }
    private fun safeName(input: String): String {
        val clean = input.replace(Regex("[\\\\/<>:\"|?*\\x00-\\x1f\\x7f]"), "_").trim().trimStart('.').trimEnd('.', ' ')
        // Code points rather than UTF-16 truncation; cap bytes conservatively for FAT/exFAT.
        val limited = StringBuilder()
        var bytes = 0
        val points = clean.codePoints().iterator()
        while (points.hasNext()) {
            val value = String(Character.toChars(points.nextInt()))
            val n = value.toByteArray(Charsets.UTF_8).size
            if (bytes+n > 140) break
            limited.append(value); bytes += n
        }
        val stem = limited.toString().trimEnd('.', ' ').ifBlank { "received-file" }
        val dot = stem.lastIndexOf('.')
        val suffix = if (dot>0 && stem.length-dot<=13) stem.substring(dot) else ""
        val base = if (suffix.isEmpty()) stem else stem.substring(0,dot)
        return base + "-" + UUID.randomUUID().toString().replace("-", "") + suffix
    }
    private fun checkedSource(path: String, size: Long): File {
        val cache = activity.cacheDir.canonicalFile
        val original = File(path)
        val f = original.canonicalFile
        val dir = f.parentFile ?: throw SecurityException("Invalid receive source.")
        // Only immediate app-cache transfer subdirectory, and only the verified part.
        if (original.absoluteFile != f || dir.parentFile != cache ||
            !dir.name.startsWith("cassettedrop-") || f.name != "incoming.part" ||
            !f.isFile || f.length() != size) throw SecurityException("Invalid receive source.")
        return f
    }
    private fun check(op: SaveOp) {
        if (destroyed.get() || op.canceled) throw IOException("Canceled.")
    }
    private fun child(tree: Uri, parent: Uri, item: Uri) {
        if (item.scheme != "content" || item.authority != tree.authority ||
            !DocumentsContract.isDocumentUri(activity, item))
            throw SecurityException("Provider returned an unexpected destination.")
        // API 26+ direct child check without parsing opaque document IDs or relying on API 29 isChildDocument.
        val id = DocumentsContract.getDocumentId(item)
        val listed = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent))
        val found = resolver.query(listed, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID), null, null, null)
            ?.use { cursor ->
                var count = 0; var match = false
                while (cursor.moveToNext() && count++ < 100000) {
                    if (cursor.getString(0) == id) { match = true; break }
                }
                match
            } ?: false
        if (!found) throw SecurityException("Provider returned an unexpected destination.")
    }
    private fun flags(uri: Uri): Long =
        resolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_FLAGS), null, null, null)
            ?.use { if (it.moveToFirst()) it.getLong(0) else null } ?: throw IOException("Document unsupported.")
    private fun save(op: SaveOp, generation: String, path: String, requested: String, size: Long): Map<String, Any> {
        check(op)
        val selected = current() ?: throw IOException("No selected folder.")
        if (selected.generation != generation) throw IOException("Folder selection changed.")
        val folder = inspect(selected)
        val source = checkedSource(path, size)
        // Existing verified part already occupies temp storage; unknown same-volume destination
        // still needs enough free cache-volume bytes for a second full copy plus margin.
        val free = StatFs(activity.cacheDir.absolutePath).availableBytes
        if (free < size + 64L*1024*1024) throw IOException("Insufficient temporary volume capacity.")
        val parent = docUri(selected.uri)
        val finalName = safeName(requested)
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(finalName.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"
        var created: Uri? = null
        try {
            val temp = DocumentsContract.createDocument(resolver, parent, "application/octet-stream",
                "cassettedrop-" + UUID.randomUUID().toString().replace("-", "") + ".part")
                ?: throw IOException("Cannot create file.")
            child(selected.uri, parent, temp)
            created = temp
            val f = flags(temp)
            val required = (DocumentsContract.Document.FLAG_SUPPORTS_WRITE or
                DocumentsContract.Document.FLAG_SUPPORTS_DELETE or DocumentsContract.Document.FLAG_SUPPORTS_RENAME).toLong()
            if ((f and required) != required) throw IOException("Provider cannot finalize safely.")
            val sourceHash = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(128*1024)
            var count = 0L
            resolver.openOutputStream(temp, "w")?.use { output ->
                source.inputStream().use { input ->
                    while (true) {
                        check(op)
                        val n = input.read(buffer)
                        if (n < 0) break
                        count += n.toLong()
                        if (count > size) throw IOException("Source changed.")
                        output.write(buffer,0,n); sourceHash.update(buffer,0,n)
                    }
                    output.flush()
                }
            } ?: throw IOException("Could not open new file.")
            if (count != size) throw IOException("Incomplete write.")
            val copiedHash = MessageDigest.getInstance("SHA-256")
            count = 0L
            resolver.openInputStream(temp)?.use { input ->
                while (true) {
                    check(op)
                    val n=input.read(buffer)
                    if (n<0) break
                    count += n.toLong()
                    if (count>size) throw IOException("Destination size changed.")
                    copiedHash.update(buffer,0,n)
                }
            } ?: throw IOException("Cannot verify destination.")
            if (count != size || !MessageDigest.isEqual(sourceHash.digest(),copiedHash.digest()))
                throw IOException("Destination integrity verification failed.")
            // Commit and cancellation serialized. Controller must await final result before
            // deleting source or advertising success. Never overwrite an existing user file.
            check(op)
            if (!op.state.compareAndSet(0,2)) throw IOException("Canceled.")
            return run {
                if (current()?.generation != generation) throw IOException("Folder selection changed.")
                inspect(selected)
                val renamed = DocumentsContract.renameDocument(resolver,temp,finalName)
                    ?: throw IOException("Could not finalize.")
                child(selected.uri,parent,renamed)
                created = renamed
                val actual = resolver.query(renamed,arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_SIZE),null,null,null)
                    ?.use {
                        if (!it.moveToFirst() || it.isNull(1) || it.getLong(1) != size)
                            throw IOException("Could not verify final file.")
                        it.getString(0) ?: throw IOException("Could not verify final name.")
                    } ?: throw IOException("Could not verify final file.")
                op.state.set(3)
                mapOf("uri" to renamed.toString(), "name" to actual, "location" to folder.name,
                    "size" to size, "mime" to mime)
            }
        } catch (error: Exception) {
            created?.let { own ->
                try { child(selected.uri,parent,own); DocumentsContract.deleteDocument(resolver,own) } catch (_: Exception) {}
            }
            throw error
        }
    }
    fun close() {
        destroyed.set(true)
        picking?.error("CANCELED", "Folder picker closed.", null)
        picking = null
        active.get()?.state?.compareAndSet(0,1)
        worker.shutdown()
    }
}
