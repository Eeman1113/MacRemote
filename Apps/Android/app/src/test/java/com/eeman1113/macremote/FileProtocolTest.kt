package com.eeman1113.macremote

import com.eeman1113.macremote.client.ClientUiState
import com.eeman1113.macremote.client.FileSource
import com.eeman1113.macremote.client.FileTransferManager
import com.eeman1113.macremote.client.Phase
import com.eeman1113.macremote.client.TransferStatus
import com.eeman1113.macremote.protocol.FileChunk
import com.eeman1113.macremote.protocol.FileEnd
import com.eeman1113.macremote.protocol.FileEvent
import com.eeman1113.macremote.protocol.FileEventState
import com.eeman1113.macremote.protocol.FileOffer
import com.eeman1113.macremote.protocol.FileTransferLimits
import com.eeman1113.macremote.protocol.HostFeature
import com.eeman1113.macremote.protocol.WireCoding
import com.eeman1113.macremote.protocol.WireMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executor
import kotlin.random.Random

/** Send to Mac JSON, checked against the fixtures MacRemoteKit's `FileProtocolTests` pins for Swift. */
class FileProtocolTest {
    private val fileId = UUID.fromString("E621E1F8-C36C-495A-93FC-0C247A3E6E5F")
    private val batchId = UUID.fromString("6F9619FF-8B86-D011-B42D-00C04FC964FF")
    private val abcDigest = MessageDigest.getInstance("SHA-256").digest("abc".toByteArray())

    // Copied verbatim from Packages/MacRemoteKit/Tests/MacRemoteKitTests/FileTransferTests.swift.
    private val offerJson = """{"body":{"batchCount":3,"batchID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","batchIndex":1,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","mimeType":"image/jpeg","name":"IMG_0001.jpg","size":1234567},"type":"fileOffer"}"""
    private val plainOfferJson = """{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","name":"notes.txt","size":0},"type":"fileOffer"}"""
    private val chunkJson = """{"body":{"data":"AQID","id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","index":7},"type":"fileChunk"}"""
    private val endJson = """{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sha256":"ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0="},"type":"fileEnd"}"""
    private val cancelJson = """{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"},"type":"fileCancel"}"""
    private val progressJson = """{"body":{"bytesReceived":524288,"chunksReceived":2,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","state":"progress"},"type":"fileEvent"}"""
    private val savedJson = """{"body":{"bytesReceived":3,"chunksReceived":1,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","savedName":"photo (2).jpg","state":"saved"},"type":"fileEvent"}"""
    private val rejectedJson = """{"body":{"bytesReceived":0,"chunksReceived":0,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","message":"Too big","state":"rejected"},"type":"fileEvent"}"""

    /** Structural JSON equality (key order and escaping of "/" may differ; values may not). */
    private fun sameJson(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> {
            val keysA = a.keys().asSequence().toSet()
            keysA == b.keys().asSequence().toSet() && keysA.all { sameJson(a.get(it), b.get(it)) }
        }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { sameJson(a.get(it), b.get(it)) }
        a is Number && b is Number -> java.math.BigDecimal(a.toString()).compareTo(java.math.BigDecimal(b.toString())) == 0
        else -> a == b
    }

    private fun assertWire(expected: String, message: WireMessage) {
        val actual = String(WireCoding.encodeMessage(message), Charsets.UTF_8)
        assertTrue("Expected $expected\n got $actual", sameJson(JSONObject(expected), JSONObject(actual)))
    }

    @Test
    fun phoneMessagesMatchSwift() {
        assertWire(offerJson, WireMessage.FileOfferMessage(FileOffer(fileId, "IMG_0001.jpg", 1_234_567, "image/jpeg", batchId, 1, 3)))
        assertWire(plainOfferJson, WireMessage.FileOfferMessage(FileOffer(fileId, "notes.txt", 0)))
        assertFalse("nil optionals are absent keys",
            JSONObject(String(WireCoding.encodeMessage(WireMessage.FileOfferMessage(FileOffer(fileId, "notes.txt", 0))))).getJSONObject("body").has("batchID"))
        assertWire(chunkJson, WireMessage.FileChunkMessage(FileChunk(fileId, 7, byteArrayOf(1, 2, 3))))
        assertWire(endJson, WireMessage.FileEndMessage(FileEnd(fileId, abcDigest)))
        assertWire(cancelJson, WireMessage.FileCancelMessage(fileId))
    }

