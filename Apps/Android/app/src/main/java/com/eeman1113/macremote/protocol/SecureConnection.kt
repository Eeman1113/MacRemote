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
 * Every callback except [onBinary] runs on [callbackExecutor], in order. Handshake frames are handled
 * there and the reader waits for each one, so an `upgrade` made while handling `authenticated` applies
 * to the very next frame. Once encrypted, frames are decrypted on the reader thread (video is large and
 * must not cost the UI thread), JSON messages are posted to [callbackExecutor] in order, and binary
 * Window video fragments go straight to [onBinary] on the reader thread.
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
    /**
     * Binary payloads (Window video fragments), invoked on the reader thread in arrival order. They share
     * the session's encryption and counters. The phone never sends binary.
     */
    @Volatile var onBinary: ((ByteArray) -> Unit)? = null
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
                if (!handleFrame(frame)) return
            }
        } catch (e: EOFException) {
            closeFromPeer(CloseReason.RemoteClosed)
        } catch (e: IOException) {
            closeFromPeer(CloseReason.Failed(e.message ?: "Connection lost"))
        }
    }

    /** On the reader thread. Returns false when reading should stop. */
    private fun handleFrame(frame: ByteArray): Boolean {
        if (closed.get()) return false
        val cipher = cipher
        if (cipher == null) {
            // Handshake: process on the callback executor and wait, so an upgrade made there applies to the next frame.
            return deliverAndWait { processPlaintext(frame) }
        }
        val plaintext = try {
            cipher.open(frame)
        } catch (e: Exception) {
            fail("Invalid data from the Mac")
            return false
        }
        if (WindowVideoPacket.isVideo(plaintext)) {
            try {
                onBinary?.invoke(plaintext)
            } catch (e: Exception) {
                // A consumer bug must not tear down the whole session; the video layer recovers with a keyframe.
            }
            return true
        }
        val message = try {
            WireCoding.decodeMessage(plaintext)
        } catch (e: Exception) {
            fail("Invalid data from the Mac")
            return false
        }
        deliver { if (!closed.get()) onMessage?.invoke(message) }
        return true
    }

    /** On the callback executor, for frames read before the channel was encrypted. */
    private fun processPlaintext(frame: ByteArray) {
        if (closed.get()) return
        try {
            val cipher = cipher
            if (cipher != null) {
                val plaintext = cipher.open(frame)
                if (WindowVideoPacket.isVideo(plaintext)) onBinary?.invoke(plaintext)
                else onMessage?.invoke(WireCoding.decodeMessage(plaintext))
            } else {
                onHandshake?.invoke(WireCoding.decodeHandshake(frame))
            }
        } catch (e: Exception) {
            close(CloseReason.Failed("Invalid data from the Mac"))
        }
    }

    private fun deliverAndWait(block: () -> Unit): Boolean {
        val done = java.util.concurrent.CountDownLatch(1)
        try {
            callbackExecutor.execute {
                try { block() } finally { done.countDown() }
            }
        } catch (e: Exception) {
            return false
        }
        try {
            while (!done.await(250, TimeUnit.MILLISECONDS)) {
                if (closed.get()) return false
            }
        } catch (e: InterruptedException) {
            return false
        }
        return !closed.get()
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
        onBinary = null
        onHandshake = null
        onReady = null
        if (closeDelivered) return
        closeDelivered = true
        handler?.invoke(reason)
    }
}
