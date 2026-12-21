package com.eeman1113.macremote.protocol

import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * A framed TCP connection (4-byte big-endian length prefix) that starts in plaintext handshake mode
 * and is upgraded to the encrypted channel.
 *
 * Every callback runs on [callbackExecutor], in order. Frames are decoded there too, so an `upgrade`
 * made while handling `authenticated` applies to the very next frame.
 */
class SecureConnection(
    private val address: InetSocketAddress,
    private val callbackExecutor: Executor,
) {
    sealed class CloseReason {
        data object Local : CloseReason()
        data object RemoteClosed : CloseReason()
        data class Failed(val message: String) : CloseReason()
    }

    var onReady: (() -> Unit)? = null
    var onHandshake: ((HandshakeMessage) -> Unit)? = null
    var onMessage: ((WireMessage) -> Unit)? = null
    var onClose: ((CloseReason) -> Unit)? = null

    private val socket = Socket()
    private val writer = Executors.newSingleThreadExecutor { Thread(it, "MacRemote-writer").apply { isDaemon = true } }
    private val closed = AtomicBoolean(false)
    private var closeDelivered = false

    /** Only touched on the callback executor. */
    @Volatile private var cipher: SessionCipher? = null

    val isEncrypted: Boolean get() = cipher != null

    fun start(connectTimeoutMs: Int = 8_000) {
        Thread({
            try {
                socket.tcpNoDelay = true
                socket.keepAlive = true
                socket.connect(address, connectTimeoutMs)
            } catch (e: IOException) {
                fail(e.message ?: "Couldn’t connect")
                return@Thread
            }
            deliver { if (!closed.get()) onReady?.invoke() }
            readLoop()
        }, "MacRemote-reader").apply { isDaemon = true }.start()
    }

    fun sendHandshake(message: HandshakeMessage) {
        if (cipher != null) return
        val payload = WireCoding.encodeHandshake(message)
        enqueue { payload }
    }

    /** Switch to the encrypted channel. Call on the callback executor. */
    fun upgrade(cipher: SessionCipher) {
        this.cipher = cipher
    }

    fun send(message: WireMessage) {
        val cipher = cipher ?: return
        val plaintext = try {
            WireCoding.encodeMessage(message)
        } catch (e: Exception) {
            return fail("Encoding failed: ${e.message}")
        }
        // Seal on the writer thread so counter order always matches the order on the wire.
        enqueue { cipher.seal(plaintext) }
    }

    fun close(reason: CloseReason = CloseReason.Local) {
        if (!closed.compareAndSet(false, true)) return
        // Let already queued frames (e.g. goodbye) go out before the socket closes.
        writer.execute { runCatching { socket.close() } }
        writer.shutdown()
        if (!writer.awaitTerminationQuietly()) runCatching { socket.close() }
        deliverClose(reason)
    }

    private fun java.util.concurrent.ExecutorService.awaitTerminationQuietly(): Boolean =
        try { awaitTermination(300, TimeUnit.MILLISECONDS) } catch (e: InterruptedException) { false }

    private fun enqueue(payload: () -> ByteArray) {
        if (closed.get()) return
        try {
            writer.execute {
                if (closed.get() && !socket.isConnected) return@execute
                try {
                    val bytes = payload()
                    require(bytes.size <= ProtocolInfo.MAX_FRAME_SIZE) { "Frame too large" }
                    val frame = ByteArray(4 + bytes.size)
                    frame[0] = (bytes.size ushr 24).toByte()
                    frame[1] = (bytes.size ushr 16).toByte()
                    frame[2] = (bytes.size ushr 8).toByte()
                    frame[3] = bytes.size.toByte()
                    System.arraycopy(bytes, 0, frame, 4, bytes.size)
                    socket.getOutputStream().apply { write(frame); flush() }
                } catch (e: Exception) {
                    fail(e.message ?: "Write failed")
                }
            }
        } catch (e: java.util.concurrent.RejectedExecutionException) {
            // Closed concurrently.
        }
    }

    private fun readLoop() {
        try {
            val input = DataInputStream(socket.getInputStream().buffered(64 * 1024))
            while (!closed.get()) {
                val length = input.readInt()
                if (length < 0 || length > ProtocolInfo.MAX_FRAME_SIZE) throw IOException("Frame too large")
                val frame = ByteArray(length)
                input.readFully(frame)
                deliver { process(frame) }
            }
        } catch (e: EOFException) {
            closeFromPeer(CloseReason.RemoteClosed)
        } catch (e: IOException) {
            closeFromPeer(CloseReason.Failed(e.message ?: "Connection lost"))
        }
    }

    private fun process(frame: ByteArray) {
        if (closed.get()) return
        try {
            val cipher = cipher
            if (cipher != null) {
                onMessage?.invoke(WireCoding.decodeMessage(cipher.open(frame)))
            } else {
                onHandshake?.invoke(WireCoding.decodeHandshake(frame))
            }
        } catch (e: Exception) {
            close(CloseReason.Failed("Invalid data from the Mac"))
        }
    }

    private fun closeFromPeer(reason: CloseReason) {
        // Deliver after any frames already queued on the callback executor.
        deliver { close(reason) }
    }

    private fun fail(message: String) {
        deliver { close(CloseReason.Failed(message)) }
    }

    private fun deliver(block: () -> Unit) {
        try {
            // close() is idempotent and process() checks `closed`, so stale blocks are harmless.
            callbackExecutor.execute(block)
        } catch (e: Exception) {
            // Executor gone (app shutting down).
        }
    }

    private fun deliverClose(reason: CloseReason) {
        val handler = onClose
        onClose = null
        onMessage = null
        onHandshake = null
        onReady = null
        if (closeDelivered) return
        closeDelivered = true
        handler?.invoke(reason)
    }
}