    @Test
    fun fullChunkIsValidJsonAndFitsAFrame() {
        val data = Random(1).nextBytes(FileTransferLimits.CHUNK_SIZE)
        val bytes = WireCoding.encodeMessage(WireMessage.FileChunkMessage(FileChunk(fileId, 41, data)))
        assertTrue(bytes.size + 16 < com.eeman1113.macremote.protocol.ProtocolInfo.MAX_FRAME_SIZE / 2)
        val body = JSONObject(String(bytes)).getJSONObject("body")
        assertEquals("E621E1F8-C36C-495A-93FC-0C247A3E6E5F", body.getString("id"))
        assertEquals(41, body.getInt("index"))
        assertArrayEquals(data, java.util.Base64.getDecoder().decode(body.getString("data")))
    }

    @Test
    fun macEventsDecodeLikeSwift() {
        assertEquals(WireMessage.FileEventMessage(FileEvent(fileId, FileEventState.PROGRESS, 524_288, 2)),
            WireCoding.decodeMessage(progressJson.toByteArray()))
        assertEquals(WireMessage.FileEventMessage(FileEvent(fileId, FileEventState.SAVED, 3, 1, savedName = "photo (2).jpg")),
            WireCoding.decodeMessage(savedJson.toByteArray()))
        val rejected = FileEvent(fileId, FileEventState.REJECTED, message = "Too big")
        assertEquals(WireMessage.FileEventMessage(rejected), WireCoding.decodeMessage(rejectedJson.toByteArray()))
        // And the Kotlin encoder writes what Swift writes.
        assertTrue(sameJson(JSONObject(rejectedJson).getJSONObject("body"), JSONObject(WireCoding.encodeFileEvent(rejected).toString())))
        // A state from a future host fails the file instead of dropping the session.
        val future = """{"type":"fileEvent","body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","state":"paused","bytesReceived":0,"chunksReceived":0}}"""
        assertEquals(FileEventState.FAILED, (WireCoding.decodeMessage(future.toByteArray()) as WireMessage.FileEventMessage).event.state)
    }

    @Test
    fun oldHostsDisableSendingAndNewFeaturesDecode() {
        fun state(json: String) = WireCoding.decodeHostState(JSONObject(json))
        val connected = ClientUiState(phase = Phase.Connected(UUID.randomUUID()))
        // 0.4 and older: no features at all.
        val old = state("""{"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertFalse(connected.copy(hostState = old).supportsFiles)
        // 0.5.x: Window only.
        val windowOnly = state("""{"features":["window"],"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertFalse(connected.copy(hostState = windowOnly).supportsFiles)
        assertTrue(connected.copy(hostState = windowOnly).supportsWindow)
        // New host, plus a feature this build has never heard of.
        val new = state("""{"features":["window","files","somethingNew"],"hostName":"Mac","permissions":{"canPostEvents":true}}""")
        assertTrue(connected.copy(hostState = new).supportsFiles)
        assertTrue(new.supports(HostFeature.WINDOW))
        assertFalse("Not connected means no sending", ClientUiState(hostState = new).supportsFiles)
    }
}

/** The phone's sender against a simulated Mac, with inline executors. */
class FileTransferManagerTest {
    private val inline = Executor { it.run() }

    private class MemorySource(override val name: String, val bytes: ByteArray, override val mimeType: String? = "image/jpeg") : FileSource {
        override val size: Long get() = bytes.size.toLong()
        override fun open(): InputStream = ByteArrayInputStream(bytes)
    }

    /** Records what the phone sends and answers like FileReceiver, acknowledging only when asked. */
    private class FakeMac(val manager: FileTransferManager) {
        val sent = mutableListOf<WireMessage>()
        val offers = LinkedHashMap<UUID, FileOffer>()
        val data = HashMap<UUID, java.io.ByteArrayOutputStream>()
        val chunks = HashMap<UUID, Int>()
        val acked = HashMap<UUID, Int>()
        val pendingAcks = ArrayDeque<UUID>()
        val pendingEnds = ArrayDeque<FileEnd>()
        var maxUnacked = 0
        var maxConcurrent = 0
        var reject: (FileOffer) -> String? = { null }
        val saved = mutableListOf<String>()

        fun receive(message: WireMessage): Boolean {
            sent += message
            when (message) {
                is WireMessage.FileOfferMessage -> {
                    offers[message.offer.id] = message.offer
                    data[message.offer.id] = java.io.ByteArrayOutputStream()
                    maxConcurrent = maxOf(maxConcurrent, offers.size)
                }
                is WireMessage.FileChunkMessage -> {
                    val id = message.chunk.id
                    assertEquals(chunks[id] ?: 0, message.chunk.index)
                    data.getValue(id).write(message.chunk.data)
                    chunks[id] = (chunks[id] ?: 0) + 1
                    maxUnacked = maxOf(maxUnacked, chunks.getValue(id) - (acked[id] ?: 0))
                    pendingAcks += id
                }
                is WireMessage.FileEndMessage -> pendingEnds += message.end
                is WireMessage.FileCancelMessage -> offers.remove(message.id)
                else -> Unit
            }
            return true
        }

        /** Runs the Mac side until nothing is left to answer. */
        fun run() {
            var progressed = true
            while (progressed) {
                progressed = false
                for (offer in offers.values.toList()) {
                    if (offer.id in acked) continue
                    acked[offer.id] = 0
                    progressed = true
                    val reason = reject(offer)
                    if (reason != null) {
                        offers.remove(offer.id)
                        manager.handle(FileEvent(offer.id, FileEventState.REJECTED, message = reason))
                    } else {
                        manager.handle(FileEvent(offer.id, FileEventState.ACCEPTED))
                    }
                }
                while (pendingAcks.isNotEmpty()) {
                    val id = pendingAcks.removeFirst()
                    acked[id] = (acked[id] ?: 0) + 1
                    progressed = true
                    manager.handle(FileEvent(id, FileEventState.PROGRESS, data.getValue(id).size().toLong(), acked.getValue(id)))
                }
                while (pendingEnds.isNotEmpty()) {
                    val end = pendingEnds.removeFirst()
                    val offer = offers.remove(end.id) ?: continue
                    val bytes = data.getValue(end.id).toByteArray()
                    progressed = true
                    val ok = bytes.size.toLong() == offer.size && MessageDigest.getInstance("SHA-256").digest(bytes).contentEquals(end.sha256)
                    if (ok) {
                        saved += offer.name
                        manager.handle(FileEvent(end.id, FileEventState.SAVED, bytes.size.toLong(), acked[end.id] ?: 0, savedName = offer.name))
                    } else {
                        manager.handle(FileEvent(end.id, FileEventState.FAILED, message = "bad"))
                    }
                }
            }
        }
    }

    private fun setUp(): Pair<FileTransferManager, FakeMac> {
        val manager = FileTransferManager(inline, inline)
        val mac = FakeMac(manager)
        manager.send = { mac.receive(it) }
        return manager to mac
    }

    @Test
    fun nothingIsSentUntilTheMacSaysItAcceptsFiles() {
        val (manager, mac) = setUp()
        manager.enqueue(listOf(MemorySource("a.jpg", ByteArray(10))))
        assertTrue(mac.sent.isEmpty())
        // An old host (no "files" feature): fail with the update message, never send a file message.
        manager.hostSupport(false, "Update MacRemote Host on your Mac to receive files.")
        assertTrue(mac.sent.isEmpty())
        val item = manager.state.value.batches.single().items.single()
        assertEquals(TransferStatus.FAILED, item.status)
        assertEquals("Update MacRemote Host on your Mac to receive files.", item.message)
        assertEquals("Update MacRemote Host on your Mac to receive files.", manager.state.value.message)
    }

    @Test
    fun batchIsSentInOrderWithFlowControlAndVerifiedDigests() {
        val (manager, mac) = setUp()
        val random = Random(7)
        val files = listOf(
            MemorySource("big.jpg", random.nextBytes(FileTransferLimits.CHUNK_SIZE * 9 + 17)),
            MemorySource("empty.txt", ByteArray(0), "text/plain"),
            MemorySource("small.pdf", random.nextBytes(100), "application/pdf"),
            MemorySource("exact.bin", random.nextBytes(FileTransferLimits.CHUNK_SIZE * 2), null),
        )
        var idle = 0
        manager.onIdle = { idle++ }
        manager.enqueue(files)
        manager.hostSupport(true, "")
        mac.run()

        assertEquals(listOf("big.jpg", "empty.txt", "small.pdf", "exact.bin"), mac.saved.sortedBy { name -> files.indexOfFirst { it.name == name } })
        assertTrue("window ${mac.maxUnacked}", mac.maxUnacked <= FileTransferLimits.MAX_UNACKNOWLEDGED_CHUNKS)
        assertTrue("concurrent ${mac.maxConcurrent}", mac.maxConcurrent <= FileTransferLimits.MAX_CONCURRENT_SENDS)
        val offers = mac.sent.filterIsInstance<WireMessage.FileOfferMessage>().map { it.offer }
        val batchIds = offers.map { it.batchId }.toSet()
        assertEquals(1, batchIds.size)
        assertEquals(listOf(0, 1, 2, 3), offers.map { it.batchIndex })
        assertTrue(offers.all { it.batchCount == 4 })
        val batch = manager.state.value.batches.single()
        assertEquals(4, batch.saved)
        assertFalse(manager.isBusy)
        assertEquals(1, idle)
    }

    @Test
    fun singleFileHasNoBatchFieldsAndRejectionIsShown() {
        val (manager, mac) = setUp()
        mac.reject = { "This Mac isn’t accepting files." }
        manager.hostSupport(true, "")
        manager.enqueue(listOf(MemorySource("one.jpg", ByteArray(5))))
        mac.run()
        val offer = mac.sent.filterIsInstance<WireMessage.FileOfferMessage>().single().offer
        assertEquals(null, offer.batchId)
        assertEquals(null, offer.batchCount)
        val item = manager.state.value.batches.single().items.single()
        assertEquals(TransferStatus.FAILED, item.status)
        assertEquals("This Mac isn’t accepting files.", item.message)
        assertTrue(mac.sent.none { it is WireMessage.FileChunkMessage })
    }

    @Test
    fun oversizedFilesFailWithoutAnOfferAndLostConnectionsRequeue() {
        val (manager, mac) = setUp()
        val huge = object : FileSource {
            override val name = "movie.mov"
            override val size = FileTransferLimits.MAX_FILE_SIZE + 1
            override val mimeType = "video/quicktime"
            override fun open(): InputStream = error("never opened")
        }
        manager.hostSupport(true, "")
        manager.enqueue(listOf(huge, MemorySource("a.jpg", ByteArray(FileTransferLimits.CHUNK_SIZE * 3))))
        // The Mac accepts but the connection drops before any ack.
        val offer = mac.sent.filterIsInstance<WireMessage.FileOfferMessage>().single().offer
        assertEquals("a.jpg", offer.name)
        manager.handle(FileEvent(offer.id, FileEventState.ACCEPTED))
        manager.connectionLost()
        val items = manager.state.value.batches.single().items
        assertEquals(TransferStatus.FAILED, items[0].status)
        assertEquals("Larger than 500 MB.", items[0].message)
        assertEquals(TransferStatus.QUEUED, items[1].status)
        // Reconnected: sent again from the start under a new transfer ID.
        mac.sent.clear(); mac.offers.clear(); mac.chunks.clear(); mac.acked.clear(); mac.pendingAcks.clear(); mac.data.clear()
        manager.hostSupport(true, "")
        mac.run()
        assertEquals(listOf("a.jpg"), mac.saved)
        assertTrue(mac.sent.filterIsInstance<WireMessage.FileOfferMessage>().single().offer.id != offer.id)
    }

    @Test
    fun cancelSendsFileCancelAndStops() {
        val (manager, mac) = setUp()
        manager.hostSupport(true, "")
        manager.enqueue(listOf(MemorySource("a.jpg", ByteArray(FileTransferLimits.CHUNK_SIZE * 10))))
        val offer = mac.sent.filterIsInstance<WireMessage.FileOfferMessage>().single().offer
        manager.handle(FileEvent(offer.id, FileEventState.ACCEPTED))
        val item = manager.state.value.batches.single().items.single()
        manager.cancel(item.id)
        assertTrue(mac.sent.any { it is WireMessage.FileCancelMessage && it.id == offer.id })
        assertEquals(TransferStatus.CANCELLED, manager.state.value.batches.single().items.single().status)
        val chunksBefore = mac.sent.count { it is WireMessage.FileChunkMessage }
        manager.handle(FileEvent(offer.id, FileEventState.PROGRESS, 1, 1))
        assertEquals(chunksBefore, mac.sent.count { it is WireMessage.FileChunkMessage })
        assertFalse(manager.isBusy)
    }
}
